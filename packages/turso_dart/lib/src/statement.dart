import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:turso_dart/src/ffi.g.dart' as g;
import 'package:turso_dart/src/helpers.dart';
import 'package:turso_dart/src/params.dart';
import 'package:turso_dart/src/query_result.dart';

class Statement implements Finalizable {
  Statement._(this._handle) {
    _finalizer.attach(this, _handle.cast(), detach: this);
  }

  static final NativeFinalizer _finalizer = NativeFinalizer(
    Native.addressOf<NativeFunction<Void Function(Pointer<Void>)>>(
      g.statement_dispose,
    ).cast(),
  );

  final Pointer<Void> _handle;
  bool _closed = false;
  Pointer<Void> get _ptr {
    if (_closed) throw StateError('Statement is closed');
    return _handle;
  }

  /// Releases this statement. Repeated calls are harmless.
  void close() {
    if (_closed) return;
    _closed = true;
    _finalizer.detach(this);
    g.statement_dispose(_handle);
  }

  /// Queries rows without losing duplicate column labels or binary values.
  QueryResult queryResult({Params? params}) {
    return using((arena) {
      final result = g.statement_query_result(
        _ptr,
        params?.encode()?.toNativeUtf8(allocator: arena).cast() ?? nullptr,
      );
      final g.FFIStringResponse(:value, :error_message) = result;
      checkIfError(error_message);
      try {
        final decoded =
            jsonDecode(value.toDartString()) as Map<String, Object?>;
        return QueryResult(
          (decoded['columns']! as List<Object?>).cast<String>(),
          (decoded['rows']! as List<Object?>).cast<List<Object?>>().map(
            (row) => row.map(_decodeSqlValue),
          ),
        );
      } finally {
        g.free_string(value);
      }
    });
  }

  int get columnCount {
    final g.FFIU64Response(:value, :error_message) = g.statement_column_count(
      _ptr,
    );
    checkIfError(error_message);
    return value;
  }

  String columnName(int index) {
    final result = g.statement_column_name(_ptr, index);
    final g.FFIStringResponse(:value, :error_message) = result;
    checkIfError(error_message);
    final name = value.toDartString();
    g.free_string(value);
    return name;
  }

  List<String> get columnNames {
    final result = g.statement_column_names(_ptr);
    final g.FFIStringResponse(:value, :error_message) = result;
    checkIfError(error_message);
    final names = (jsonDecode(value.toDartString()) as List).cast<String>();
    g.free_string(value);
    return names;
  }

  List<StatementColumn> get columns {
    final result = g.statement_columns(_ptr);
    final g.FFIStringResponse(:value, :error_message) = result;
    checkIfError(error_message);
    final columns = (jsonDecode(value.toDartString()) as List)
        .cast<Map<String, dynamic>>()
        .map(
          (column) => StatementColumn(
            name: column['name'] as String,
            declType: column['decl_type'] as String?,
          ),
        )
        .toList();
    g.free_string(value);
    return columns;
  }

  List<Map<String, dynamic>> query({Params? params}) {
    return using((arena) {
      final result = g.statement_query(
        _ptr,
        params?.encode()?.toNativeUtf8(allocator: arena).cast() ?? nullptr,
      );
      final g.FFIStringResponse(:value, :error_message) = result;
      checkIfError(error_message);
      final json = value.toDartString();
      final rows = (jsonDecode(json) as List).cast<Map<String, dynamic>>();
      g.free_string(value);
      return rows;
    });
  }

  int execute({Params? params}) {
    return using((arena) {
      final result = g.statement_execute(
        _ptr,
        params?.encode()?.toNativeUtf8(allocator: arena).cast() ?? nullptr,
      );
      final g.FFIU64Response(:value, :error_message) = result;
      checkIfError(error_message);
      return value;
    });
  }

  void reset() {
    final result = g.statement_reset(_ptr);
    final g.FFIResponse(:error_message) = result;
    checkIfError(error_message);
  }

  int get changes {
    final g.FFIU64Response(:value, :error_message) = g.statement_n_change(_ptr);
    checkIfError(error_message);
    return value;
  }
}

Object? _decodeSqlValue(Object? value) => switch (value) {
  {r'$blob': final String bytes} => base64Decode(bytes),
  {r'$real': 'Infinity'} => double.infinity,
  {r'$real': '-Infinity'} => double.negativeInfinity,
  {r'$real': 'NaN'} => double.nan,
  null || num() || String() => value,
  _ => throw FormatException('Unknown SQL value: $value'),
};

Statement newStatement(Pointer<Void> ptr) => Statement._(ptr);

class StatementColumn {
  const StatementColumn({required this.name, required this.declType});

  final String name;
  final String? declType;
}
