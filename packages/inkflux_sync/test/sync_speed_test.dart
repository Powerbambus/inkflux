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

/// Writes a file and the folders above it.
Future<void> put(NoteStorage s, String path, String text) async {
  final parent = p(path).parent!;
  var folder = StoragePath.root;
  for (final seg in parent.segments) {
    folder = folder.join(seg);
    if (await s.stat(folder) == null) await s.createFolder(folder);
  }
  await s.write(p(path), bytes(text), overwrite: true);
}

Future<String?> text(NoteStorage s, String path) async {
  if (await s.stat(p(path)) == null) return null;
  return utf8.decode((await s.read(p(path))).bytes);
}

/// Counts the calls that reach a storage and can hold them back.
class Spy extends LimitedStorage {
  Spy(NoteStorage inner) : super(inner, 1 << 20);

  final lists = <String>[];
  final reads = <String>[];
  int running = 0;
  int mostRunning = 0;
  Duration delay = Duration.zero;

  Future<T> _watch<T>(Future<T> Function() call) async {
    running++;
    if (running > mostRunning) mostRunning = running;
    try {
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      return await call();
    } finally {
      running--;
    }
  }

  @override
  Future<List<StorageEntry>> list(StoragePath folder) {
    lists.add(folder.value);
    return _watch(() => super.list(folder));
  }

  @override
  Future<StorageRead> read(StoragePath path) {
    reads.add(path.value);
    return _watch(() => super.read(path));
  }

  @override
  Future<VersionToken> write(
    StoragePath path,
    Uint8List bytes, {
    VersionToken? expected,
    bool overwrite = false,
    String? origin,
  }) => _watch(
    () => super.write(
      path,
      bytes,
      expected: expected,
      overwrite: overwrite,
      origin: origin,
    ),
  );
}

const _subtreeTokens = StorageCapabilities(
  isRemote: true,
  supportsWatch: false,
  supportsVersionTokens: true,
  supportsServerTrash: false,
  folderTokensCoverSubtree: true,
);

void main() {
  late MemoryStorage local;
  late MemoryStorage serverStore;
  late Spy server;
  late MemorySyncIndexStore store;
  late SyncEngine engine;

  SyncEngine make({int remoteConcurrency = 4, Duration? saveInterval}) =>
      SyncEngine(
        local: local,
        remote: server,
        indexStore: store,
        remoteConcurrency: remoteConcurrency,
        saveInterval: saveInterval ?? const Duration(seconds: 3),
        clock: () => DateTime.utc(2026, 10, 26, 12, 30),
      );

  setUp(() async {
    local = MemoryStorage();
    serverStore = MemoryStorage(capabilities: _subtreeTokens);
    server = Spy(serverStore);
    store = MemorySyncIndexStore();
    engine = make();
    for (final f in ['A/one.onf', 'A/deep/two.onf', 'B/three.onf', 'top.onf']) {
      await put(serverStore, f, f);
    }
    await engine.sync(); // everything is downloaded
    server.lists.clear();
    server.reads.clear();
  });

  group('unchanged subtrees are skipped', () {
    test('a run with no change asks the server almost nothing', () async {
      final report = await engine.sync();
      expect(report.changedAnything, isFalse);
      expect(server.lists, isEmpty);
      expect(server.reads, isEmpty);
    });

    test('a server change is found by looking down to it only', () async {
      await put(serverStore, 'A/deep/two.onf', 'changed');
      final report = await engine.sync();
      expect(report.downloaded, [p('A/deep/two.onf')]);
      expect(await text(local, 'A/deep/two.onf'), 'changed');
      // Root, A and A/deep changed their tokens; B did not.
      expect(server.lists.toSet(), {'', 'A', 'A/deep'});
      expect(server.lists, isNot(contains('B')));
    });

    test('a new server file in a folder is found', () async {
      await put(serverStore, 'B/new.onf', 'n');
      await engine.sync();
      expect(await text(local, 'B/new.onf'), 'n');
    });

    test('a server deletion is found', () async {
      await serverStore.deleteFile(p('B/three.onf'));
      final report = await engine.sync();
      expect(report.deletedLocally, [p('B/three.onf')]);
      expect(await text(local, 'B/three.onf'), isNull);
    });

    test('local changes are found without asking the server', () async {
      await put(local, 'A/deep/local.onf', 'l');
      await local.write(p('B/three.onf'), bytes('edited'), overwrite: true);
      await local.deleteFile(p('top.onf'));
      final report = await engine.sync();
      expect(report.uploaded, hasLength(2));
      expect(report.deletedRemotely, [p('top.onf')]);
      expect(await text(serverStore, 'A/deep/local.onf'), 'l');
      expect(await text(serverStore, 'B/three.onf'), 'edited');
      expect(await text(serverStore, 'top.onf'), isNull);
      // Nothing was listed in the folders that only the app changed.
      expect(server.lists, isNot(contains('A/deep')));
    });

    test(
      'a folder this run changed is checked once more, then settles',
      () async {
        await put(local, 'B/up.onf', 'u');
        await engine.sync();
        server.lists.clear();
        await engine.sync(); // the token of B changed through our own upload
        expect(server.lists.toSet(), {'', 'B'});
        server.lists.clear();
        await engine.sync();
        expect(server.lists, isEmpty);
      },
    );

    test('a problem keeps the folder on the list', () async {
      await put(serverStore, 'B/fails.onf', 'f');
      // The download of this file fails once.
      var failed = false;
      final flaky = _FailingRead(serverStore, 'B/fails.onf', () {
        if (failed) return false;
        return failed = true;
      });
      server = Spy(flaky);
      engine = make();
      final first = await engine.sync();
      expect(first.problems, hasLength(1));
      expect(await text(local, 'B/fails.onf'), isNull);

      // The server did not change since; the file must still come.
      server.lists.clear();
      final second = await engine.sync();
      expect(second.isClean, isTrue);
      expect(await text(local, 'B/fails.onf'), 'f');
    });

    test('full looks at everything', () async {
      await engine.sync(full: true);
      expect(server.lists.toSet(), {'', 'A', 'A/deep', 'B'});
    });

    test('a server without subtree tokens is always looked at', () async {
      final plain = Spy(MemoryStorage());
      await put(plain.inner, 'A/x.onf', 'x');
      engine = SyncEngine(
        local: MemoryStorage(),
        remote: plain,
        indexStore: MemorySyncIndexStore(),
      );
      await engine.sync();
      plain.lists.clear();
      await engine.sync();
      expect(plain.lists.toSet(), {'', 'A'});
    });

    test('a lost index just means a full look, nothing is lost', () async {
      await put(local, 'A/one.onf', 'mine');
      store = MemorySyncIndexStore();
      engine = make();
      final report = await engine.sync();
      expect(report.conflicts, hasLength(1));
      expect(server.lists, isNotEmpty);
    });
  });

  group('only the changed part of the cache is looked at', () {
    late Spy cache;

    setUp(() {
      cache = Spy(local);
      engine = SyncEngine(
        local: cache,
        remote: server,
        indexStore: store,
        clock: () => DateTime.utc(2026, 10, 26, 12, 30),
      );
      cache.lists.clear();
    });

    test(
      'nothing changed anywhere: no local listing, one server call',
      () async {
        final report = await engine.sync(localChanges: {});
        expect(cache.lists, isEmpty);
        expect(report.stats.remoteTotal, 1);
        expect(report.stats.localCalls, lessThanOrEqualTo(1));
        expect(report.changedAnything, isFalse);
      },
    );

    test('unknown changes mean everything is looked at', () async {
      await engine.sync();
      expect(cache.lists.toSet(), {'', 'A', 'A/deep', 'B'});
    });

    test('one changed note: only the folders on its way are listed', () async {
      await local.write(p('A/deep/two.onf'), bytes('edited'), overwrite: true);
      final report = await engine.sync(localChanges: {p('A/deep/two.onf')});
      expect(report.uploaded, [p('A/deep/two.onf')]);
      expect(cache.lists.toSet(), {'', 'A', 'A/deep'});
      expect(await text(serverStore, 'A/deep/two.onf'), 'edited');
    });

    test('a local deletion is found through its path', () async {
      await local.deleteFile(p('B/three.onf'));
      final report = await engine.sync(localChanges: {p('B/three.onf')});
      expect(report.deletedRemotely, [p('B/three.onf')]);
      expect(cache.lists, isNot(contains('A')));
    });

    test('a moved folder is found through both of its paths', () async {
      await local.move(p('A'), p('Z'));
      final report = await engine.sync(localChanges: {p('A'), p('Z')});
      expect(report.isClean, isTrue);
      expect(await text(serverStore, 'Z/deep/two.onf'), 'A/deep/two.onf');
      expect(await serverStore.stat(p('A')), isNull);
    });

    test(
      'a server change is still found where the user changed nothing',
      () async {
        await put(serverStore, 'B/three.onf', 'from the server');
        final report = await engine.sync(localChanges: {});
        expect(report.downloaded, [p('B/three.onf')]);
        expect(cache.lists.toSet(), {'', 'B'});
      },
    );

    test('a change that is not named is left for the next full look', () async {
      // The list is the caller's promise. Without the name nothing is seen...
      await local.write(p('A/one.onf'), bytes('sneaky'), overwrite: true);
      var report = await engine.sync(localChanges: {});
      expect(report.uploaded, isEmpty);
      // ...and a full run finds it.
      report = await engine.sync(full: true);
      expect(report.uploaded, [p('A/one.onf')]);
    });

    test('full ignores the list', () async {
      await engine.sync(full: true, localChanges: {});
      expect(cache.lists.toSet(), {'', 'A', 'A/deep', 'B'});
    });
  });

  group('the index', () {
    test('lists the paths below a folder without going through all', () {
      final index = SyncIndex();
      const rec = SyncRecord(kind: EntryKind.note);
      index[p('a')] = const SyncRecord(kind: EntryKind.folder);
      index[p('a/x.onf')] = rec;
      index[p('a/y.onf')] = rec;
      index[p('b.onf')] = rec;
      expect(index.childrenOf(p('a')).map((e) => e.name).toSet(), {
        'x.onf',
        'y.onf',
      });
      expect(index.childrenOf(StoragePath.root).map((e) => e.name).toSet(), {
        'a',
        'b.onf',
      });
      index.remove(p('a/x.onf'));
      expect(index.childrenOf(p('a')).map((e) => e.name), ['y.onf']);
      // A restored index has the same lists.
      final back = SyncIndex.fromJson(index.toJson());
      expect(back.childrenOf(p('a')).map((e) => e.name), ['y.onf']);
    });

    test('an unchanged index is not written again', () async {
      final inner = _CountingStore();
      final cached = CachedIndexStore(inner);
      final index = await cached.load();
      index[p('a.onf')] = const SyncRecord(kind: EntryKind.note);
      await cached.save(index);
      await cached.save(index);
      expect(inner.saves, 1);
      index[p('b.onf')] = const SyncRecord(kind: EntryKind.note);
      await cached.save(index);
      expect(inner.saves, 2);
    });

    test('a quiet run does not write the index', () async {
      final inner = _CountingStore();
      store = MemorySyncIndexStore();
      final cached = CachedIndexStore(inner);
      engine = SyncEngine(local: local, remote: server, indexStore: cached);
      await engine.sync();
      final after = inner.saves;
      await engine.sync();
      await engine.sync(localChanges: {});
      expect(inner.saves, after);
    });
  });

  group('stats', () {
    test('a quiet run is one call to the server', () async {
      final report = await engine.sync();
      expect(report.stats.remoteTotal, 1, reason: 'only the root is asked');
      expect(report.stats.remoteCalls['stat'], 1);
      expect(report.stats.bytesDownloaded, 0);
      expect(report.stats.duration, isNot(Duration.zero));
    });

    test('transfers are counted with their bytes', () async {
      await put(serverStore, 'B/new.onf', 'twelve bytes');
      await put(local, 'up.onf', 'five!');
      final report = await engine.sync();
      expect(report.stats.remoteCalls['read'], 1);
      expect(report.stats.remoteCalls['write'], 1);
      expect(report.stats.bytesDownloaded, 12);
      expect(report.stats.bytesUploaded, 5);
      expect(report.stats.localCalls, greaterThan(0));
    });

    test('the token of the synced folder is reported', () async {
      final report = await engine.sync();
      final now = (await serverStore.stat(StoragePath.root))!.version;
      expect(report.topTokens[StoragePath.root], now);
      // A change on the server shows in the next report.
      await put(serverStore, 'B/x.onf', 'x');
      final later = await engine.sync();
      expect(later.topTokens[StoragePath.root], isNot(now));
    });

    test('stats of several runs add up in a merged report', () async {
      final a = await engine.sync();
      final b = await engine.sync();
      final merged = SyncReport()
        ..addAll(a)
        ..addAll(b);
      expect(
        merged.stats.remoteTotal,
        a.stats.remoteTotal + b.stats.remoteTotal,
      );
    });
  });

  group('many files at once', () {
    test('no more than the limit run together', () async {
      for (var i = 0; i < 20; i++) {
        await put(serverStore, 'Many/f$i.onf', 'x$i');
      }
      server.delay = const Duration(milliseconds: 5);
      engine = make(remoteConcurrency: 3);
      await engine.sync();
      expect(server.mostRunning, lessThanOrEqualTo(3));
      expect(server.mostRunning, greaterThan(1));
    });

    test('the limiter itself never runs more than its limit', () async {
      final spy = Spy(MemoryStorage());
      spy.delay = const Duration(milliseconds: 5);
      final limited = LimitedStorage(spy, 3);
      await Future.wait([
        for (var i = 0; i < 20; i++) limited.list(StoragePath.root),
      ]);
      expect(spy.mostRunning, lessThanOrEqualTo(3));
      expect(spy.mostRunning, greaterThan(1));
    });

    test('an offline server stops the run quickly', () async {
      for (var i = 0; i < 30; i++) {
        await put(local, 'Up/f$i.onf', 'x');
      }
      serverStore.simulateOffline();
      await expectLater(engine.sync(), throwsA(isA<Offline>()));
    });
  });

  group('progress', () {
    test('the index is saved during the run', () async {
      final counting = _CountingStore();
      for (var i = 0; i < 15; i++) {
        await put(local, 'Up/f$i.onf', 'x$i');
      }
      server.delay = const Duration(milliseconds: 3);
      engine = SyncEngine(
        local: local,
        remote: server,
        indexStore: counting,
        saveInterval: Duration.zero,
      );
      await engine.sync();
      expect(counting.saves, greaterThan(2));
    });

    test('progress is reported', () async {
      for (var i = 0; i < 10; i++) {
        await put(local, 'Up/f$i.onf', 'x$i');
      }
      final seen = <int>[];
      engine = SyncEngine(
        local: local,
        remote: server,
        indexStore: store,
        onProgress: (report, visited) => seen.add(visited),
      );
      server.delay = const Duration(milliseconds: 30);
      await engine.sync();
      expect(seen, isNotEmpty);
    });
  });
}

class _CountingStore extends MemorySyncIndexStore {
  int saves = 0;

  @override
  Future<void> save(SyncIndex index) {
    saves++;
    return super.save(index);
  }
}

/// A storage whose read of one file fails while [shouldFail] says so.
class _FailingRead extends LimitedStorage {
  _FailingRead(NoteStorage inner, this.target, this.shouldFail)
    : super(inner, 1 << 20);

  final String target;
  final bool Function() shouldFail;

  @override
  Future<StorageRead> read(StoragePath path) {
    if (path.value == target && shouldFail()) throw const NoSpace('boom');
    return super.read(path);
  }
}
