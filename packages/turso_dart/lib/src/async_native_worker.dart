part of 'async_native.dart';

void _workerMain((SendPort, Object, bool) init) {
  final (replies, config, legacy) = init;
  final native.Database database;
  try {
    database = switch (config) {
      final LocalDbConfig local => native.connect(local),
      final SyncDbConfig synced => native.connectSync(synced),
      _ => throw ArgumentError('Unknown database configuration'),
    };
  } on Object catch (e) {
    replies.send(DatabaseException(e.toString()));
    return;
  }
  final handles = _Handles(database, legacy: legacy);
  final commands = ReceivePort();
  replies.send(commands.sendPort);
  commands.cast<_Request>().listen((request) {
    final (id, command) = request;
    try {
      final result = handles.run(command);
      replies.send((id, result, null) as _Response);
    } on Object catch (e) {
      // Send only ordinary Dart errors, never a native handle or stack object.
      final error = switch (e) {
        StateError(:final message) => StateError(message),
        ArgumentError() => ArgumentError(e.message),
        _ => DatabaseException(e.toString()),
      };
      replies.send((id, null, error) as _Response);
    } finally {
      if (command.op == _Op.closeDatabase) commands.close();
    }
  });
}

class _SqlSession {
  _SqlSession(this.id, this.conn);
  final int id;
  final native.Connection conn;
  int? transactionId;
}

/// IDs are unique within the database. A statement belongs either to a
/// connection or to a transaction; finishing the latter must not close
/// statements prepared before it began.
class _Handles {
  _Handles(this.database, {required this.legacy});
  final native.Database database;
  final bool legacy;
  int _next = 1;
  final _connections = <int, _SqlSession>{};
  final _transactions = <int, (_SqlSession, native.Transaction)>{};
  final _statements = <int, (int, native.Statement)>{};

  native.Connection _connection(int id) {
    final session =
        _connections[id] ?? (throw StateError('Connection is closed'));
    if (!legacy && session.transactionId != null) {
      throw StateError('Use the active transaction, not its parent connection');
    }
    return session.conn;
  }

  native.Statement _statement(int id) {
    final (owner, statement) =
        _statements[id] ?? (throw StateError('Statement is closed'));
    if (_connections.containsKey(owner)) {
      _connection(owner);
    } else {
      _transaction(owner);
    }
    return statement;
  }

  native.Transaction _transaction(int id) {
    final (session, tx) =
        _transactions[id] ?? (throw StateError('Transaction is finished'));
    // SQL can end a transaction explicitly or via ON CONFLICT ROLLBACK.
    // Never let a scoped handle issue its next write in autocommit mode.
    if (!legacy && session.conn.isAutocommit) {
      throw StateError('The engine has ended this transaction');
    }
    return tx;
  }

  int _save(int owner, native.Statement statement) {
    final id = _next++;
    _statements[id] = (owner, statement);
    return id;
  }

  Object? run(_Command command) {
    final (:op, :handle, :sql, :params, :behavior) = command;
    switch (op) {
      case _Op.connect:
        final id = _next++;
        _connections[id] = _SqlSession(id, database.connect());
        return id;
      case _Op.pull:
        return database.pull();
      case _Op.push:
        database.push();
      case _Op.execute:
        return _connection(handle).execute(sql, params: params);
      case _Op.query:
        final stmt = _connection(handle).prepare(sql);
        try {
          return stmt.queryResult(params: params);
        } finally {
          stmt.close();
        }
      case _Op.prepare:
        return _save(handle, _connection(handle).prepare(sql));
      case _Op.executeStatement:
        return _statement(handle).execute(params: params);
      case _Op.queryStatement:
        return _statement(handle).queryResult(params: params);
      case _Op.begin:
        if (_connections[handle]?.transactionId != null) {
          throw StateError('This connection already owns a transaction');
        }
        final tx = _connection(handle).transaction(behavior: behavior);
        final session = _connections[handle]!;
        final id = _next++;
        _transactions[id] = (session, tx);
        session.transactionId = id;
        return id;
      case _Op.prepareInTransaction:
        final stmt = _transaction(handle).prepare(sql);
        // Legacy prepared statements were connection-scoped and remained
        // usable after commit. New API statements follow the transaction.
        final owner = legacy ? _transactions[handle]!.$1.id : handle;
        return _save(owner, stmt);
      case _Op.commit:
      case _Op.rollback:
        _finish(handle, commit: op == _Op.commit);
      case _Op.closeStatement:
        _statements.remove(handle)?.$2.close();
      case _Op.closeConnection:
        _closeConnection(handle);
      case _Op.closeDatabase:
        _closeDatabase();
    }
    return null;
  }

  void _closeStatements(int owner) {
    _statements.removeWhere((id, entry) {
      if (entry.$1 != owner) return false;
      entry.$2.close();
      return true;
    });
  }

  void _finish(int id, {required bool commit}) {
    final (session, tx) =
        _transactions.remove(id) ??
        (throw StateError('Transaction is finished'));
    _closeStatements(id);
    session.transactionId = null;
    try {
      if (commit) {
        tx.commit();
      } else {
        tx.rollback();
      }
    } on Object {
      // The ABI consumes the transaction handle even on failure. If the
      // engine could not roll back, never reuse this session for other work.
      if (!session.conn.isAutocommit) _closeConnection(session.id);
      rethrow;
    }
  }

  void _closeConnection(int id) {
    final session = _connections.remove(id);
    if (session == null) return;
    try {
      if (session.transactionId case final tx?) _finish(tx, commit: false);
    } finally {
      _closeStatements(id);
      session.conn.close();
    }
  }

  void _closeDatabase() {
    // A rollback failure on one connection must not leak all the others.
    Object? firstError;
    for (final id in _connections.keys.toList()) {
      try {
        _closeConnection(id);
      } on Object catch (e) {
        firstError ??= e;
      }
    }
    database.close();
    if (firstError != null) throw DatabaseException(firstError.toString());
  }
}
