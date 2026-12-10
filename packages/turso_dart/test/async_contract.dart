import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:turso_dart/async.dart';

/// Register these tests for each backend that can open an in-memory database.
void databaseContract(
  Future<Database> Function() openDatabase, {
  bool multipleConnections = true,
}) {
  late Database db;
  late Connection conn;
  setUp(() async {
    db = await openDatabase();
    addTearDown(() => db.close());
    conn = await db.connect();
  });

  test(
    'preserves column order, duplicate labels, nulls and binary data',
    () async {
      final bytes = Uint8List.fromList([0, 42, 255]);
      final result = await conn.query(
        'SELECT :a AS x, :b AS x, NULL AS n, :c AS text, 2.5 AS r',
        params: Params.named({':a': 1, ':b': bytes, ':c': 'ACr/'}),
      );
      expect(result.columns, ['x', 'x', 'n', 'text', 'r']);
      expect(result.rows.single, [1, bytes, null, 'ACr/', 2.5]);
      expect(result.rows.single[1], isA<Uint8List>());
      final empty = await conn.query('SELECT 1 AS a WHERE 0');
      expect(empty.columns, ['a']);
      expect(empty.rows, isEmpty);
    },
  );

  test('prepared statements can be rebound and report changes', () async {
    await conn.execute('CREATE TABLE t(id INTEGER PRIMARY KEY)');
    final insert = await conn.prepare('INSERT INTO t VALUES (?)');
    for (final id in [1, 2]) {
      expect(await insert.execute(params: Params.positional([id])), 1);
    }
    expect(await conn.execute('DELETE FROM t'), 2);
    expect(await conn.execute('DELETE FROM t'), 0);
    await insert.close();
    await insert.close();
    await expectLater(insert.execute(), throwsStateError);
  });

  test(
    'prepared queries clear old bindings and distinguish named prefixes',
    () async {
      final stmt = await conn.prepare(r'SELECT :x, $x');
      expect(
        (await stmt.query(
          params: const Params.named({':x': 10, r'$x': 20}),
        )).rows.single,
        [10, 20],
      );
      expect(
        (await stmt.query(params: const Params.named({':x': 30}))).rows.single,
        [30, null],
      );
      expect((await stmt.query()).rows.single, [null, null]);
    },
  );

  test('connections are never silently shared', () async {
    if (!multipleConnections) {
      // Never substitute a different in-memory database or alias this session.
      await expectLater(db.connect(), throwsUnsupportedError);
      expect((await conn.query('SELECT 1')).rows.single, [1]);
      return;
    }
    await conn.execute('CREATE TABLE t(id INTEGER PRIMARY KEY)');
    final other = await db.connect();
    await conn.execute('INSERT INTO t VALUES (11)');
    await other.execute('INSERT INTO t VALUES (22)');
    expect((await conn.query('SELECT last_insert_rowid()')).rows.single, [11]);
    expect((await other.query('SELECT last_insert_rowid()')).rows.single, [22]);
    await other.close();
    expect((await conn.query('SELECT COUNT(*) FROM t')).rows.single, [2]);
  });

  test('scoped transactions commit or roll back as a unit', () async {
    await conn.execute('CREATE TABLE t(id INTEGER)');
    expect(
      await conn.inTransaction((tx) async {
        final insert = await tx.prepare('INSERT INTO t VALUES (1)');
        return await insert.execute();
      }),
      1,
    );
    final failure = StateError('cancel this transaction');
    await expectLater(
      conn.inTransaction<void>((tx) async {
        await (await tx.prepare('INSERT INTO t VALUES (2)')).execute();
        throw failure;
      }),
      throwsA(same(failure)),
    );
    expect((await conn.query('SELECT id FROM t')).rows, [
      [1],
    ]);
  });

  test(
    'commit reports engine failures, then the connection is reusable',
    () async {
      final tx = await conn.transaction();
      final write = await tx.prepare('CREATE TABLE escaped(x)');
      // End it underneath the handle so that its subsequent COMMIT must fail.
      await (await tx.prepare('ROLLBACK')).execute();
      await expectLater(write.execute(), throwsStateError);
      await expectLater(tx.prepare('SELECT 1'), throwsStateError);
      await expectLater(tx.commit(), throwsA(isA<DatabaseException>()));
      expect(
        (await conn.query(
          "SELECT name FROM sqlite_master WHERE name = 'escaped'",
        )).rows,
        isEmpty,
      );
      final next = await conn.transaction();
      await next.rollback();
    },
  );

  test('transactions own their session and statements until finish', () async {
    final before = await conn.prepare('SELECT 1');
    final tx = await conn.transaction();
    final inside = await tx.prepare('SELECT 2');
    await expectLater(before.query(), throwsStateError);
    await expectLater(conn.execute('CREATE TABLE stray(x)'), throwsStateError);
    await tx.rollback();
    await expectLater(inside.query(), throwsStateError);
    expect((await before.query()).rows.single, [1]);
  });

  test(
    'closing a connection rolls back and invalidates its children',
    () async {
      await conn.execute('CREATE TABLE t(id INTEGER)');
      final other = multipleConnections ? await db.connect() : null;
      final tx = await conn.transaction();
      final insert = await tx.prepare('INSERT INTO t VALUES (1)');
      await insert.execute();
      await conn.close();
      if (other != null) {
        expect((await other.query('SELECT * FROM t')).rows, isEmpty);
      }
      await expectLater(insert.execute(), throwsStateError);
      await expectLater(tx.prepare('SELECT 1'), throwsStateError);
      await insert.close();
    },
  );

  test(
    'database close invalidates all live handles and is idempotent',
    () async {
      final stmt = await conn.prepare('SELECT 1');
      await Future.wait([db.close(), db.close()]);
      await expectLater(db.connect(), throwsStateError);
      await expectLater(conn.query('SELECT 1'), throwsStateError);
      await expectLater(stmt.query(), throwsStateError);
      await stmt.close();
      await conn.close();
    },
  );

  test('requests queued before close finish; later calls fail', () async {
    final first = conn.query('SELECT 1');
    final second = conn.query('SELECT 2');
    final closing = db.close();
    await expectLater(conn.query('SELECT 3'), throwsStateError);
    expect((await first).rows.single, [1]);
    expect((await second).rows.single, [2]);
    await closing;
  });

  test(
    'cleanup does not mask a callback error after connection close',
    () async {
      final failure = StateError('application failure');
      await expectLater(
        conn.inTransaction<void>((_) async {
          await conn.close();
          throw failure;
        }),
        throwsA(same(failure)),
      );
    },
  );
}
