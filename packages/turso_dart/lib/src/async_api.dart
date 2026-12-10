import 'package:turso_dart/src/params.dart';
import 'package:turso_dart/src/query_result.dart';
import 'package:turso_dart/src/transaction_behavior.dart';

export 'package:turso_dart/src/config.dart' show LocalDbConfig, SyncDbConfig;
export 'package:turso_dart/src/params.dart';
export 'package:turso_dart/src/query_result.dart' show QueryResult;
export 'package:turso_dart/src/transaction_behavior.dart'
    show TransactionBehavior;

/// An open local database. Closing it also releases all its child handles.
abstract interface class Database {
  /// Opens an independent SQL session. The browser in-memory engine supports
  /// one session per database; a second call throws [UnsupportedError].
  Future<Connection> connect();

  /// Releases the database after earlier operations finish. Closing is not a
  /// cancellation signal for a pending sync request. Repeated calls are safe.
  Future<void> close();
}

/// A local database configured to synchronize with a remote database.
abstract interface class SyncedDatabase implements Database {
  /// Sends locally committed changes.
  Future<void> push();

  /// Applies remote changes and reports whether any were applied.
  Future<bool> pull();
}

/// An independent SQL session. Operations on a closed session fail with
/// [StateError].
abstract interface class Connection {
  /// Executes a statement and returns the affected row count.
  Future<int> execute(String sql, {Params? params});

  /// Executes a query and collects its result in column order.
  Future<QueryResult> query(String sql, {Params? params});

  /// Prepares a statement for repeated execution on this session.
  Future<Statement> prepare(String sql);

  /// Begins a transaction. Use its handle, not the parent connection, until
  /// it finishes.
  Future<Transaction> transaction({
    TransactionBehavior behavior = TransactionBehavior.deferred,
  });

  /// Releases the connection and its statements and rolls back active work.
  Future<void> close();
}

/// A reusable SQL statement.
abstract interface class Statement {
  /// Executes with new bindings and returns the affected row count.
  Future<int> execute({Params? params});

  /// Executes with new bindings and returns ordered columns and values.
  Future<QueryResult> query({Params? params});

  /// Releases the prepared statement.
  Future<void> close();
}

/// An explicit transaction on one connection.
abstract interface class Transaction {
  /// Prepares a statement that is invalidated when the transaction finishes.
  Future<Statement> prepare(String sql);

  /// Commits the changes, propagating any database error.
  Future<void> commit();

  /// Discards the changes.
  Future<void> rollback();
}

/// Runs work with automatic transaction cleanup.
extension ScopedTransaction on Connection {
  /// Commits when [action] returns successfully and rolls back if it throws.
  /// The callback must not commit or roll back the transaction itself.
  Future<T> inTransaction<T>(
    Future<T> Function(Transaction transaction) action, {
    TransactionBehavior behavior = TransactionBehavior.deferred,
  }) async {
    final tx = await transaction(behavior: behavior);
    final T result;
    try {
      result = await action(tx);
    } on Object {
      try {
        await tx.rollback();
      } on Object {
        // The owner may already have closed or rolled back the transaction.
        // Preserve the callback failure (and its stack) rather than masking it.
      }
      rethrow;
    }
    await tx.commit();
    return result;
  }
}

/// An error reported by the database, rather than use of a closed handle or
/// an unsupported backend.
final class DatabaseException implements Exception {
  /// Creates an exception with the engine's diagnostic message.
  const DatabaseException(this.message);

  /// The diagnostic from the backend.
  final String message;

  @override
  String toString() => 'DatabaseException: $message';
}
