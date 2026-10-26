// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import 'package:inkflux_storage/inkflux_storage.dart';

/// What the library needs to know about, and do with, files that are on the
/// server and may or may not be in the cache. `LazyFiles` does it in this
/// isolate; `RemoteLazyFiles` asks the isolate that runs the sync.
abstract class CloudFiles {
  /// Whether the file at [path] is on the server only.
  Future<bool> isCloudOnly(StoragePath path);

  /// The cloud-only files directly in [folder], as library entries.
  Future<List<StorageEntry>> cloudEntries(StoragePath folder);

  /// The files directly in [folder] that have a downloaded copy that is
  /// recorded as synced.
  Future<Set<StoragePath>> cachedCopiesIn(StoragePath folder);

  /// All cloud-only files in [folder] and below it.
  Future<List<StoragePath>> cloudOnlyUnder(StoragePath folder);

  /// Downloads the file at [path] into the cache.
  Future<void> fetch(StoragePath path);

  /// Removes the downloaded copy of [path], keeping the file on the server.
  Future<void> evict(StoragePath path);

  /// Deletes a file that is on the server only.
  Future<void> deleteCloudOnly(StoragePath path);

  /// Downloads [path] if the server has a newer version; quietly false if not
  /// possible in time.
  Future<bool> refreshIfNewer(
    StoragePath path, {
    Duration timeout = const Duration(seconds: 4),
  });

  /// Changes that do not happen in the cache folder (a cloud-only file that
  /// was deleted).
  Stream<StorageChange> get changes;

  void dispose();
}
