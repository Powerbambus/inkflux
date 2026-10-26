// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The parts of the sync that need `dart:io` and `dart:isolate`: the index in
/// a file, and the connection to a host in a background isolate.
library;

export 'src/file_index_store.dart' show FileSyncIndexStore;
export 'src/isolate_connection.dart'
    show IsolateConnection, runSyncHostInIsolate;
