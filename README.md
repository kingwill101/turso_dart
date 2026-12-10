# turso_dart

Dart binding for Turso, the evolution of libsql/re-write of sqlite

### Async database access

Use `package:turso_dart/async.dart` on native platforms and in the browser.
Native calls run on a worker isolate. On web, `openLocal` uses Turso's Wasm
engine for an in-memory database; it does not contact a database server.
`openSynced` and on-disk databases are currently native-only.

```dart
import 'package:turso_dart/async.dart' as turso;

Future<void> main() async {
  final db = await turso.openLocal(turso.LocalDbConfig(':memory:'));
  try {
    final conn = await db.connect();
    final result = await conn.query(
      'SELECT ? AS answer',
      params: const turso.Params.positional([42]),
    );
    print(result.columns); // [answer]
    print(result.rows.single); // [42]
  } finally {
    await db.close(); // Also closes its connections and statements.
  }
}
```

Query results keep column order, duplicate labels, and BLOB bytes. Use
`conn.inTransaction((tx) async { ... })` for automatic commit or rollback;
prepare statements through `tx` inside the callback. Existing native
`turso_dart.dart` and `isolate.dart` imports still return map-shaped rows.

### Run the browser example

From `packages/turso_dart` in this checkout:

```sh
node tool/setup-browser.mjs example/web/turso
cd example
flutter run -d chrome --no-web-resources-cdn \
  --web-header=Cross-Origin-Opener-Policy=same-origin \
  --web-header=Cross-Origin-Embedder-Policy=require-corp
```

The example inserts a bound value and displays **Read from Turso: Alice**.
For another app, run the setup tool with that app's `web/turso` output path.
Deploy the generated assets with the app and serve the same headers over
HTTPS (localhost works for development). See `packages/turso_dart/tool/README.md`
in this checkout for the browser test commands.

**Browser limits:** Use `LocalDbConfig(':memory:')` with default options.
Each database supports one connection; a second `connect()` throws rather
than aliasing that session. Closing the connection or database discards its
contents. Persistence and cloud sync are not implemented on web. Use `BigInt`
for SQL integers outside JavaScript's safe integer range (±9,007,199,254,740,991);
those integers are also returned as `BigInt` on web rather than rounded.

Local database
```Dart
  final path = await getApplicationSupportDirectory();
  final db = connect(LocalDbConfig('${path.path}/test.db'));
  final conn = db.connect();
  conn.execute(
    "CREATE TABLE IF NOT EXISTS test (id INTEGER PRIMARY KEY, name TEXT)",
  );
  conn.execute(
    "INSERT INTO test (name) VALUES (?1)",
    params: Params.positional(["Alice"]),
  );
  conn.execute(
    "INSERT INTO test (name) VALUES (:name)",
    params: Params.named({":name": "Bob"}),
  );
  final res = conn.query("SELECT * FROM test");
  print(res);
```

Sync database
```Dart

  final path = await getApplicationSupportDirectory();
  final db = connectSync(
    SyncDbConfig('${path.path}/sync.db', remoteUrl: "", authToken: ""),
  );
  final conn = db.connect();
  db.pull();
  conn.execute(
    "CREATE TABLE IF NOT EXISTS test (id INTEGER PRIMARY KEY, name TEXT)",
  );
  conn.execute(
    "INSERT INTO test (name) VALUES (?1)",
    params: Params.positional(["Alice"]),
  );
  conn.execute(
    "INSERT INTO test (name) VALUES (:name)",
    params: Params.named({":name": "Bob"}),
  );
  db.push();
  db.pull();
  final res = conn.query("SELECT * FROM user");
  print(res);
```