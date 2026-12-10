import 'dart:convert';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:turso_dart/src/ffi.g.dart' as g;
import 'package:turso_dart/src/helpers.dart';
import 'package:turso_dart/src/params.dart';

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
      return rows;
    });
  }

  void execute({Params? params}) {
    return using((arena) {
      final result = g.statement_execute(
        _ptr,
        params?.encode()?.toNativeUtf8(allocator: arena).cast() ?? nullptr,
      );
      final g.FFIResponse(:error_message) = result;
      checkIfError(error_message);
    });
  }
}

Statement newStatement(Pointer<Void> ptr) => Statement._(ptr);
