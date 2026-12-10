@TestOn('vm')
library;

import 'package:test/test.dart';
import 'package:turso_dart/async.dart';

import 'async_contract.dart';

void main() {
  databaseContract(() => openLocal(LocalDbConfig(':memory:')));

  test('invalid sync configuration reports a startup error', () async {
    await expectLater(
      openSynced(SyncDbConfig(':memory:', remoteUrl: 'invalid:address')),
      throwsA(
        isA<DatabaseException>().having(
          (e) => e.message,
          'message',
          contains('unsupported remote URL scheme'),
        ),
      ),
    );
  });

  test(
    'a sync replica can open and read locally without contacting a server',
    () async {
      final db = await openSynced(
        SyncDbConfig(
          ':memory:',
          remoteUrl: 'http://127.0.0.1:1',
          longPollTimeout: const Duration(milliseconds: 125),
        ),
      );
      addTearDown(db.close);
      final conn = await db.connect();
      expect((await conn.query('SELECT 1')).rows.single, [1]);
    },
  );

  test('native query preserves the full signed 64-bit integer range', () async {
    final db = await openLocal(LocalDbConfig(':memory:'));
    addTearDown(db.close);
    final conn = await db.connect();
    const bounds = [-9223372036854775808, 9223372036854775807];
    final result = await conn.query(
      'SELECT ?, ?',
      params: const Params.positional(bounds),
    );
    expect(result.rows.single, bounds);
  });
}
