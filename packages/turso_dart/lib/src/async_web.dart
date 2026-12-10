import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:turso_dart/src/async_api.dart';

part 'web_engine.dart';

/// Opens an isolated, in-memory Turso Wasm database.
Future<Database> openLocal(LocalDbConfig config) async {
  if (config.path != ':memory:') {
    throw UnsupportedError('Only :memory: databases are supported on web');
  }
  if (config.vfs != null ||
      config.encryptionOptsChiper != null ||
      config.encryptionOptsHexkey != null ||
      config.enableEncryption ||
      config.enableAttach ||
      config.enableCustomTypes ||
      config.enableIndexMethod ||
      config.enableMaterializedViews ||
      config.enableVacuum ||
      config.enableGeneratedColumns ||
      config.enableMultiprocessWal ||
      config.enableWithoutRowid) {
    throw UnsupportedError('Native database options are not supported on web');
  }
  return _Database(await _Engine.open());
}

/// Browser sync requires the separate Turso sync-wasm backend.
Future<SyncedDatabase> openSynced(SyncDbConfig config) async =>
    throw UnsupportedError('Turso sync is not implemented on web');

class _Database implements Database {
  _Database(this.engine);
  final _Engine engine;
  _Connection? _connection;
  Future<void> _tail = Future.value();
  Future<void>? _closing;

  // Enqueue synchronously, including the ownership checks. Failure of one
  // command must not poison later commands or prevent close from running.
  Future<T> run<T>(FutureOr<T> Function() work) {
    if (_closing != null) return Future.error(StateError('Database is closed'));
    final result = _tail.then((_) => _translate(work));
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  @override
  Future<Connection> connect() => run(() {
    // Each upstream connect(':memory:') creates a *different* database.
    // Neither opening a second one nor aliasing the first is an independent
    // connection to this database.
    if (_connection != null) {
      throw UnsupportedError(
        'Turso Wasm supports one connection per in-memory database',
      );
    }
    return _connection = _Connection(this);
  });

  @override
  Future<void> close() => _closing ??= run(() async {
    try {
      _connection?._releaseStatements();
    } finally {
      // Closes the only session, discards its uncommitted work and releases
      // the in-memory database. No native JS objects are exported to users.
      await engine.close().toDart;
    }
  });
}

class _Connection implements Connection {
  _Connection(this.db);
  final _Database db;
  final _statements = <_Statement>{};
  _Transaction? _active;
  bool _failedRollback = false;

  void _check(_Transaction? owner) {
    if (_failedRollback) {
      throw StateError(
        'Rollback failed; close this database before continuing',
      );
    }
    if (owner != _active) {
      throw StateError(
        owner == null
            ? 'Use the active transaction'
            : 'Transaction is finished',
      );
    }
    if (owner != null && !db.engine.inTransaction) {
      throw StateError('The engine has ended this transaction');
    }
  }

  _Statement _prepare(String sql, _Transaction? owner) {
    _check(owner);
    final stmt = _Statement(this, db.engine.prepare(sql), owner);
    _statements.add(stmt);
    return stmt;
  }

  Future<T> _once<T>(String sql, Future<T> Function(_Prepared) work) async {
    final stmt = db.engine.prepare(sql);
    try {
      return await work(stmt);
    } finally {
      stmt.close();
    }
  }

  @override
  Future<int> execute(String sql, {Params? params}) => db.run(() {
    _check(null);
    return _once(sql, (stmt) => stmt.execute(params));
  });

  @override
  Future<QueryResult> query(String sql, {Params? params}) => db.run(() {
    _check(null);
    return _once(sql, (stmt) => stmt.query(params));
  });

  @override
  Future<Statement> prepare(String sql) => db.run(() => _prepare(sql, null));

  @override
  Future<Transaction> transaction({
    TransactionBehavior behavior = TransactionBehavior.deferred,
  }) => db.run(() async {
    _check(null);
    await _once('BEGIN ${behavior.name}', (stmt) => stmt.execute(null));
    return _active = _Transaction(this);
  });

  void _releaseStatements([_Transaction? owner]) {
    for (final stmt in _statements.toList()) {
      if (owner == null || owner == stmt.owner) stmt._release();
    }
  }

  @override
  Future<void> close() => db.close();
}

class _Statement implements Statement {
  _Statement(this.conn, this.stmt, this.owner);
  final _Connection conn;
  final _Prepared stmt;
  final _Transaction? owner;
  bool _closed = false;

  void _check() {
    if (_closed) throw StateError('Statement is closed');
    conn._check(owner);
  }

  @override
  Future<int> execute({Params? params}) => conn.db.run(() {
    _check();
    return stmt.execute(params);
  });
  @override
  Future<QueryResult> query({Params? params}) => conn.db.run(() {
    _check();
    return stmt.query(params);
  });
  @override
  Future<void> close() => conn.db._closing ?? conn.db.run(_release);

  void _release() {
    if (_closed) return;
    _closed = true;
    conn._statements.remove(this);
    stmt.close();
  }
}

class _Transaction implements Transaction {
  _Transaction(this.conn);
  final _Connection conn;

  @override
  Future<Statement> prepare(String sql) =>
      conn.db.run(() => conn._prepare(sql, this));

  @override
  Future<void> commit() => _finish(commit: true);
  @override
  Future<void> rollback() => _finish(commit: false);

  Future<void> _finish({required bool commit}) => conn.db.run(() async {
    if (conn._active != this) throw StateError('Transaction is finished');
    try {
      conn._releaseStatements(this);
      if (commit) {
        await conn._once('COMMIT', (stmt) => stmt.execute(null));
      }
    } finally {
      try {
        if (conn.db.engine.inTransaction) {
          await conn._once('ROLLBACK', (stmt) => stmt.execute(null));
        }
      } on Object {
        conn._failedRollback = true;
        rethrow;
      } finally {
        conn._active = null;
      }
    }
  });
}

Future<T> _translate<T>(FutureOr<T> Function() work) async {
  try {
    return await work();
  } on Object catch (e) {
    if (e is StateError ||
        e is ArgumentError ||
        e is UnsupportedError ||
        e is DatabaseException) {
      rethrow;
    }
    throw DatabaseException(e.toString());
  }
}
