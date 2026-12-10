# A portable API for Turso Dart

**Proposal:** add an opt-in `package:turso_dart/async.dart` entry point. Give it one
asynchronous Dart contract, implemented first by the existing native binding
and later by Turso's browser Wasm distribution. Keep `turso_dart.dart`
synchronous and native-only. Existing `isolate.dart` callers should not have to
migrate as part of this work.

The compatibility baseline is [Turso 0.8.4](https://docs.rs/turso/0.8.4/turso/).
The native binding uses its SDK kits, not the high-level `turso` crate: a
method in the Rust reference is not necessarily already in our C ABI.

**Implemented:** steps 1–3. The async API runs on the native worker and on
Turso Wasm 0.8.4 in a browser. The Wasm distribution owns one session per
`:memory:` database, so it rejects a second connection instead of aliasing it.
The next milestone is OPFS persistence, verified across a page reload; browser
cloud sync is a separate milestone.

## Where the boundary goes

Use ordinary Dart `abstract interface class` handles. These are the public
contract; don't introduce a second set of identical “driver” interfaces.
Select the implementation **once, when opening a database**, with a conditional
import. All subsequent calls go through the returned handles. The common
library must not import `dart:ffi`, `dart:isolate`, `dart:js_interop`, or their
implementation files.

| Contract (proposed names) | Responsibility |
| --- | --- |
| `openLocal`, `openSynced` | Return `Future<Database>` and `Future<SyncedDatabase>` respectively. Distinguish a memory database from persistent storage; a browser storage name isn't a native filesystem path. |
| `Database`, `SyncedDatabase` | Connect and close. Only `SyncedDatabase` offers `push` and `pull`; add checkpoint and stats here when implemented. Don't offer sync on a local handle and fail later. |
| `Connection`, `Statement` | Execute with parameters and return a `Future<int>` change count; query and return rows; prepare reusable statements and close handles. Use one representation of parameters and results, not native pointers, JSON strings, or JS objects. |
| `Transaction` | Keep operations on one connection until commit or rollback. Provide a scoped transaction helper that rolls back on failure and propagates commit errors. Don't rely on garbage collection for rollback. |

For example, the same code should run on a Dart VM and in a browser:

```dart
import 'package:turso_dart/async.dart' as turso;

Future<void> main() async {
  final db = await turso.openLocal(turso.LocalDbConfig(':memory:'));
  try {
    final conn = await db.connect();
    try {
      final rows = await conn.query(
        'SELECT ? AS answer',
        params: turso.Params.positional([42]),
      );
      // rows contains one row whose 'answer' is 42.
    } finally {
      await conn.close();
    }
  } finally {
    await db.close();
  }
}
```

Two rules matter more than matching method names:

- **Values and errors:** preserve null, text, numbers and BLOBs (`Uint8List`).
  Define query results as ordered columns plus ordered values so duplicate
  column names survive; a map can be a convenience view. Test the signed
  64-bit integer boundary in JS as well as on the VM; never silently round.
  Keep native JSON encoding and JS conversions inside their adapters.
  Distinguish database errors, closed handles and unsupported operations.
- **Ownership:** close is explicit and idempotent. Closing a parent releases
  or invalidates its children. A second connection must not silently redirect
  the first connection's statements or transactions. Reject unsupported
  configuration at open time rather than ignoring it (e.g. a native VFS on
  web). Don't add a public flag for every backend difference.

## Implementation order and acceptance checks

1. **Establish native correctness before copying its behavior.** Replace the
   empty package test with in-memory database tests. Fix the discarded `COMMIT`
   result in `rust/src/transaction.rs`; exercise a failing commit, rollback,
   statement reuse and affected-row counts. Keep the existing entry points
   passing. Add a regression for the sync long-poll timeout: Dart currently
   serializes milliseconds while Rust deserializes `Option<Duration>`.
2. **Ship the contract with one real backend.** Factor the worker in
   `lib/isolate.dart` into the native adapter instead of wrapping blocking FFI
   calls in `Future.value`. Give each connection its own handle ID (the worker
   currently has one mutable `conn`); return actual change counts, release
   handles, stop the worker on close, and propagate failures to pending calls.
   Share neutral types and keep legacy entry points as compatible adapters.
   Gate: run a reusable contract suite against native, including two live
   connections, BLOB round trips, duplicate column names, error propagation,
   and use after close. Compile a web consumer of the contract without FFI;
   until a real backend exists it must report unsupported at open.
3. **Prove one browser workflow before expanding the API.** Use JS interop to
   call the stable [`@tursodatabase/database-wasm`](https://www.npmjs.com/package/@tursodatabase/database-wasm)
   rather than porting our native Tokio/TLS stack. Bundle the matching module,
   worker and Wasm assets and document how a Flutter app serves them. Start
   with `:memory:`: run the same create/insert/parameterized-select/close test
   in a real browser. Check handle and transaction semantics, integers, and
   errors before claiming parity. Update the Flutter example to use the
   portable import and avoid `path_provider` on web. A successful web compile
   alone is not the acceptance test.
4. **Add persistence and sync as separate milestones.** For persistence, verify
   an origin-private filesystem (OPFS) database survives a page reload; document
   secure-context and cross-origin-isolation headers for the worker. For sync,
   use upstream's [`sync-wasm` example](https://github.com/tursodatabase/turso/tree/main/examples/javascript/sync-wasm-vite)
   as the reference. Exercise push/pull against a disposable test database
   before enabling `openSynced` on web. Never bundle a privileged cloud token.
5. **Expand Rust feature coverage incrementally.** First add read-only opens,
   last insert row ID, autocommit state, busy/query timeouts, and sync
   checkpoint/stats. Next consider partial sync, encryption, row streaming, and
   parameterized/transactional batches. Test each advertised operation on the
   backend that implements it. Defer interrupt until it can reach an in-flight
   query (a command queued behind a blocking query cannot cancel it). Leave
   native extensions, custom I/O, codecs and callbacks out of the portable
   contract unless there's a concrete use case.

The first deliverable is **the native-backed async entry point and its contract
tests**, not a rewrite of the native binding or a promise of full browser parity.
