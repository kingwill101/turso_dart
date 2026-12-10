/// Compatibility API for existing isolate clients. New applications should
/// use `package:turso_dart/async.dart` for typed, ordered query results.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:turso_dart/async.dart' as api;
import 'package:turso_dart/src/async_unsupported.dart'
    if (dart.library.io) 'package:turso_dart/src/async_native.dart'
    as backend;

export 'package:turso_dart/async.dart'
    show LocalDbConfig, Params, SyncDbConfig, TransactionBehavior;

/// Opens a native database off the caller's isolate.
Future<Database> connect(api.LocalDbConfig config) async =>
    Database._(await backend.openLegacy(config));

/// Opens a syncing database off the caller's isolate.
Future<Database> connectSync(api.SyncDbConfig config) async =>
    Database._(await backend.openLegacy(config));

/// Legacy database handle. Call [close] to stop its worker.
class Database {
  Database._(this._db);
  final api.Database _db;

  /// Opens an independent connection.
  Future<Connection> connect() async => Connection._(await _db.connect());

  api.SyncedDatabase get _synced => switch (_db) {
    final api.SyncedDatabase db => db,
    _ => throw const api.DatabaseException('not a sync db'),
  };

  /// Pulls changes from a syncing database.
  Future<bool> pull() async => await _synced.pull();

  /// Pushes changes from a syncing database.
  Future<void> push() async => await _synced.push();

  /// Releases this database and its child handles.
  Future<void> close() => _db.close();
}

/// Legacy connection with map-shaped query results.
class Connection {
  Connection._(this._conn);
  final api.Connection _conn;

  /// Returns one map per row. BLOBs retain the legacy base64 representation.
  Future<List<Map<String, dynamic>>> query(
    String sql, {
    api.Params? params,
  }) async => _maps(await _conn.query(sql, params: params));

  /// Executes SQL, discarding the affected row count.
  Future<void> execute(String sql, {api.Params? params}) async {
    await _conn.execute(sql, params: params);
  }

  /// Prepares a reusable statement.
  Future<Statement> prepare(String sql) async =>
      Statement._(await _conn.prepare(sql));

  /// Starts an explicit transaction.
  Future<Transaction> transaction({
    api.TransactionBehavior behavior = api.TransactionBehavior.deferred,
  }) async => Transaction._(await _conn.transaction(behavior: behavior));

  /// Releases this connection and its child handles.
  Future<void> close() => _conn.close();
}

/// Legacy statement with map-shaped query results.
class Statement {
  Statement._(this._stmt);
  final api.Statement _stmt;

  /// Executes a query with the supplied parameters.
  Future<List<Map<String, dynamic>>> query({api.Params? params}) async =>
      _maps(await _stmt.query(params: params));

  /// Executes the statement, discarding the affected row count.
  Future<void> execute({api.Params? params}) async {
    await _stmt.execute(params: params);
  }

  /// Releases the statement.
  Future<void> dispose() => _stmt.close();
}

/// Legacy explicit transaction handle.
class Transaction {
  Transaction._(this._tx);
  final api.Transaction _tx;
  bool _finished = false;

  /// Prepares a statement in this transaction.
  Future<Statement> prepare(String sql) async =>
      Statement._(await _tx.prepare(sql));

  /// Commits once; subsequent finish calls do nothing.
  Future<void> commit() async {
    if (_finished) return;
    _finished = true;
    await _tx.commit();
  }

  /// Rolls back once; subsequent finish calls do nothing.
  Future<void> rollback() async {
    if (_finished) return;
    _finished = true;
    await _tx.rollback();
  }
}

List<Map<String, dynamic>> _maps(api.QueryResult result) => [
  for (final row in result.rows)
    {
      for (var i = 0; i < result.columns.length; i++)
        result.columns[i]: switch (row[i]) {
          final Uint8List bytes => base64Encode(bytes),
          final double value when !value.isFinite => null,
          final value => value,
        },
    },
];
