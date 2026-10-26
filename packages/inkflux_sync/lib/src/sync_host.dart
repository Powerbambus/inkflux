// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Everything the sync does, in one object that can live in any isolate.
library;

import 'dart:async';

import 'package:inkflux_storage/inkflux_storage.dart';

import 'lazy_files.dart';
import 'sync_engine.dart';
import 'sync_index.dart';
import 'sync_report.dart';

/// The thing that runs the sync: the engine, the index, and the on-demand
/// download of files. It is driven by commands (`handle`) that are plain data,
/// and it reports by events (`emit`) that are plain data, so that it can sit
/// behind a port to another isolate. The app runs it in a background isolate,
/// because a big sync keeps the thread it runs in busy for a long time.
///
/// Commands (the arguments are in the second map):
///
/// | command | arguments | answer |
/// |---|---|---|
/// | `sync` | `full`, `changes` (list or null), `policy` | `report` |
/// | `tokens` | | `tokens` (folder to token) |
/// | `snapshot` | | nothing; the mirror is sent first |
/// | `fetch`, `evict`, `deleteCloud` | `path` | |
/// | `refresh` | `path` | `value` (bool) |
///
/// Events: `progress` (`visited`, `changes`), `mirror` (`upserts`, `removals`:
/// what the library needs to know about PDF files), `removed` (`path`: a
/// cloud-only file was deleted).
class SyncHost {
  SyncHost({
    required this.local,
    required this.openRemote,
    required SyncIndexStore indexStore,
    required this.folders,
    required this.emit,
    this.lazyPdfs = true,
    this.mirrorDelay = const Duration(milliseconds: 120),
  }) : index = CachedIndexStore(indexStore) {
    files = LazyFiles(local: local, openRemote: openRemote, indexStore: index);
    _removedSub = files.changes.listen(
      (c) => emit({'event': 'removed', 'path': c.path.value}),
    );
  }

  /// The cache folder.
  final NoteStorage local;
  final RemoteOpener openRemote;
  final CachedIndexStore index;

  /// The folders (below the root of the remote storage) that a run covers.
  final List<StoragePath> folders;
  final void Function(Map<String, Object?> event) emit;

  /// PDF files are not downloaded by a run.
  final bool lazyPdfs;
  final Duration mirrorDelay;

  late final LazyFiles files;
  late final StreamSubscription<StorageChange> _removedSub;

  bool _hooked = false;
  Timer? _mirrorTimer;
  final _upserts = <StoragePath, SyncRecord>{};
  final _removals = <StoragePath>{};

  bool _lazy(StorageEntry e) => lazyPdfs && e.kind == EntryKind.pdf;

  // --- running a command ----------------------------------------------------

  /// Runs [command]. Throws a [StorageException] for a failure of the storage;
  /// anything else is a bug.
  Future<Map<String, Object?>> handle(
    String command,
    Map<String, Object?> args,
  ) async {
    await _hookIndex();
    switch (command) {
      case 'sync':
        final report = await runSync(
          full: args['full'] == true,
          localChanges: _paths(args['changes']),
          policy: ConflictPolicy.values.byName(
            args['policy'] as String? ?? ConflictPolicy.keepBoth.name,
          ),
        );
        await _flushMirror();
        return {'report': report.toWire()};
      case 'tokens':
        return {'tokens': await currentTokens()};
      case 'snapshot':
        _sendSnapshot();
        await _flushMirror();
        return const {};
      case 'fetch':
        await files.fetch(_path(args));
        await _flushMirror();
        return const {};
      case 'evict':
        await files.evict(_path(args));
        await _flushMirror();
        return const {};
      case 'deleteCloud':
        await files.deleteCloudOnly(_path(args));
        await _flushMirror();
        return const {};
      case 'refresh':
        final refreshed = await files.refreshIfNewer(_path(args));
        await _flushMirror();
        return {'value': refreshed};
    }
    throw ArgumentError('unknown command $command');
  }

  static StoragePath _path(Map<String, Object?> args) =>
      StoragePath.parse(args['path']! as String);

  static Set<StoragePath>? _paths(Object? raw) => raw == null
      ? null
      : {for (final p in raw as List<Object?>) StoragePath.parse(p! as String)};

  // --- the sync ---------------------------------------------------------------

  /// One run over [folders]. Throws `Offline` and the like.
  Future<SyncReport> runSync({
    bool full = false,
    Set<StoragePath>? localChanges,
    ConflictPolicy policy = ConflictPolicy.keepBoth,
  }) async {
    await _hookIndex();
    final remote = await openRemote();
    try {
      final engine = SyncEngine(
        local: local,
        remote: remote,
        indexStore: index,
        policy: policy,
        lazyDownload: lazyPdfs ? _lazy : null,
        onProgress: (report, visited) => emit({
          'event': 'progress',
          'visited': visited,
          'changes':
              report.uploaded.length +
              report.downloaded.length +
              report.deletedLocally.length +
              report.deletedRemotely.length,
        }),
      );
      final total = SyncReport();
      for (final folder in folders) {
        total.addAll(
          await engine.sync(
            folder: folder,
            full: full,
            localChanges: localChanges,
          ),
        );
      }
      return total;
    } finally {
      await remote.close();
    }
  }

  /// The tokens of the synced folders on the server right now.
  Future<Map<String, Object?>> currentTokens() async {
    final remote = await openRemote();
    try {
      return {
        for (final folder in folders)
          folder.value: (await remote.stat(folder))?.version.value,
      };
    } finally {
      await remote.close();
    }
  }

  // --- what the library may know -------------------------------------------------

  /// PDF files are what the library shows availability for.
  static bool _mirrored(SyncRecord r) => r.kind == EntryKind.pdf;

  Future<void> _hookIndex() async {
    if (_hooked) return;
    _hooked = true;
    final idx = await index.load();
    idx.onChange = (path, record) {
      if (record == null) {
        _upserts.remove(path);
        _removals.add(path);
      } else if (_mirrored(record)) {
        _removals.remove(path);
        _upserts[path] = record;
      } else {
        return;
      }
      _mirrorTimer ??= Timer(mirrorDelay, _flushMirror);
    };
  }

  void _sendSnapshot() {
    final idx = index.current;
    if (idx == null) return;
    for (final p in idx.paths) {
      final r = idx[p]!;
      if (_mirrored(r)) _upserts[p] = r;
    }
  }

  Future<void> _flushMirror() async {
    _mirrorTimer?.cancel();
    _mirrorTimer = null;
    if (_upserts.isEmpty && _removals.isEmpty) return;
    final upserts = [
      for (final e in _upserts.entries)
        {
          'path': e.key.value,
          'placeholder': e.value.isPlaceholder,
          'size': e.value.size ?? 0,
          'modified': e.value.modified?.millisecondsSinceEpoch,
          'remote': e.value.remote?.value,
        },
    ];
    final removals = [for (final p in _removals) p.value];
    _upserts.clear();
    _removals.clear();
    emit({'event': 'mirror', 'upserts': upserts, 'removals': removals});
  }

  /// Stops the timers and the watching. The storages belong to the caller.
  Future<void> dispose() async {
    _mirrorTimer?.cancel();
    await _removedSub.cancel();
    files.dispose();
  }
}
