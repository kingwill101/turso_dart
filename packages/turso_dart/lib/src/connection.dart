import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:turso_dart/src/ffi.g.dart' as g;
import 'package:turso_dart/src/helpers.dart';
import 'package:turso_dart/src/params.dart';
import 'package:turso_dart/src/statement.dart';
import 'package:turso_dart/src/transaction.dart';

class Connection implements Finalizable {
  Connection._(this._handle) {
    _finalizer.attach(this, _handle.cast(), detach: this);
  }

  static final NativeFinalizer _finalizer = NativeFinalizer(
    Native.addressOf<NativeFunction<Void Function(Pointer<Void>)>>(
      g.connection_dispose,
    ).cast(),
  );

  final Pointer<Void> _handle;
  bool _closed = false;
  Pointer<Void> get _ptr {
    if (_closed) throw StateError('Connection is closed');
    return _handle;
  }

  /// Releases this connection. Repeated calls are harmless.
  void close() {
    if (_closed) return;
    _closed = true;
    _finalizer.detach(this);
    g.connection_dispose(_handle);
  }

  /// Whether the engine is currently outside an explicit transaction.
  bool get isAutocommit {
    final result = g.connection_is_autocommit(_ptr);
    checkIfError(result.error_message);
    return result.value;
  }

  List<Map<String, dynamic>> query(String sql, {Params? params}) {
    return using((arena) {
      final result = g.connection_query(
        _ptr,
        sql.toNativeUtf8(allocator: arena).cast(),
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

  int execute(String sql, {Params? params}) {
    return using((arena) {
      final result = g.connection_execute(
        _ptr,
        sql.toNativeUtf8(allocator: arena).cast(),
        params?.encode()?.toNativeUtf8(allocator: arena).cast() ?? nullptr,
      );
      final g.FFIU64Response(:value, :error_message) = result;
      checkIfError(error_message);
      return value;
    });
  }

  void executeBatch(String sql) {
    return using((arena) {
      final result = g.connection_execute_batch(
        _ptr,
        sql.toNativeUtf8(allocator: arena).cast(),
      );
      final g.FFIResponse(:error_message) = result;
      checkIfError(error_message);
    });
  }

  Statement prepare(String sql) {
    return using((arena) {
      final result = g.connection_prepare(
        _ptr,
        sql.toNativeUtf8(allocator: arena).cast(),
      );
      final g.FFIResponse(:ptr, :error_message) = result;
      checkIfError(error_message);
      return newStatement(ptr);
    });
  }

  Statement prepareCached(String sql) {
    return using((arena) {
      final result = g.connection_prepare_cached(
        _ptr,
        sql.toNativeUtf8(allocator: arena).cast(),
      );
      final g.FFIResponse(:ptr, :error_message) = result;
      checkIfError(error_message);
      return newStatement(ptr);
    });
  }

  void prepareExecuteBatch(String sql) {
    return using((arena) {
      final result = g.connection_prepare_execute_batch(
        _ptr,
        sql.toNativeUtf8(allocator: arena).cast(),
      );
      final g.FFIResponse(:error_message) = result;
      checkIfError(error_message);
    });
  }

  Transaction transaction({
    TransactionBehavior behavior = TransactionBehavior.deferred,
  }) {
    return using((arena) {
      final result = g.connection_transaction(
        _ptr,
        behavior.name.toNativeUtf8(allocator: arena).cast(),
      );
      final g.FFIResponse(:ptr, :error_message) = result;
      checkIfError(error_message);
      return newTransaction(ptr);
    });
  }
}

Connection newConnection(Pointer<Void> ptr) => Connection._(ptr);
