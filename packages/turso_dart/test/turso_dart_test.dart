@TestOn('vm')
library;

import 'package:test/test.dart';
import 'package:turso_dart/isolate.dart' as legacy;
import 'package:turso_dart/turso_dart.dart' as native;

void main() {
  test('synchronous native queries retain their map result', () {
    final db = native.connect(native.LocalDbConfig(':memory:'));
    addTearDown(db.close);
    final conn = db.connect();
    addTearDown(conn.close);
    expect(conn.query('SELECT 1 AS n'), [
      {'n': 1},
    ]);
    final stmt = conn.prepare('SELECT 1')..close();
    expect(stmt.query, throwsStateError);
    conn.close();
    expect(() => conn.query('SELECT 1'), throwsStateError);
    db.close();
    expect(db.connect, throwsStateError);
  });

  test('legacy isolate queries retain map and base64 BLOB results', () async {
    final db = await legacy.connect(legacy.LocalDbConfig(':memory:'));
    addTearDown(db.close);
    final conn = await db.connect();
    final stmt = await conn.prepare("SELECT 1 AS n, 2 AS n, X'FF' AS b");
    expect(await stmt.query(), [
      {'n': 2, 'b': '/w=='},
    ]);
    await stmt.dispose();
    await stmt.dispose();
  });

  test(
    'legacy connection calls participate in its active transaction',
    () async {
      final db = await legacy.connect(legacy.LocalDbConfig(':memory:'));
      addTearDown(db.close);
      final conn = await db.connect();
      await conn.execute('CREATE TABLE t(id INTEGER)');
      final insert = await conn.prepare('INSERT INTO t VALUES (1)');
      final tx = await conn.transaction();
      await insert.execute();
      await conn.execute('INSERT INTO t VALUES (2)');
      final count = await tx.prepare('SELECT COUNT(*) AS n FROM t');
      expect((await count.query()).single['n'], 2);
      await tx.rollback();
      expect((await count.query()).single['n'], 0);
    },
  );
}
