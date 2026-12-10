import 'dart:ffi';

import 'package:turso_dart/src/connection.dart';
import 'package:turso_dart/src/ffi.g.dart' as g;
import 'package:turso_dart/src/helpers.dart';

class Database implements Finalizable {
  Database._(this._handle) {
    _finalizer.attach(this, _handle.cast(), detach: this);
  }

  static final NativeFinalizer _finalizer = NativeFinalizer(
    Native.addressOf<NativeFunction<Void Function(Pointer<Void>)>>(
      g.database_dispose,
    ).cast(),
  );

  final Pointer<Void> _handle;
  bool _closed = false;
  Pointer<Void> get _ptr {
    if (_closed) throw StateError('Database is closed');
    return _handle;
  }

  /// Releases this database. Repeated calls are harmless.
  void close() {
    if (_closed) return;
    _closed = true;
    _finalizer.detach(this);
    g.database_dispose(_handle);
  }

  Connection connect() {
    final result = g.database_connect(_ptr);
    final g.FFIResponse(:ptr, :error_message) = result;
    checkIfError(error_message);
    return newConnection(ptr);
  }

  bool pull() {
    final result = g.database_pull(_ptr);
    final g.FFIBoolResponse(:value, :error_message) = result;
    checkIfError(error_message);
    return value;
  }

  void push() {
    final result = g.database_push(_ptr);
    final g.FFIResponse(:error_message) = result;
    checkIfError(error_message);
  }
}

Database newDatabase(Pointer<Void> ptr) => Database._(ptr);
