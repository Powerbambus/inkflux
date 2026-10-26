// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_sync/inkflux_sync.dart';
import 'package:test/test.dart';

StoragePath p(String s) => StoragePath.parse(s);

Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

Future<void> put(NoteStorage s, String path, String text) async {
  var folder = StoragePath.root;
  for (final seg in p(path).parent!.segments) {
    folder = folder.join(seg);
    if (await s.stat(folder) == null) await s.createFolder(folder);
  }
  await s.write(p(path), bytes(text), overwrite: true);
}

Future<String?> text(NoteStorage s, String path) async {
  if (await s.stat(p(path)) == null) return null;
  return utf8.decode((await s.read(p(path))).bytes);
}

const _subtree = StorageCapabilities(
  isRemote: true,
  supportsWatch: false,
  supportsVersionTokens: true,
  supportsServerTrash: false,
  folderTokensCoverSubtree: true,
);

/// Counts the reads that reach the server.
class _ReadCounter extends LimitedStorage {
  _ReadCounter(NoteStorage inner) : super(inner, 100);

  int reads = 0;
  int writes = 0;

  @override
  Future<StorageRead> read(StoragePath path) {
    reads++;
    return super.read(path);
  }

  @override
  Future<VersionToken> write(
    StoragePath path,
    Uint8List bytes, {
    VersionToken? expected,
    bool overwrite = false,
    String? origin,
  }) {
    writes++;
    return super.write(
      path,
      bytes,
      expected: expected,
      overwrite: overwrite,
      origin: origin,
    );
  }
}

/// A view of a storage that the code under test may "close" without ending the
/// storage (the tests go on using it).
class _Shared extends LimitedStorage {
  _Shared(NoteStorage inner) : super(inner, 100);

  @override
  Future<void> close() async {}
}

/// A storage that answers slowly.
class _Slow extends LimitedStorage {
  _Slow(NoteStorage inner, this.delay) : super(inner, 100);

  final Duration delay;

  @override
  Future<StorageEntry?> stat(StoragePath path) async {
    await Future<void>.delayed(delay);
    return super.stat(path);
  }

  @override
  Future<void> close() async {}
}

void main() {
  late MemoryStorage cache;
  late MemoryStorage serverStore;
  late _ReadCounter server;
  late CachedIndexStore store;
  late SyncEngine engine;
  late LazyFiles files;
  late CloudCacheStorage view;

  bool lazyPdf(StorageEntry e) => e.kind == EntryKind.pdf;

  setUp(() async {
    cache = MemoryStorage();
    serverStore = MemoryStorage(capabilities: _subtree);
    server = _ReadCounter(serverStore);
    store = CachedIndexStore(MemorySyncIndexStore());
    engine = SyncEngine(
      local: cache,
      remote: server,
      indexStore: store,
      lazyDownload: lazyPdf,
    );
    files = LazyFiles(
      local: cache,
      openRemote: () async => _Shared(server),
      indexStore: store,
    );
    view = CloudCacheStorage(inner: cache, files: files);
    await put(serverStore, 'Notes/A.onf', 'note a');
    await put(serverStore, 'Docs/Big.pdf', 'pdf bytes');
    await put(serverStore, 'Docs/Other.pdf', 'other bytes');
  });

  Future<Map<String, EntryAvailability>> listing(String folder) async => {
    for (final e in await view.list(p(folder))) e.name: e.availability,
  };

  group('the sync run', () {
    test('notes are downloaded, PDFs only recorded', () async {
      final report = await engine.sync();
      expect(await text(cache, 'Notes/A.onf'), 'note a');
      expect(await cache.stat(p('Docs/Big.pdf')), isNull);
      expect(report.deferred, [p('Docs/Big.pdf'), p('Docs/Other.pdf')]);
      expect(report.isClean, isTrue);
      final record = (await store.load())[p('Docs/Big.pdf')]!;
      expect(record.isPlaceholder, isTrue);
      expect(record.size, 9);
    });

    test('later runs neither download them nor delete them', () async {
      await engine.sync();
      for (final full in [false, true]) {
        final report = await engine.sync(full: full);
        expect(report.changedAnything, isFalse);
        expect(report.isClean, isTrue);
      }
      expect(await text(serverStore, 'Docs/Big.pdf'), 'pdf bytes');
      expect(await cache.stat(p('Docs/Big.pdf')), isNull);
    });

    test('the index survives a restart with the placeholders', () async {
      await engine.sync();
      final fresh = CachedIndexStore(MemorySyncIndexStore());
      // Same JSON, new store.
      final json = (await store.load()).toJson();
      final again = SyncIndex.fromJson(json);
      expect(again[p('Docs/Big.pdf')]!.isPlaceholder, isTrue);
      expect(again[p('Docs/Big.pdf')]!.size, 9);
      expect(fresh.current, isNull);
    });

    test('without the lazy rule everything is downloaded as before', () async {
      engine = SyncEngine(local: cache, remote: server, indexStore: store);
      await engine.sync();
      expect(await text(cache, 'Docs/Big.pdf'), 'pdf bytes');
    });

    test('a changed PDF that is not downloaded stays not downloaded', () async {
      await engine.sync();
      await put(serverStore, 'Docs/Big.pdf', 'newer and longer');
      final report = await engine.sync();
      expect(report.downloaded, isEmpty);
      expect(await cache.stat(p('Docs/Big.pdf')), isNull);
      expect((await store.load())[p('Docs/Big.pdf')]!.size, 16);
      await files.fetch(p('Docs/Big.pdf'));
      expect(await text(cache, 'Docs/Big.pdf'), 'newer and longer');
    });

    test('a PDF that was deleted on the server disappears', () async {
      await engine.sync();
      await serverStore.deleteFile(p('Docs/Other.pdf'));
      await engine.sync();
      expect(await listing('Docs'), {'Big.pdf': EntryAvailability.cloudOnly});
    });

    test('a downloaded PDF is kept up to date', () async {
      await engine.sync();
      await files.fetch(p('Docs/Big.pdf'));
      await put(serverStore, 'Docs/Big.pdf', 'version 2');
      final report = await engine.sync();
      expect(report.downloaded, [p('Docs/Big.pdf')]);
      expect(await text(cache, 'Docs/Big.pdf'), 'version 2');
    });

    test('a path that is being fetched is left alone', () async {
      await engine.sync();
      final index = await store.load();
      index.busy.add(p('Docs/Big.pdf'));
      await cache.createFolder(p('Docs')).catchError((Object _) {});
      final report = await engine.sync();
      expect(report.problems, isEmpty, reason: 'skipped, not an error');
      expect(await text(serverStore, 'Docs/Big.pdf'), 'pdf bytes');
    });

    test(
      'a copy that is here but not recorded is accepted, not uploaded',
      () async {
        await engine.sync();
        // A download that was cut off after the file was written.
        await put(cache, 'Docs/Big.pdf', 'pdf bytes');
        server.writes = 0;
        final report = await engine.sync();
        expect(report.uploaded, isEmpty);
        expect(server.writes, 0);
        expect((await store.load())[p('Docs/Big.pdf')]!.isPlaceholder, isFalse);
      },
    );
  });

  group('the library view', () {
    test('shows cloud-only files with size and time, and the rest', () async {
      await engine.sync();
      final docs = await view.list(p('Docs'));
      final big = docs.firstWhere((e) => e.name == 'Big.pdf');
      expect(big.availability, EntryAvailability.cloudOnly);
      expect(big.kind, EntryKind.pdf);
      expect(big.size, 9);
      expect(big.isFolder, isFalse);
      expect(
        (await view.stat(p('Docs/Big.pdf')))!.availability,
        EntryAvailability.cloudOnly,
      );
      // A note has nothing to show.
      expect((await listing('Notes'))['A.onf'], EntryAvailability.here);
    });

    test('reading downloads the file; then it is a cached copy', () async {
      await engine.sync();
      final read = await view.read(p('Docs/Big.pdf'));
      expect(utf8.decode(read.bytes), 'pdf bytes');
      expect(await text(cache, 'Docs/Big.pdf'), 'pdf bytes');
      expect((await listing('Docs'))['Big.pdf'], EntryAvailability.cachedCopy);
      expect((await listing('Docs'))['Other.pdf'], EntryAvailability.cloudOnly);

      // The next sync sees an ordinary synced file: no upload, no download.
      server.writes = 0;
      final report = await engine.sync();
      expect(report.changedAnything, isFalse);
      expect(server.writes, 0);
    });

    test('two readers share one download', () async {
      await engine.sync();
      server.reads = 0;
      await Future.wait([
        view.read(p('Docs/Big.pdf')),
        view.read(p('Docs/Big.pdf')),
      ]);
      expect(server.reads, 1);
    });

    test('offline: reading fails and changes nothing', () async {
      await engine.sync();
      final offline = MemoryStorage()..simulateOffline();
      files = LazyFiles(
        local: cache,
        openRemote: () async => _Shared(offline),
        indexStore: store,
      );
      view = CloudCacheStorage(inner: cache, files: files);
      await expectLater(view.read(p('Docs/Big.pdf')), throwsA(isA<Offline>()));
      expect(await cache.stat(p('Docs/Big.pdf')), isNull);
      expect((await listing('Docs'))['Big.pdf'], EntryAvailability.cloudOnly);
      expect((await store.load()).busy, isEmpty);
    });

    test(
      'a file that vanished on the server is NotFound and forgotten',
      () async {
        await engine.sync();
        await serverStore.deleteFile(p('Docs/Big.pdf'));
        await expectLater(
          view.read(p('Docs/Big.pdf')),
          throwsA(isA<NotFound>()),
        );
        expect((await listing('Docs')).keys, ['Other.pdf']);
      },
    );

    test('a cloud-only name is taken', () async {
      await engine.sync();
      await expectLater(
        view.write(p('Docs/Big.pdf'), bytes('x')),
        throwsA(isA<AlreadyExists>()),
      );
      await expectLater(
        view.move(p('Notes/A.onf'), p('Docs/Big.pdf')),
        throwsA(isA<AlreadyExists>()),
      );
    });
  });

  group('the user\'s changes are announced', () {
    test('the changed paths are named', () async {
      final seen = <String>[];
      view = CloudCacheStorage(
        inner: cache,
        files: files,
        onChanged: (path) => seen.add(path.value),
      );
      await engine.sync();
      await view.write(p('Notes/B.onf'), bytes('b'));
      await view.move(p('Notes/B.onf'), p('Notes/C.onf'));
      expect(seen, ['Notes/B.onf', 'Notes/B.onf', 'Notes/C.onf']);
    });

    test('writes, folders, moves and deletes call onChanged', () async {
      var n = 0;
      view = CloudCacheStorage(
        inner: cache,
        files: files,
        onChanged: (_) => n++,
      );
      await engine.sync();
      await view.write(p('Notes/B.onf'), bytes('b'));
      await view.createFolder(p('Notes/Sub'));
      await view.move(p('Notes/B.onf'), p('Notes/Sub/B.onf'));
      await view.deleteFile(p('Notes/Sub/B.onf'));
      await view.deleteFolder(p('Notes/Sub'));
      expect(n, 6, reason: 'a move changes two paths');
    });

    test('a download, a read and a removed download do not', () async {
      var n = 0;
      view = CloudCacheStorage(
        inner: cache,
        files: files,
        onChanged: (_) => n++,
      );
      await engine.sync();
      await view.read(p('Docs/Big.pdf'));
      await view.read(p('Notes/A.onf'));
      await files.evict(p('Docs/Big.pdf'));
      expect(n, 0);
    });
  });

  group('refreshing a note before it is opened', () {
    test('a newer server version is downloaded', () async {
      await engine.sync();
      await put(serverStore, 'Notes/A.onf', 'newer');
      expect(await files.refreshIfNewer(p('Notes/A.onf')), isTrue);
      expect(await text(cache, 'Notes/A.onf'), 'newer');
      // The index agrees, so the next sync has nothing to do for it.
      server.writes = 0;
      final report = await engine.sync();
      expect(report.uploaded, isEmpty);
      expect(report.downloaded, isEmpty);
      expect(server.writes, 0);
    });

    test('nothing happens if the server has the same version', () async {
      await engine.sync();
      server.reads = 0;
      expect(await files.refreshIfNewer(p('Notes/A.onf')), isFalse);
      expect(server.reads, 0);
    });

    test('a copy changed here is left alone', () async {
      await engine.sync();
      await cache.write(p('Notes/A.onf'), bytes('mine'), overwrite: true);
      await put(serverStore, 'Notes/A.onf', 'theirs');
      expect(await files.refreshIfNewer(p('Notes/A.onf')), isFalse);
      expect(await text(cache, 'Notes/A.onf'), 'mine');
    });

    test('offline or slow: quietly false', () async {
      await engine.sync();
      final offline = MemoryStorage()..simulateOffline();
      final f = LazyFiles(
        local: cache,
        openRemote: () async => _Shared(offline),
        indexStore: store,
      );
      expect(await f.refreshIfNewer(p('Notes/A.onf')), isFalse);

      final slow = _Slow(serverStore, const Duration(milliseconds: 200));
      final g = LazyFiles(
        local: cache,
        openRemote: () async => slow,
        indexStore: store,
      );
      await put(serverStore, 'Notes/A.onf', 'changed');
      expect(
        await g.refreshIfNewer(
          p('Notes/A.onf'),
          timeout: const Duration(milliseconds: 20),
        ),
        isFalse,
      );
      expect(await text(cache, 'Notes/A.onf'), 'note a');
    });

    test(
      'files that are not downloaded, unknown or busy are skipped',
      () async {
        await engine.sync();
        expect(await files.refreshIfNewer(p('Docs/Big.pdf')), isFalse);
        expect(await files.refreshIfNewer(p('Nope.onf')), isFalse);
        (await store.load()).busy.add(p('Notes/A.onf'));
        await put(serverStore, 'Notes/A.onf', 'newer');
        expect(await files.refreshIfNewer(p('Notes/A.onf')), isFalse);
      },
    );

    test('a file deleted on the server is left to the sync', () async {
      await engine.sync();
      await serverStore.deleteFile(p('Notes/A.onf'));
      expect(await files.refreshIfNewer(p('Notes/A.onf')), isFalse);
      expect(await text(cache, 'Notes/A.onf'), 'note a');
    });
  });

  group('removing and deleting', () {
    test('removing the download keeps the file on the server', () async {
      await engine.sync();
      await view.read(p('Docs/Big.pdf'));
      await files.evict(p('Docs/Big.pdf'));

      expect(await cache.stat(p('Docs/Big.pdf')), isNull);
      expect((await listing('Docs'))['Big.pdf'], EntryAvailability.cloudOnly);
      // The sync must not take the missing local file for a deletion.
      final report = await engine.sync();
      expect(report.deletedRemotely, isEmpty);
      expect(await text(serverStore, 'Docs/Big.pdf'), 'pdf bytes');
      // And it can be fetched again.
      expect(
        utf8.decode((await view.read(p('Docs/Big.pdf'))).bytes),
        'pdf bytes',
      );
    });

    test('a copy that was changed here is not removed', () async {
      await engine.sync();
      await view.read(p('Docs/Big.pdf'));
      await cache.write(p('Docs/Big.pdf'), bytes('edited'), overwrite: true);
      await expectLater(
        files.evict(p('Docs/Big.pdf')),
        throwsA(isA<StorageConflict>()),
      );
      expect(await text(cache, 'Docs/Big.pdf'), 'edited');
    });

    test('deleting a downloaded file deletes it on the server too', () async {
      await engine.sync();
      await view.read(p('Docs/Big.pdf'));
      await view.deleteFile(p('Docs/Big.pdf'));
      await engine.sync();
      expect(await serverStore.stat(p('Docs/Big.pdf')), isNull);
    });

    test('deleting a cloud-only file deletes it on the server', () async {
      await engine.sync();
      final events = <StorageChange>[];
      final sub = view.watch(StoragePath.root).listen(events.add);
      await Future<void>.delayed(Duration.zero);

      await view.deleteFile(p('Docs/Big.pdf'));
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();

      expect(await serverStore.stat(p('Docs/Big.pdf')), isNull);
      expect((await listing('Docs')).keys, ['Other.pdf']);
      expect(events.single.kind, ChangeKind.removed);
      expect(events.single.path, p('Docs/Big.pdf'));
      expect((await engine.sync()).isClean, isTrue);
    });

    test(
      'deleting a folder with cloud-only files asks for recursive',
      () async {
        await engine.sync();
        await expectLater(
          view.deleteFolder(p('Docs')),
          throwsA(isA<FolderNotEmpty>()),
        );
        await view.deleteFolder(p('Docs'), recursive: true);
        await engine.sync();
        expect(await serverStore.stat(p('Docs')), isNull);
        expect(await serverStore.stat(p('Notes/A.onf')), isNotNull);
      },
    );

    test('moving a folder fetches the cloud-only files in it first', () async {
      await engine.sync();
      await view.move(p('Docs'), p('Papers'));
      expect(await text(cache, 'Papers/Big.pdf'), 'pdf bytes');
      expect(await text(cache, 'Papers/Other.pdf'), 'other bytes');
      await engine.sync();
      expect(await text(serverStore, 'Papers/Big.pdf'), 'pdf bytes');
      expect(await serverStore.stat(p('Docs')), isNull);
    });
  });
}
