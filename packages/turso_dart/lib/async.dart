/// Asynchronous Turso database access. The native backend runs off the
/// caller's isolate. Platforms without a backend fail when opening a database.
library;

export 'src/async_api.dart';
export 'src/async_unsupported.dart'
    if (dart.library.io) 'src/async_native.dart'
    show openLocal, openSynced;
