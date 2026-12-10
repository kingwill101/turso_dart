/// A materialized SQL result. Column names may repeat; values are addressed
/// by their position, not by name.
final class QueryResult {
  /// Creates a result from ordered [columns] and corresponding [rows].
  QueryResult(Iterable<String> columns, Iterable<Iterable<Object?>> rows)
    : columns = List.unmodifiable(columns),
      rows = List.unmodifiable(rows.map(List<Object?>.unmodifiable));

  /// Column labels in SELECT order, even if no rows matched.
  final List<String> columns;

  /// One value per column. SQL NULL is null; BLOB values are byte arrays.
  /// On web, SQL integers outside JavaScript's safe integer range are [BigInt].
  final List<List<Object?>> rows;
}
