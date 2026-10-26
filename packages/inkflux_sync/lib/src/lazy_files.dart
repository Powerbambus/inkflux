// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Files that are on the server but not in the cache: fetching, removing the
/// downloaded copy, and deleting them on the server.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';

import 'cloud_files.dart';
import 'sync_index.dart';

/// Opens the server storage for one operation. [LazyFiles] closes it again.
typedef RemoteOpener = Future<NoteStorage> Function();

/// The operations on files that a sync run left on the server ("placeholders",
/// see `SyncEngine.lazyDownload`).
///
/// It shares the index with the sync runs ([CachedIndexStore]), marks the path
/// it works on as busy so that a run leaves it alone, and writes to the same
/// local storage that the library shows, so the library sees the changes.
class LazyFiles implements CloudFiles {
  LazyFiles({
    required this.local,
    required this.openRemote,
    required this.indexStore,
  });

  final NoteStorage local;
  final RemoteOpener openRemote;
  final CachedIndexStore indexStore;

  final _fetching = <StoragePath, Future<void>>{};
  final _changes = StreamController<StorageChange>.broadcast();

  /// Changes that do not happen in [local]: a file deleted on the server that
  /// was never here.
  @override
  Stream<StorageChange> get changes => _changes.stream;

  /// Whether the file at [path] is on the server only.
  @override
  Future<bool> isCloudOnly(StoragePath path) async =>
      (await indexStore.load())[path]?.isPlaceholder ?? false;

  /// Downloads the file at [path] into the cache. Does nothing if it is
  /// there. Throws `Offline` (and the other storage failures) if the server
  /// cannot be used; nothing is changed then.
  @override
  Future<void> fetch(StoragePath path) {
    final running = _fetching[path];
    if (running != null) return running;
    // The callback must not return the removed future: whenComplete would
    // wait for it, that is, for itself.
    final task = _fetch(path).whenComplete(() {
      _fetching.remove(path);
    });
    return _fetching[path] = task;
  }

  Future<void> _fetch(StoragePath path) async {
    final index = await indexStore.load();
    final record = index[path];
    if (record == null || !record.isPlaceholder) {
      if (await local.stat(path) != null) return;
      throw NotFound(path.value);
    }
    index.busy.add(path);
    try {
      final remote = await openRemote();
      try {
        final StorageRead read;
        try {
          read = await remote.read(path);
        } on NotFound {
          index.remove(path); // deleted on the server meanwhile
          await indexStore.save(index);
          rethrow;
        }
        final version = await _writeLocal(path, read.bytes);
        index[path] = SyncRecord(
          kind: record.kind,
          local: version,
          remote: read.version,
          size: read.bytes.length,
          modified: record.modified,
        );
        await indexStore.save(index);
      } finally {
        await remote.close();
      }
    } finally {
      index.busy.remove(path);
    }
  }

  Future<VersionToken> _writeLocal(StoragePath path, Uint8List bytes) async {
    try {
      return await local.write(path, bytes);
    } on NotFound {
      await _ensureFolder(path.parent!);
      return local.write(path, bytes);
    } on AlreadyExists {
      // A copy is here already (see the sync engine); keep it.
      return (await local.stat(path))!.version;
    }
  }

  Future<void> _ensureFolder(StoragePath folder) async {
    if (folder.isRoot || await local.stat(folder) != null) return;
    await _ensureFolder(folder.parent!);
    try {
      await local.createFolder(folder);
    } on AlreadyExists {
      // Created meanwhile.
    }
  }

  /// Makes sure the copy of [path] is current before it is opened: asks the
  /// server for the token of that one file and downloads it if it is newer.
  /// Returns true if it downloaded.
  ///
  /// Quiet by design: with no connection, a slow server (after [timeout]), a
  /// missing file, a copy that was changed here, or a file that is being worked
  /// on, it does nothing and the local copy is opened as it is. The normal sync
  /// settles all of those cases later.
  @override
  Future<bool> refreshIfNewer(
    StoragePath path, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final index = await indexStore.load();
    final record = index[path];
    if (record == null ||
        record.isFolder ||
        record.isPlaceholder ||
        index.busy.contains(path)) {
      return false;
    }
    try {
      return await _refresh(path, index, record).timeout(timeout);
    } on TimeoutException {
      return false;
    } on StorageException {
      return false;
    }
  }

  Future<bool> _refresh(
    StoragePath path,
    SyncIndex index,
    SyncRecord record,
  ) async {
    final remote = await openRemote();
    try {
      final entry = await remote.stat(path);
      if (entry == null || entry.isFolder || entry.version == record.remote) {
        return false;
      }
      // Only a copy that is still exactly the synced one may be replaced.
      final here = await local.stat(path);
      if (here == null || here.version != record.local) return false;
      if (index.busy.contains(path)) return false;
      index.busy.add(path);
      try {
        final read = await remote.read(path);
        final version = await local.write(
          path,
          read.bytes,
          expected: record.local,
        );
        index[path] = SyncRecord(
          kind: record.kind,
          local: version,
          remote: read.version,
          size: read.bytes.length,
          modified: entry.modified,
        );
        await indexStore.save(index);
        return true;
      } finally {
        index.busy.remove(path);
      }
    } finally {
      await remote.close();
    }
  }

  /// Removes the downloaded copy of [path] and keeps the file on the server.
  /// It is a placeholder afterwards. Refuses (`StorageConflict`) if the copy
  /// was changed here since the last sync, because then it is not on the
  /// server yet.
  @override
  Future<void> evict(StoragePath path) async {
    final index = await indexStore.load();
    final record = index[path];
    if (record == null || record.isFolder || record.isPlaceholder) return;
    index.busy.add(path);
    try {
      final entry = await local.stat(path);
      if (entry != null && entry.version != record.local) {
        throw StorageConflict(
          path.value,
          expected: record.local!,
          actual: entry.version,
        );
      }
      if (entry != null) await local.deleteFile(path);
      index[path] = SyncRecord(
        kind: record.kind,
        remote: record.remote,
        size: record.size ?? entry?.size,
        modified: record.modified ?? entry?.modified,
      );
      await indexStore.save(index);
    } finally {
      index.busy.remove(path);
    }
  }

  /// Deletes a file that is on the server only. Needs a connection.
  @override
  Future<void> deleteCloudOnly(StoragePath path) async {
    final index = await indexStore.load();
    final record = index[path];
    if (record == null || !record.isPlaceholder) return;
    index.busy.add(path);
    try {
      final remote = await openRemote();
      try {
        try {
          await remote.deleteFile(path);
        } on NotFound {
          // Gone already.
        }
      } finally {
        await remote.close();
      }
      index.remove(path);
      await indexStore.save(index);
      if (!_changes.isClosed) {
        _changes.add(StorageChange(kind: ChangeKind.removed, path: path));
      }
    } finally {
      index.busy.remove(path);
    }
  }

  /// The cloud-only files directly in [folder] that are not in [localNames],
  /// as library entries.
  @override
  Future<List<StorageEntry>> cloudEntries(StoragePath folder) async {
    final index = await indexStore.load();
    return [
      for (final p in index.childrenOf(folder))
        if (index[p]!.isPlaceholder) _entryOf(p, index[p]!),
    ];
  }

  /// All cloud-only files in [folder] and below it.
  @override
  Future<List<StoragePath>> cloudOnlyUnder(StoragePath folder) async {
    final index = await indexStore.load();
    return [
      for (final p in index.paths)
        if (p.isWithin(folder) && p != folder && index[p]!.isPlaceholder) p,
    ];
  }

  StorageEntry _entryOf(StoragePath path, SyncRecord record) => StorageEntry(
    path: path,
    kind: record.kind,
    size: record.size ?? 0,
    modified:
        record.modified ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    version: record.remote ?? const VersionToken(''),
    availability: EntryAvailability.cloudOnly,
  );

  @override
  Future<Set<StoragePath>> cachedCopiesIn(StoragePath folder) async {
    final index = await indexStore.load();
    return {
      for (final p in index.childrenOf(folder))
        if (!index[p]!.isFolder && !index[p]!.isPlaceholder) p,
    };
  }

  @override
  void dispose() => unawaited(_changes.close());
}
