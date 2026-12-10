import 'dart:async';
import 'dart:isolate';

import 'package:turso_dart/src/async_api.dart';
import 'package:turso_dart/turso_dart.dart' as native;

part 'async_native_worker.dart';

/// Opens a local database on a dedicated worker isolate.
Future<Database> openLocal(LocalDbConfig config) async =>
    _Database(await _Session.open(config));

/// Opens a syncing database on a dedicated worker isolate.
Future<SyncedDatabase> openSynced(SyncDbConfig config) async =>
    _SyncedDatabase(await _Session.open(config));

/// Preserves the legacy isolate API's connection access during transactions.
Future<Database> openLegacy(Object config) async {
  final session = await _Session.open(config, legacy: true);
  return config is SyncDbConfig ? _SyncedDatabase(session) : _Database(session);
}

enum _Op {
  connect,
  push,
  pull,
  closeDatabase,
  execute,
  query,
  prepare,
  begin,
  closeConnection,
  executeStatement,
  queryStatement,
  closeStatement,
  prepareInTransaction,
  commit,
  rollback,
}

/// No native handle crosses the port. The worker owns their lifetimes and
/// serializes all operations in message arrival order.
typedef _Command = ({
  _Op op,
  int handle,
  String sql,
  Params? params,
  TransactionBehavior behavior,
});
typedef _Request = (int, _Command);
typedef _Response = (int, Object?, Object?); // Request ID, result, error.

class _Session {
  _Session(this._inbox) {
    _inbox.listen(_receive);
  }

  final ReceivePort _inbox;
  final _ready = Completer<SendPort>();
  final _exit = Completer<void>();
  final _pending = <int, Completer<Object?>>{};
  int _seq = 0;
  late final SendPort _worker;
  Future<void>? _closing;

  static Future<_Session> open(Object config, {bool legacy = false}) async {
    final inbox = ReceivePort();
    try {
      // The same port receives startup, replies, errors and the exit signal;
      // installing listeners in spawn also covers errors during open.
      await Isolate.spawn(
        _workerMain,
        (inbox.sendPort, config, legacy),
        onExit: inbox.sendPort,
        onError: inbox.sendPort,
        debugName: 'turso_dart',
      );
    } on Object {
      inbox.close();
      rethrow;
    }
    final session = _Session(inbox);
    session._worker = await session._ready.future;
    return session;
  }

  void _receive(dynamic message) {
    switch (message) {
      case final SendPort worker:
        _ready.complete(worker);
      case (final int id, final Object? result, final Object? error):
        final pending = _pending.remove(id)!;
        if (error == null) {
          pending.complete(result);
        } else {
          pending.completeError(error);
        }
      case final DatabaseException error: // Opening failed.
        _ready.completeError(error);
      case final List<Object?> nativeError: // Uncaught isolate error.
        _fail(DatabaseException(nativeError.first.toString()));
      case null: // The worker has exited, normally or unexpectedly.
        _fail(const DatabaseException('The database worker exited.'));
        _exit.complete();
        _inbox.close();
    }
  }

  void _fail(DatabaseException error) {
    if (!_ready.isCompleted) _ready.completeError(error);
    for (final pending in _pending.values) {
      pending.completeError(error);
    }
    _pending.clear();
  }

  Future<T> request<T>(
    _Op op, {
    int handle = 0,
    String sql = '',
    Params? params,
    TransactionBehavior behavior = TransactionBehavior.deferred,
  }) async {
    if (_closing != null || _exit.isCompleted) {
      throw StateError('Database is closed');
    }
    final command = (
      op: op,
      handle: handle,
      sql: sql,
      params: params,
      behavior: behavior,
    );
    final id = _seq++;
    final pending = Completer<Object?>();
    // send can throw (e.g. an unsendable parameter). No pending request
    // should be retained in that case.
    _worker.send((id, command));
    _pending[id] = pending;
    return await pending.future as T;
  }

  Future<void> release(_Op op, int handle) =>
      _closing ??
      (_exit.isCompleted ? Future.value() : request<void>(op, handle: handle));

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    if (_exit.isCompleted) return;
    try {
      await request<void>(_Op.closeDatabase);
    } finally {
      await _exit.future;
    }
  }
}

class _Database implements Database {
  _Database(this.session);
  final _Session session;

  @override
  Future<Connection> connect() async =>
      _Connection(session, await session.request<int>(_Op.connect));

  @override
  Future<void> close() => session.close();
}

class _SyncedDatabase extends _Database implements SyncedDatabase {
  _SyncedDatabase(super.session);

  @override
  Future<void> push() => session.request<void>(_Op.push);

  @override
  Future<bool> pull() => session.request<bool>(_Op.pull);
}

class _Connection implements Connection {
  _Connection(this.session, this.id);
  final _Session session;
  final int id;

  @override
  Future<int> execute(String sql, {Params? params}) =>
      session.request<int>(_Op.execute, handle: id, sql: sql, params: params);
  @override
  Future<QueryResult> query(String sql, {Params? params}) => session
      .request<QueryResult>(_Op.query, handle: id, sql: sql, params: params);
  @override
  Future<Statement> prepare(String sql) async => _Statement(
    session,
    await session.request<int>(_Op.prepare, handle: id, sql: sql),
  );
  @override
  Future<Transaction> transaction({
    TransactionBehavior behavior = TransactionBehavior.deferred,
  }) async => _Transaction(
    session,
    await session.request<int>(_Op.begin, handle: id, behavior: behavior),
  );
  @override
  Future<void> close() => session.release(_Op.closeConnection, id);
}

class _Statement implements Statement {
  _Statement(this.session, this.id);
  final _Session session;
  final int id;

  @override
  Future<int> execute({Params? params}) =>
      session.request<int>(_Op.executeStatement, handle: id, params: params);
  @override
  Future<QueryResult> query({Params? params}) => session.request<QueryResult>(
    _Op.queryStatement,
    handle: id,
    params: params,
  );
  @override
  Future<void> close() => session.release(_Op.closeStatement, id);
}

class _Transaction implements Transaction {
  _Transaction(this.session, this.id);
  final _Session session;
  final int id;

  @override
  Future<Statement> prepare(String sql) async => _Statement(
    session,
    await session.request<int>(_Op.prepareInTransaction, handle: id, sql: sql),
  );
  @override
  Future<void> commit() => session.request<void>(_Op.commit, handle: id);
  @override
  Future<void> rollback() => session.request<void>(_Op.rollback, handle: id);
}
