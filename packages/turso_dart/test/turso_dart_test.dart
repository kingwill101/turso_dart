@TestOn('vm')
library;

import 'package:test/test.dart';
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
}
