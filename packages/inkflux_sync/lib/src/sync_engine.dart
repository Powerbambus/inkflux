// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The two-way sync between a cache and a remote storage.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';

import 'limited_storage.dart';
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
///
/// **Speed.** Looking at a big server is what takes time, so the engine avoids
/// it:
///
/// - *Unchanged subtrees are skipped.* If the remote storage says that a folder
///   token covers the whole subtree (`folderTokensCoverSubtree`, as Nextcloud
///   does), a folder whose token equals the one recorded after its last
///   complete sync is not listed on the server at all; only the local side is
///   looked at, which is cheap. The token is recorded only after a subtree was
///   synced *without any problem and without any change on the server*, and
///   only the token seen *before* the listing, so a change that happens
///   meanwhile is found by the next run. A subtree that this run changed on the
///   server is checked once more at the next run. [sync] with `full: true`
///   ignores the tokens and looks at everything.
/// - *Many files at once.* Up to [remoteConcurrency] calls to the server and
///   [localConcurrency] local calls run together.
/// - *Progress survives a kill.* The index is saved while the run goes on, not
///   only at its end, so an app that is stopped in the background continues
///   where it was.
class SyncEngine {
  SyncEngine({
    required this.local,
    required this.remote,
    required this.indexStore,
    this.policy = ConflictPolicy.keepBoth,
    DateTime Function()? clock,
    bool Function(StorageEntry entry)? include,
    this.lazyDownload,
    this.onProgress,
    int remoteConcurrency = 4,
    int localConcurrency = 8,
    this.saveInterval = const Duration(seconds: 10),
  }) : _clock = clock ?? DateTime.now,
       include = include ?? _defaultInclude,
       _l = LimitedStorage(local, localConcurrency),
       _r = LimitedStorage(remote, remoteConcurrency);

  final NoteStorage local;
  final NoteStorage remote;
  final SyncIndexStore indexStore;
  final ConflictPolicy policy;

  /// Which entries take part. By default folders, notes and PDF files.
  final bool Function(StorageEntry entry) include;

  /// Files for which this says yes are not downloaded: the run only records
  /// that they exist on the server (a "placeholder"), and they are fetched
  /// when somebody asks (see `LazyFiles`). A file that is already downloaded
  /// stays downloaded and is kept up to date. Null: everything is downloaded.
  final bool Function(StorageEntry remoteEntry)? lazyDownload;

  /// Called now and then during a run with what has been done so far and how
  /// many paths were looked at. The report is the live one of the run.
  final void Function(SyncReport report, int visited)? onProgress;

  /// How often the index is saved during a run, at most.
  final Duration saveInterval;

  final DateTime Function() _clock;
  final LimitedStorage _l;
  final LimitedStorage _r;

  static bool _defaultInclude(StorageEntry e) => e.kind != EntryKind.other;

  Future<void> _tail = Future.value();

  /// Syncs [folder] and, with [recursive], everything below it.
  ///
  /// With [full] no folder is skipped because of its token: everything is
  /// looked at. Use it now and then as a safety net, for servers whose folder
  /// tokens do not always follow their content (some external storages).
  ///
  /// With [localChanges] (the paths the user has changed since the last
  /// complete run) a folder that is unchanged on the server is looked at only
  /// if one of these paths is in it or above it; the rest of the local cache is
  /// not even listed. Null means "unknown": everything is looked at. With
  /// [full] the list is ignored.
  ///
  /// Throws `Offline` (or `Unavailable`) if the server cannot be reached; the
  /// index is saved with what was done until then. Other failures are
  /// collected per path in [SyncReport.problems].
  Future<SyncReport> sync({
    StoragePath folder = StoragePath.root,
    bool recursive = true,
    bool full = false,
    Set<StoragePath>? localChanges,
  }) {
    final run = _tail.then((_) => _run(folder, recursive, full, localChanges));
    _tail = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<SyncReport> _run(
    StoragePath folder,
    bool recursive,
    bool full,
    Set<StoragePath>? localChanges,
  ) async {
    final watch = Stopwatch()..start();
    final remoteBefore = _r.stats.copy();
    final localBefore = _l.stats.copy();
    final index = await indexStore.load();
    final run = _Run(
      index,
      SyncReport(),
      recursive,
      prune: !full && remote.capabilities.folderTokensCoverSubtree,
      localChanges: full ? null : localChanges,
    );
    try {
      final remoteTop = await _r.stat(folder);
      run.report.topTokens[folder] = remoteTop?.version;
      final localTop = await _l.stat(folder);
      // A root that is gone (an unmounted folder, a renamed server folder)
      // must not look like "everything was deleted". The same holds for a
      // folder that was synced before and is asked for by name.
      if ((folder.isRoot || index[folder] != null) &&
          (remoteTop == null || localTop == null)) {
        throw NotFound(folder.value, 'the synced folder is missing');
      }
      await _ensureFolder(_l, folder, null);
      await _ensureFolder(_r, folder, run.scope);

      final base = index[folder];
      final unchanged =
          run.prune &&
          remoteTop != null &&
          base != null &&
          base.remote != null &&
          base.remote == remoteTop.version;
      // Remember the folder itself, so that a later run notices when it has
      // vanished on one side (see above).
      if (!folder.isRoot) {
        index[folder] ??= const SyncRecord(kind: EntryKind.folder);
      }
      if (!unchanged || run.needsVisit(folder)) {
        await _syncFolder(folder, run, run.scope, remoteUnchanged: unchanged);
        _recordFolder(folder, run, run.scope, remoteTop?.version);
      }
      // Else: unchanged on the server, and the user changed nothing in it.
    } finally {
      await run.saveNow(indexStore);
    }
    final remoteUsed = _r.stats.since(remoteBefore);
    run.report.stats = SyncStats(
      duration: watch.elapsed,
      remoteCalls: remoteUsed.calls,
      localCalls: _l.stats.since(localBefore).total,
      bytesDownloaded: remoteUsed.bytesRead,
      bytesUploaded: remoteUsed.bytesWritten,
    );
    return run.report;
  }

  /// Remembers the token of a folder if everything below it is settled.
  void _recordFolder(
    StoragePath path,
    _Run run,
    _Scope scope,
    VersionToken? token,
  ) {
    final settled = run.recursive && scope.clean && token != null;
    run.index[path] = SyncRecord(
      kind: EntryKind.folder,
      remote: settled ? token : null,
    );
  }

  // --- folders ------------------------------------------------------------

  Future<void> _syncFolder(
    StoragePath folder,
    _Run run,
    _Scope scope, {
    required bool remoteUnchanged,
  }) async {
    final l = await _children(_l, folder);
    final r = remoteUnchanged
        ? run.fromIndex(folder)
        : await _children(_r, folder);
    final names = {...l.keys, ...r.keys}.toList()..sort();
    await Future.wait([
      for (final name in names)
        _handle(folder, name, l[name], r[name], run, scope),
    ]);
    // Records whose entries are gone from both sides.
    for (final path in run.index.paths.toList()) {
      if (path.parent == folder && !names.contains(path.name)) {
        run.index.remove(path);
      }
    }
  }

  Future<void> _handle(
    StoragePath folder,
    String name,
    StorageEntry? le,
    StorageEntry? re,
    _Run run,
    _Scope scope,
  ) async {
    final abort = run.abort;
    if (abort != null) throw abort;
    final path = folder.join(name);
    if (run.index.busy.contains(path)) {
      // Being fetched or evicted right now; look at it again next time.
      scope.problem();
      return;
    }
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
        await _syncFolderEntry(path, le, re, base, run, scope);
      } else {
        await _syncFile(path, le, re, base, run, scope);
      }
    } on _Skip {
      scope.problem();
    } on Offline catch (e) {
      run.abort ??= e;
      rethrow;
    } on Unavailable catch (e) {
      run.abort ??= e;
      rethrow;
    } on StorageException catch (e) {
      scope.problem();
      run.report.problems.add(SyncProblem(path, e));
    } finally {
      run.visited++;
      run.progress(this);
    }
  }

  Future<void> _syncFolderEntry(
    StoragePath path,
    StorageEntry? le,
    StorageEntry? re,
    SyncRecord? base,
    _Run run,
    _Scope parent,
  ) async {
    final scope = _Scope(parent);
    // The record exists while the folder is being synced; the token is added
    // at the end, if everything below is settled.
    final before = base ?? const SyncRecord(kind: EntryKind.folder);

    if (le != null && re != null) {
      final unchanged =
          run.prune &&
          base != null &&
          base.remote != null &&
          base.remote == re.version;
      if (unchanged && !run.needsVisit(path)) return; // nothing to do in it
      run.index[path] = SyncRecord(
        kind: EntryKind.folder,
        remote: before.remote,
      );
      if (run.recursive) {
        await _syncFolder(path, run, scope, remoteUnchanged: unchanged);
      }
      _recordFolder(path, run, scope, re.version);
      return;
    }
    if (base == null) {
      // New on one side: create it on the other.
      await _ensureFolder(
        le == null ? _l : _r,
        path,
        le == null ? null : scope,
      );
      run.index[path] = const SyncRecord(kind: EntryKind.folder);
      if (run.recursive) {
        await _syncFolder(path, run, scope, remoteUnchanged: false);
      }
      // A folder that exists on the server was listed after its token was
      // read, so the token is as good as for any other folder.
      _recordFolder(path, run, scope, re?.version);
      return;
    }
    // Deleted on one side. Sync the content first: unchanged files are
    // deleted, changed ones are copied back (which recreates the folder).
    if (run.recursive) {
      await _syncFolder(path, run, scope, remoteUnchanged: false);
    }
    final existing = le == null ? _r : _l;
    final missing = le == null ? _l : _r;
    try {
      if (le == null) scope.write();
      await existing.deleteFolder(path);
      (le == null ? run.report.deletedRemotely : run.report.deletedLocally).add(
        path,
      );
      run.index.remove(path);
    } on FolderNotEmpty {
      // Something is left (a changed file, an ignored file): restore.
      await _ensureFolder(missing, path, missing == _r ? scope : null);
      run.index[path] = const SyncRecord(kind: EntryKind.folder);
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
    _Scope scope,
  ) async {
    final localChanged =
        le != null && (base == null || base.local != le.version);
    final remoteChanged =
        re != null && (base == null || base.remote != re.version);

    if (base != null && base.isPlaceholder && le == null) {
      // On the server only, and not downloaded: nothing to do locally. (The
      // check comes first: "no local file" is not a local deletion here.)
      if (re == null) {
        run.index.remove(path); // gone from the server
      } else if (remoteChanged && identical(run.index[path], base)) {
        run.index[path] = _placeholder(re);
      }
    } else if (base != null &&
        base.isPlaceholder &&
        le != null &&
        !remoteChanged &&
        base.size != null &&
        le.size == base.size) {
      // A copy of the file is here although the index does not know it (a
      // download that was interrupted before it was recorded): accept it.
      run.index[path] = SyncRecord(
        kind: EntryKind.ofFileName(path.name),
        local: le.version,
        remote: base.remote,
        size: base.size,
        modified: base.modified,
      );
    } else if (le == null && re == null) {
      run.index.remove(path);
    } else if (base == null) {
      if (re == null) {
        await _upload(path, run, scope, created: true);
      } else if (le == null) {
        if (lazyDownload?.call(re) ?? false) {
          run.index[path] = _placeholder(re);
          run.report.deferred.add(path);
        } else {
          await _download(path, null, run);
        }
      } else {
        await _bothChanged(path, le, re, run, scope);
      }
    } else if (le == null) {
      // Deleted locally.
      if (remoteChanged) {
        await _download(path, null, run);
      } else {
        if (run.index.busy.contains(path)) throw const _Skip();
        scope.write();
        await _r.deleteFile(path);
        run.report.deletedRemotely.add(path);
        run.index.remove(path);
      }
    } else if (re == null) {
      // Deleted on the server.
      if (localChanged) {
        await _upload(path, run, scope, created: true);
      } else {
        if (run.index.busy.contains(path)) throw const _Skip();
        await _l.deleteFile(path);
        run.report.deletedLocally.add(path);
        run.index.remove(path);
      }
    } else if (localChanged && remoteChanged) {
      await _bothChanged(path, le, re, run, scope);
    } else if (localChanged) {
      await _upload(path, run, scope, expected: base.remote);
    } else if (remoteChanged) {
      await _download(path, le.version, run);
    }
  }

  static SyncRecord _placeholder(StorageEntry remote) => SyncRecord(
    kind: remote.kind,
    remote: remote.version,
    size: remote.size,
    modified: remote.modified,
  );

  /// Copies the cache file to the server. With [created] the file must not
  /// exist there, otherwise [expected] is its current token.
  Future<void> _upload(
    StoragePath path,
    _Run run,
    _Scope scope, {
    bool created = false,
    VersionToken? expected,
  }) async {
    final read = await _l.read(path);
    scope.write();
    final remoteVersion = await _writeCreatingFolders(
      _r,
      path,
      read.bytes,
      expected: created ? null : expected,
      scope: scope,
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
    final read = await _r.read(path);
    final localVersion = await _writeCreatingFolders(
      _l,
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
    _Scope scope,
  ) => _exclusive(() async {
    final lr = await _l.read(path);
    final rr = await _r.read(path);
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
        scope.write();
        final v = await _r.write(path, lr.bytes, expected: rr.version);
        run.index[path] = SyncRecord(kind: kind, local: lr.version, remote: v);
        run.report.uploaded.add(path);
        run.report.conflicts.add(
          SyncConflictInfo(path, ConflictOutcome.localWon),
        );
      } else {
        final v = await _l.write(path, rr.bytes, expected: lr.version);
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
      ...await _children(_l, folder).then((m) => m.values),
      ...await _children(_r, folder).then((m) => m.values),
    ];
    final copyName = uniqueName(taken, conflictCopyName(path.name, _clock()));
    final copy = folder.join(copyName);
    await _l.write(copy, lr.bytes);
    final v = await _l.write(path, rr.bytes, expected: lr.version);
    run.index[path] = SyncRecord(kind: kind, local: v, remote: rr.version);
    run.report.downloaded.add(path);
    run.report.conflicts.add(
      SyncConflictInfo(path, ConflictOutcome.keptBoth, copy: copy),
    );
    // The copy is a new local file. If this upload fails, the next run
    // uploads it.
    try {
      await _upload(copy, run, scope, created: true);
    } on Offline {
      rethrow;
    } on StorageException catch (e) {
      scope.problem();
      run.report.problems.add(SyncProblem(copy, e));
    }
  });

  // --- helpers ------------------------------------------------------------

  Future<void> _lock = Future.value();

  /// Runs [action] after the earlier exclusive actions. Conflicts choose names
  /// for their copies from a listing, so two of them must not run together.
  Future<T> _exclusive<T>(Future<T> Function() action) {
    final result = _lock.then((_) => action());
    _lock = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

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

  /// Creates [folder] and the folders above it. [scope] is told when this
  /// changes the server.
  Future<void> _ensureFolder(
    NoteStorage storage,
    StoragePath folder,
    _Scope? scope,
  ) async {
    if (folder.isRoot) return;
    if (await storage.stat(folder) != null) return;
    await _ensureFolder(storage, folder.parent!, scope);
    scope?.write();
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
    _Scope? scope,
  }) async {
    try {
      return await storage.write(path, bytes, expected: expected);
    } on NotFound {
      if (expected != null) rethrow;
      await _ensureFolder(storage, path.parent!, scope);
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

/// Thrown to leave a path alone for now (it is being worked on elsewhere).
class _Skip implements Exception {
  const _Skip();
}

/// Counts what a subtree needed from the server and what went wrong in it. A
/// subtree is "settled" only if both are zero; counts also reach the parents.
class _Scope {
  _Scope([this.parent]);

  final _Scope? parent;
  int serverChanges = 0;
  int problems = 0;

  void write() {
    for (_Scope? s = this; s != null; s = s.parent) {
      s.serverChanges++;
    }
  }

  void problem() {
    for (_Scope? s = this; s != null; s = s.parent) {
      s.problems++;
    }
  }

  bool get clean => serverChanges == 0 && problems == 0;
}

class _Run {
  _Run(
    this.index,
    this.report,
    this.recursive, {
    required this.prune,
    this.localChanges,
  });

  final SyncIndex index;
  final SyncReport report;
  final bool recursive;

  /// Folders with an unchanged token are skipped.
  final bool prune;

  /// The paths the user changed since the last complete run; null if unknown.
  final Set<StoragePath>? localChanges;

  /// Whether [folder] has to be looked at although it is unchanged on the
  /// server: the user changed something in it or above it.
  bool needsVisit(StoragePath folder) {
    final changes = localChanges;
    if (changes == null) return true;
    for (final c in changes) {
      if (c.isWithin(folder) || folder.isWithin(c)) return true;
    }
    return false;
  }

  final scope = _Scope();
  int visited = 0;

  /// Set when the server cannot be reached; the other tasks stop at once.
  Object? abort;

  DateTime _lastSave = DateTime.now();
  Future<void> _saving = Future.value();
  DateTime _lastProgress = DateTime.fromMillisecondsSinceEpoch(0);

  /// The server side of a folder as the last complete sync left it. Used for
  /// a folder that is known to be unchanged on the server.
  Map<String, StorageEntry> fromIndex(StoragePath folder) {
    return {
      for (final p in index.childrenOf(folder))
        p.name: StorageEntry(
          path: p,
          kind: index[p]!.kind,
          size: index[p]!.size ?? 0,
          modified:
              index[p]!.modified ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          // A folder without a settled token never equals the real one.
          version: index[p]!.remote ?? const VersionToken(''),
        ),
    };
  }

  /// Saves the index and reports progress, but not more often than needed.
  void progress(SyncEngine engine) {
    final now = DateTime.now();
    if (now.difference(_lastSave) >= engine.saveInterval) {
      _lastSave = now;
      _saving = _saving
          .then((_) => engine.indexStore.save(index))
          .catchError(
            (Object _) {}, // the final save reports a real problem
          );
    }
    final callback = engine.onProgress;
    if (callback != null &&
        now.difference(_lastProgress) >= const Duration(milliseconds: 200)) {
      _lastProgress = now;
      callback(report, visited);
    }
  }

  Future<void> saveNow(SyncIndexStore store) async {
    await _saving;
    await store.save(index);
  }
}
