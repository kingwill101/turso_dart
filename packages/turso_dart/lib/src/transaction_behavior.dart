/// The SQLite locking behavior to request when starting a transaction.
enum TransactionBehavior {
  /// Defer acquiring write access until the first write.
  deferred,

  /// Request write access at the start of the transaction.
  immediate,

  /// Request an exclusive transaction.
  exclusive,
}
