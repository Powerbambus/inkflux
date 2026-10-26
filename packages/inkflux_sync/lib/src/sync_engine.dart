// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The two-way sync between a cache and a remote storage.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';

import 'sync_index.dart';
import 'sync_report.dart';

/// What happens when a note changed on both sides.
enum ConflictPolicy {
  /// Keep both: the local version becomes a conflict copy next to the note.
  keepBoth,

  /// The version with the later modification time replaces the other. Equal
  /// times fall back to [keepBoth]. This is the only policy that can discard
  /// a version.
  newerWins,
}

/// Syncs [local] (the cache the app works on) with [remote] (the server).
///
/// Both are [NoteStorage]s rooted at the folders that correspond to each
/// other: for the app folder mode the remote is rooted at the base folder, for
/// the whole-Nextcloud mode at the server root. The engine does not know
/// either; to sync only a part, pass its folder to [sync].
///
/// The comparison is three-way against the [SyncIndex]: a side "changed" if
/// its version token differs from the one recorded at the last sync. The rules:
///
/// - Only one side changed: the change is copied over. Writes carry the token
///   that was read, so a file edited meanwhile is never overwritten; the path
///   is reported as a [SyncProblem] and retried at the next run.
/// - Both sides changed: if the contents are equal nothing is copied,
///   otherwise the [ConflictPolicy] decides.
/// - Deleted on one side, unchanged on the other: the deletion is copied.
///   Deleted on one side, changed on the other: the change wins and the file
///   is copied back.
/// - A folder deleted on one side is deleted on the other when it is empty
///   after its content was synced; otherwise it is restored.
///
/// Files that are neither notes nor PDFs are ignored (see [include]). Runs are
/// serialized: a second call waits for the first.
class SyncEngine {
  SyncEngine({
    required this.local,
    required this.remote,
    required this.indexStore,
    this.policy = ConflictPolicy.keepBoth,
    DateTime Function()? clock,
    bool Function(StorageEntry entry)? include,
  }) : _clock = clock ?? DateTime.now,
       include = include ?? _defaultInclude;

  final NoteStorage local;
  final NoteStorage remote;
  final SyncIndexStore indexStore;
  final ConflictPolicy policy;

  /// Which entries take part. By default folders, notes and PDF files.
  final bool Function(StorageEntry entry) include;

  final DateTime Function() _clock;

  static bool _defaultInclude(StorageEntry e) => e.kind != EntryKind.other;

  Future<void> _tail = Future.value();

  /// Syncs [folder] and, with [recursive], everything below it.
  ///
  /// Throws `Offline` (or `Unavailable`) if the server cannot be reached; the
  /// index is saved with what was done until then. Other failures are
  /// collected per path in [SyncReport.problems].
  Future<SyncReport> sync({
    StoragePath folder = StoragePath.root,
    bool recursive = true,
  }) {
    final run = _tail.then((_) => _run(folder, recursive));
    _tail = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<SyncReport> _run(StoragePath folder, bool recursive) async {
    final index = await indexStore.load();
    final run = _Run(index, SyncReport(), recursive);
    try {
      // A root that is gone (an unmounted folder, a renamed server folder)
      // must not look like "everything was deleted". The same holds for a
      // folder that was synced before and is asked for by name.
      if (folder.isRoot || index[folder] != null) {
        for (final storage in [local, remote]) {
          if (await storage.stat(folder) == null) {
            throw NotFound(folder.value, 'the synced folder is missing');
          }
        }
      }
      await _ensureFolder(local, folder);
      await _ensureFolder(remote, folder);
      // Remember the folder itself, so that a later run notices when it has
      // vanished on one side (see above).
      if (!folder.isRoot) {
        index[folder] = const SyncRecord(kind: EntryKind.folder);
      }
      await _syncFolder(folder, run);
    } finally {
      await indexStore.save(index);
    }
    return run.report;
  }

  // --- folders ------------------------------------------------------------

  Future<void> _syncFolder(StoragePath folder, _Run run) async {
    final l = await _children(local, folder);
    final r = await _children(remote, folder);
    final names = {...l.keys, ...r.keys}.toList()..sort();
    for (final name in names) {
      final path = folder.join(name);
      final le = l[name];
      final re = r[name];
      final base = run.index[path];
      try {
        final isFolder = (le ?? re)!.isFolder;
        if ((le != null && re != null && le.isFolder != re.isFolder) ||
            (base != null && base.isFolder != isFolder)) {
          throw InvalidPath(
            path.value,
            'a file on one side and a folder on the other',
          );
        }
        if (isFolder) {
          await _syncFolderEntry(path, le, re, base, run);
        } else {
          await _syncFile(path, le, re, base, run);
        }
      } on Offline {
        rethrow;
      } on Unavailable {
        rethrow;
      } on StorageException catch (e) {
        run.report.problems.add(SyncProblem(path, e));
      }
    }
    // Records whose entries are gone from both sides.
    for (final path in run.index.paths.toList()) {
      if (path.parent == folder && !names.contains(path.name)) {
        run.index.remove(path);
      }
    }
  }

  Future<void> _syncFolderEntry(
    StoragePath path,
    StorageEntry? le,
    StorageEntry? re,
    SyncRecord? base,
    _Run run,
  ) async {
    const record = SyncRecord(kind: EntryKind.folder);
    if (le != null && re != null) {
      run.index[path] = record;
      if (run.recursive) await _syncFolder(path, run);
      return;
    }
    if (base == null) {
      // New on one side: create it on the other.
      await _ensureFolder(le == null ? local : remote, path);
      run.index[path] = record;
      if (run.recursive) await _syncFolder(path, run);
      return;
    }
    // Deleted on one side. Sync the content first: unchanged files are
    // deleted, changed ones are copied back (which recreates the folder).
    if (run.recursive) await _syncFolder(path, run);
    final existing = le == null ? remote : local;
    final missing = le == null ? local : remote;
    try {
      await existing.deleteFolder(path);
      (le == null ? run.report.deletedRemotely : run.report.deletedLocally).add(
        path,
      );
      run.index.remove(path);
    } on FolderNotEmpty {
      // Something is left (a changed file, an ignored file): restore.
      await _ensureFolder(missing, path);
      run.index[path] = record;
    } on NotFound {
      run.index.remove(path);
    }
  }

  // --- files --------------------------------------------------------------

  Future<void> _syncFile(
    StoragePath path,
    StorageEntry? le,
    StorageEntry? re,
    SyncRecord? base,
    _Run run,
  ) async {
    final localChanged =
        le != null && (base == null || base.local != le.version);
    final remoteChanged =
        re != null && (base == null || base.remote != re.version);

    if (le == null && re == null) {
      run.index.remove(path);
    } else if (base == null) {
      if (re == null) {
        await _upload(path, run, created: true);
      } else if (le == null) {
        await _download(path, null, run);
      } else {
        await _bothChanged(path, le, re, run);
      }
    } else if (le == null) {
      // Deleted locally.
      if (remoteChanged) {
        await _download(path, null, run);
      } else {
        await remote.deleteFile(path);
        run.report.deletedRemotely.add(path);
        run.index.remove(path);
      }
    } else if (re == null) {
      // Deleted on the server.
      if (localChanged) {
        await _upload(path, run, created: true);
      } else {
        await local.deleteFile(path);
        run.report.deletedLocally.add(path);
        run.index.remove(path);
      }
    } else if (localChanged && remoteChanged) {
      await _bothChanged(path, le, re, run);
    } else if (localChanged) {
      await _upload(path, run, expected: base.remote);
    } else if (remoteChanged) {
      await _download(path, le.version, run);
    }
  }

  /// Copies the cache file to the server. With [created] the file must not
  /// exist there, otherwise [expected] is its current token.
  Future<void> _upload(
    StoragePath path,
    _Run run, {
    bool created = false,
    VersionToken? expected,
  }) async {
    final read = await local.read(path);
    final remoteVersion = await _writeCreatingFolders(
      remote,
      path,
      read.bytes,
      expected: created ? null : expected,
    );
    run.index[path] = SyncRecord(
      kind: EntryKind.ofFileName(path.name),
      local: read.version,
      remote: remoteVersion,
    );
    run.report.uploaded.add(path);
  }

  /// Copies the server file to the cache. [expected] is the token of the
  /// cache file that is replaced; null if there is none.
  Future<void> _download(
    StoragePath path,
    VersionToken? expected,
    _Run run,
  ) async {
    final read = await remote.read(path);
    final localVersion = await _writeCreatingFolders(
      local,
      path,
      read.bytes,
      expected: expected,
    );
    run.index[path] = SyncRecord(
      kind: EntryKind.ofFileName(path.name),
      local: localVersion,
      remote: read.version,
    );
    run.report.downloaded.add(path);
  }

  Future<void> _bothChanged(
    StoragePath path,
    StorageEntry le,
    StorageEntry re,
    _Run run,
  ) async {
    final lr = await local.read(path);
    final rr = await remote.read(path);
    final kind = EntryKind.ofFileName(path.name);
    if (_sameBytes(lr.bytes, rr.bytes)) {
      run.index[path] = SyncRecord(
        kind: kind,
        local: lr.version,
        remote: rr.version,
      );
      return;
    }

    if (policy == ConflictPolicy.newerWins && le.modified != re.modified) {
      if (le.modified.isAfter(re.modified)) {
        final v = await remote.write(path, lr.bytes, expected: rr.version);
        run.index[path] = SyncRecord(kind: kind, local: lr.version, remote: v);
        run.report.uploaded.add(path);
        run.report.conflicts.add(
          SyncConflictInfo(path, ConflictOutcome.localWon),
        );
      } else {
        final v = await local.write(path, rr.bytes, expected: lr.version);
        run.index[path] = SyncRecord(kind: kind, local: v, remote: rr.version);
        run.report.downloaded.add(path);
        run.report.conflicts.add(
          SyncConflictInfo(path, ConflictOutcome.remoteWon),
        );
      }
      return;
    }

    // Keep both. The local version is saved first, so that no step can lose
    // it; the server version then takes the original name.
    final folder = path.parent!;
    final taken = [
      ...await _children(local, folder).then((m) => m.values),
      ...await _children(remote, folder).then((m) => m.values),
    ];
    final copyName = uniqueName(taken, conflictCopyName(path.name, _clock()));
    final copy = folder.join(copyName);
    await local.write(copy, lr.bytes);
    final v = await local.write(path, rr.bytes, expected: lr.version);
    run.index[path] = SyncRecord(kind: kind, local: v, remote: rr.version);
    run.report.downloaded.add(path);
    run.report.conflicts.add(
      SyncConflictInfo(path, ConflictOutcome.keptBoth, copy: copy),
    );
    // The copy is a new local file. If this upload fails, the next run
    // uploads it.
    try {
      await _upload(copy, run, created: true);
    } on Offline {
      rethrow;
    } on StorageException catch (e) {
      run.report.problems.add(SyncProblem(copy, e));
    }
  }

  // --- helpers ------------------------------------------------------------

  Future<Map<String, StorageEntry>> _children(
    NoteStorage storage,
    StoragePath folder,
  ) async {
    try {
      return {
        for (final e in await storage.list(folder))
          if (include(e)) e.name: e,
      };
    } on NotFound {
      return {};
    }
  }

  Future<void> _ensureFolder(NoteStorage storage, StoragePath folder) async {
    if (folder.isRoot) return;
    final parent = folder.parent!;
    if (await storage.stat(folder) != null) return;
    await _ensureFolder(storage, parent);
    try {
      await storage.createFolder(folder);
    } on AlreadyExists {
      // Created meanwhile.
    }
  }

  Future<VersionToken> _writeCreatingFolders(
    NoteStorage storage,
    StoragePath path,
    Uint8List bytes, {
    VersionToken? expected,
  }) async {
    try {
      return await storage.write(path, bytes, expected: expected);
    } on NotFound {
      if (expected != null) rethrow;
      await _ensureFolder(storage, path.parent!);
      return storage.write(path, bytes);
    }
  }

  static bool _sameBytes(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

class _Run {
  _Run(this.index, this.report, this.recursive);

  final SyncIndex index;
  final SyncReport report;
  final bool recursive;
}
