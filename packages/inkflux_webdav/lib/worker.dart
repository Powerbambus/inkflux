// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The entry of the background isolate that does the sync of a Nextcloud.
library;

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_storage/local.dart';
import 'package:inkflux_sync/inkflux_sync.dart';
import 'package:inkflux_sync/io.dart';

import 'src/webdav_storage.dart';

/// The entry of the background isolate that does the sync. Listing a big
/// server, reading the answers, comparing thousands of files and writing the
/// index keep a thread busy for a long time; on the thread of the app that
/// would stop the screen from updating.
///
/// [start] is `[SendPort, config]`, the config as made by
/// the app (`NextcloudService.workerConfig`): plain data only, because it crosses to
/// another isolate.
///
/// Nothing here may use a Flutter plugin (they live in the main isolate): the
/// password, for example, is read there and passed in the config.
@pragma('vm:entry-point')
void syncWorkerEntry(List<Object?> start) {
  LocalFolderStorage? cache;
  runSyncHostInIsolate(start, (config, emit) {
    final cacheFolder = LocalFolderStorage(config['cachePath']! as String);
    cache = cacheFolder;
    final server = Uri.parse(config['server']! as String);
    final user = config['username']! as String;
    final password = config['password']! as String;
    final root = StoragePath.parse(config['remoteRoot']! as String);
    return SyncHost(
      local: cacheFolder,
      openRemote: () async => WebDavStorage.nextcloud(
        server: server,
        username: user,
        appPassword: password,
        baseFolder: root,
      ),
      indexStore: FileSyncIndexStore(config['indexPath']! as String),
      folders: [
        for (final f in config['folders']! as List<Object?>)
          StoragePath.parse(f! as String),
      ],
      emit: emit,
    );
  }, dispose: () async => cache?.close());
}
