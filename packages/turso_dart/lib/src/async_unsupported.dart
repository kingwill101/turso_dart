import 'package:turso_dart/src/async_api.dart';

/// Opens a local database if the platform has an async Turso backend.
Future<Database> openLocal(LocalDbConfig config) async =>
    throw UnsupportedError('No local Turso backend for this platform.');

/// Opens a syncing database if the platform has a sync-capable backend.
Future<SyncedDatabase> openSynced(SyncDbConfig config) async =>
    throw UnsupportedError('No Turso sync backend for this platform.');

/// The legacy isolate entry point is native-only.
Future<Database> openLegacy(Object config) async =>
    throw UnsupportedError('The isolate backend requires a native platform.');
