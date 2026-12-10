import 'package:flutter/material.dart';
import 'package:turso_dart/async.dart' as turso;

void main() => runApp(const MaterialApp(home: DatabaseExample()));

class DatabaseExample extends StatefulWidget {
  const DatabaseExample({super.key});

  @override
  State<DatabaseExample> createState() => _DatabaseExampleState();
}

class _DatabaseExampleState extends State<DatabaseExample> {
  late final result = _query();

  Future<String> _query() async {
    final db = await turso.openLocal(turso.LocalDbConfig(':memory:'));
    try {
      final conn = await db.connect();
      await conn.execute('CREATE TABLE users(name TEXT)');
      await conn.execute(
        'INSERT INTO users VALUES (?)',
        params: const turso.Params.positional(['Alice']),
      );
      final users = await conn.query('SELECT name FROM users');
      return 'Read from Turso: ${users.rows.single.single}';
    } finally {
      await db.close();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Turso in-memory database')),
    body: Center(
      child: FutureBuilder<String>(
        future: result,
        builder: (context, snapshot) => Text(
          snapshot.hasError
              ? 'Unable to open or query Turso: ${snapshot.error}'
              : snapshot.data ?? 'Opening database…',
        ),
      ),
    ),
  );
}
