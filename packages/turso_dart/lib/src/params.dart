import 'dart:convert';
import 'dart:typed_data';

/// Bindings for a SQL statement. Backends can inspect the original Dart
/// values without going through the native JSON representation.
sealed class Params {
  const Params();

  const factory Params.none() = NoParams;
  const factory Params.positional(List<Object?> values) = PositionalParams;
  const factory Params.named(Map<String, Object?> pairs) = NamedParams;

  /// Encodes the bindings for the native C ABI.
  String? encode() => switch (this) {
    NoParams() => null,
    PositionalParams(:final values) => jsonEncode(_encodeList(values)),
    NamedParams(:final pairs) => jsonEncode(_encodeMap(pairs)),
  };
}

/// A statement without bindings.
final class NoParams extends Params {
  /// Creates empty bindings.
  const NoParams();
}

/// Bindings for numbered or anonymous placeholders.
final class PositionalParams extends Params {
  /// Uses [values] in placeholder order.
  const PositionalParams(this.values);

  /// The original SQL values, including binary values as [Uint8List].
  final List<Object?> values;
}

/// Bindings keyed by SQL placeholder name, including its prefix.
final class NamedParams extends Params {
  /// Uses [pairs] to bind named placeholders.
  const NamedParams(this.pairs);

  /// The original names and SQL values.
  final Map<String, Object?> pairs;
}

Object? _encodeValue(Object? v) => switch (v) {
  null => null,
  int() => v,
  BigInt() when v == v.toSigned(64) && BigInt.from(v.toInt()) == v => v.toInt(),
  BigInt() => throw ArgumentError('SQL integers must fit signed 64 bits'),
  double() => v,
  bool() => v ? 1 : 0, // SQLite has no bool
  String() => v,
  Uint8List() => {r'$blob': base64Encode(v)},
  _ => throw ArgumentError('unsupported param type: ${v.runtimeType}'),
};

List<Object?> _encodeList(List<Object?> values) =>
    values.map(_encodeValue).toList();

Map<String, Object?> _encodeMap(Map<String, Object?> pairs) =>
    pairs.map((k, v) => MapEntry(k, _encodeValue(v)));
