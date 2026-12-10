@TestOn('browser')
library;

import 'package:test/test.dart';
import 'package:turso_dart/async.dart';

import 'async_contract.dart';

void main() {
  databaseContract(
    () => openLocal(LocalDbConfig(':memory:')),
    multipleConnections: false,
  );

  test(
    'web rejects persistence, sync and unsupported native options',
    () async {
      await expectLater(
        openLocal(LocalDbConfig('file.db')),
        throwsUnsupportedError,
      );
      await expectLater(
        openLocal(LocalDbConfig(':memory:', vfs: 'syscall')),
        throwsUnsupportedError,
      );
      await expectLater(
        openSynced(
          SyncDbConfig('demo.db', remoteUrl: 'https://example.invalid'),
        ),
        throwsUnsupportedError,
      );
    },
  );

  test(
    'web preserves integers that cannot round-trip through JS Number',
    () async {
      final db = await openLocal(LocalDbConfig(':memory:'));
      addTearDown(db.close);
      final conn = await db.connect();
      final min = -(BigInt.one << 63);
      final max = (BigInt.one << 63) - BigInt.one;
      final result = await conn.query(
        'SELECT ?, ?, 9007199254740993',
        params: Params.positional([min, max]),
      );
      expect(result.rows.single, [min, max, BigInt.parse('9007199254740993')]);
      await expectLater(
        conn.query('SELECT ?', params: Params.positional([max + BigInt.one])),
        throwsArgumentError,
      );
    },
  );
}
