// Typed interop with @tursodatabase/database-wasm 0.8.4's browser bundle.
// Keep Wasm loading, integer conversion and statement presentation here;
// nothing in the public async contract depends on JavaScript.
part of 'async_web.dart';

@JS('document.baseURI')
external String get _baseUri;

@JS('globalThis.crossOriginIsolated')
external bool? get _isolated;

@JS('BigInt')
external JSBigInt _bigInt(String decimal);

@JS('String')
external String _decimal(JSAny value);

extension type _Module(JSObject _) implements JSObject {
  external JSPromise<_Engine> connect(String path);
}

/// The upstream Database object is one SQL session, not a connection pool.
extension type _Engine(JSObject _) implements JSObject {
  /// Loads the app's own copy. Never downloads executable code from a CDN.
  static Future<_Engine> open() async {
    if (_isolated != true) {
      throw UnsupportedError(
        'Turso Wasm requires cross-origin isolation. Serve the app over '
        'HTTPS or localhost with COOP: same-origin and COEP: require-corp.',
      );
    }
    final url = Uri.parse(_baseUri).resolve('turso/main.es.js');
    try {
      final module = _Module(await importModule(url.toString().toJS).toDart);
      return await module.connect(':memory:').toDart;
    } on Object catch (e) {
      throw DatabaseException('Could not open Turso Wasm from $url: $e');
    }
  }

  external bool get inTransaction;
  @JS('prepare')
  external _JsStatement _prepare(String sql);
  _Prepared prepare(String sql) => _Prepared(_prepare(sql));
  external JSPromise<JSAny?> close();
}

extension type _Column(JSObject _) implements JSObject {
  external String get name;
}

extension type _RunResult(JSObject _) implements JSObject {
  external int get changes;
}

/// The pinned Promise wrapper exposes the resolved native statement via
/// `stmt.must()` after connect. Its slot metadata preserves `:x` vs `$x`,
/// unlike upstream's JS named-object shorthand which strips both prefixes.
extension type _Resolved(JSObject _) implements JSObject {
  external _Slots must();
}

extension type _Slots(JSObject _) implements JSObject {
  external int parameterCount();
  external String? parameterName(int index);
  external void bindAt(int index, JSAny? value);
}

/// One prepared Wasm statement.
extension type _JsStatement(JSObject _) implements JSObject {
  external _Resolved get stmt;
  external void raw(bool enabled);
  external void safeIntegers(bool enabled);
  external JSArray<_Column> columns();
  external JSPromise<_RunResult> run();
  external JSPromise<JSArray<JSArray<JSAny?>>> all();
  external void close();
}

class _Prepared {
  _Prepared(this._statement);
  final _JsStatement _statement;
  final _bound = <int>{};

  void close() => _statement.close();

  // SQLite reset rewinds execution, but does not clear bound values.
  void _bind(Params? params) {
    final slots = _statement.stmt.must();
    for (final i in _bound) {
      slots.bindAt(i, null);
    }
    _bound.clear();
    void bind(int i, Object? value) {
      slots.bindAt(i, _encode(value));
      _bound.add(i);
    }

    switch (params) {
      case null || NoParams():
        break;
      case PositionalParams(:final values):
        if (values.length > slots.parameterCount()) {
          throw const DatabaseException('Too many positional SQL parameters');
        }
        for (var i = 0; i < values.length; i++) {
          bind(i + 1, values[i]);
        }
      case NamedParams(:final pairs):
        final indexes = <String, int>{};
        final count = slots.parameterCount();
        for (var i = 1; i <= count; i++) {
          if (slots.parameterName(i) case final name?) indexes[name] = i;
        }
        for (final entry in pairs.entries) {
          final index = indexes[entry.key];
          if (index == null) {
            throw DatabaseException('Unknown SQL parameter: ${entry.key}');
          }
          bind(index, entry.value);
        }
    }
  }

  /// Returns affected rows, not the last row id.
  Future<int> execute(Params? params) async {
    _bind(params);
    return (await _statement.run().toDart).changes;
  }

  /// Uses raw row arrays so duplicate labels do not overwrite values.
  Future<QueryResult> query(Params? params) async {
    _statement
      ..raw(true)
      ..safeIntegers(true);
    _bind(params);
    final rows = await _statement.all().toDart;
    return QueryResult(
      _statement.columns().toDart.map((c) => c.name),
      rows.toDart.map((r) => r.toDart.map(_decode)),
    );
  }
}

// Dart compiled to JS cannot exactly represent every SQLite INTEGER as int.
// Accept BigInt explicitly and return it outside the JS safe integer range.
const _maxSafe = 9007199254740991;
final _maxSafeBig = BigInt.from(_maxSafe);

JSAny? _encode(Object? value) => switch (value) {
  null => null,
  bool v => (v ? 1 : 0).toJS,
  int v when v >= -_maxSafe && v <= _maxSafe => v.toJS,
  int _ => throw ArgumentError('Use BigInt for integers beyond 53 bits on web'),
  BigInt v when v == v.toSigned(64) => _bigInt(v.toString()),
  BigInt _ => throw ArgumentError('SQL integers must fit signed 64 bits'),
  double v => v.toJS,
  String v => v.toJS,
  Uint8List v => v.toJS,
  _ => throw ArgumentError('Unsupported SQL parameter: ${value.runtimeType}'),
};

Object? _decode(JSAny? value) {
  if (value == null) return null;
  if (value.typeofEquals('bigint')) {
    final n = BigInt.parse(_decimal(value));
    return n.abs() <= _maxSafeBig ? n.toInt() : n;
  }
  if (value.isA<JSUint8Array>()) {
    return Uint8List.fromList((value as JSUint8Array).toDart);
  }
  if (value.isA<JSNumber>()) return (value as JSNumber).toDartDouble;
  if (value.isA<JSString>()) return (value as JSString).toDart;
  throw const FormatException('Unexpected Turso Wasm result type');
}
