// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_sync/inkflux_sync.dart';
import 'package:test/test.dart';

StoragePath p(String s) => StoragePath.parse(s);

Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

Future<void> put(NoteStorage s, String path, String text) =>
    s.write(p(path), bytes(text), overwrite: true);

Future<String?> text(NoteStorage s, String path) async {
  if (await s.stat(p(path)) == null) return null;
  return utf8.decode((await s.read(p(path))).bytes);
}

Future<Set<String>> names(NoteStorage s, [String folder = '']) async => {
  for (final e in await s.list(p(folder))) e.name,
};

void main() {
  late ManualClock clock;
  late MemoryStorage local;
  late MemoryStorage remote;
  late MemorySyncIndexStore store;
  late SyncEngine engine;

  SyncEngine makeEngine({ConflictPolicy policy = ConflictPolicy.keepBoth}) =>
      SyncEngine(
        local: local,
        remote: remote,
        indexStore: store,
        policy: policy,
        clock: () => DateTime.utc(2026, 10, 26, 12, 30),
      );

  setUp(() {
    clock = ManualClock();
    local = MemoryStorage(clock: clock.call);
    remote = MemoryStorage(
      clock: clock.call,
      capabilities: const StorageCapabilities(
        isRemote: true,
        supportsWatch: false,
        supportsVersionTokens: true,
        supportsServerTrash: true,
      ),
    );
    store = MemorySyncIndexStore();
    engine = makeEngine();
  });

  group('one side only', () {
    test('new local files and folders are uploaded', () async {
      await local.createFolder(p('Uni'));
      await put(local, 'Uni/Math.onf', 'math');
      await put(local, 'Plan.pdf', 'pdf');

      final report = await engine.sync();

      expect(await text(remote, 'Uni/Math.onf'), 'math');
      expect(await text(remote, 'Plan.pdf'), 'pdf');
      expect(report.uploaded, [p('Plan.pdf'), p('Uni/Math.onf')]);
      expect(report.isClean, isTrue);
    });

    test('new server files and folders are downloaded', () async {
      await remote.createFolder(p('Work'));
      await put(remote, 'Work/Todo.onf', 'todo');

      final report = await engine.sync();

      expect(await text(local, 'Work/Todo.onf'), 'todo');
      expect(report.downloaded, [p('Work/Todo.onf')]);
    });

    test('empty folders are created on the other side', () async {
      await local.createFolder(p('A'));
      await remote.createFolder(p('B'));
      await engine.sync();
      expect(await names(local), {'A', 'B'});
      expect(await names(remote), {'A', 'B'});
    });

    test('files that are not notes, PDFs or folders are ignored', () async {
      await put(local, 'readme.txt', 'x');
      await put(remote, 'other.docx', 'y');
      await engine.sync();
      expect(await names(remote), isNot(contains('readme.txt')));
      expect(await names(local), isNot(contains('other.docx')));
    });

    test('a second run with no changes does nothing', () async {
      await put(local, 'A.onf', 'a');
      await put(remote, 'B.onf', 'b');
      await engine.sync();
      final report = await engine.sync();
      expect(report.changedAnything, isFalse);
      expect(report.isClean, isTrue);
    });
  });

  group('changes on one side', () {
    setUp(() async {
      await put(local, 'N.onf', 'v1');
      await engine.sync();
      clock.advance(const Duration(minutes: 1));
    });

    test('a local edit is uploaded', () async {
      await put(local, 'N.onf', 'v2');
      final report = await engine.sync();
      expect(await text(remote, 'N.onf'), 'v2');
      expect(report.uploaded, [p('N.onf')]);
      expect((await engine.sync()).changedAnything, isFalse);
    });

    test('a server edit is downloaded', () async {
      await put(remote, 'N.onf', 'v2');
      final report = await engine.sync();
      expect(await text(local, 'N.onf'), 'v2');
      expect(report.downloaded, [p('N.onf')]);
      expect((await engine.sync()).changedAnything, isFalse);
    });

    test('a local deletion is copied to the server', () async {
      await local.deleteFile(p('N.onf'));
      final report = await engine.sync();
      expect(await text(remote, 'N.onf'), isNull);
      expect(report.deletedRemotely, [p('N.onf')]);
      expect((await engine.sync()).changedAnything, isFalse);
    });

    test('a server deletion is copied to the cache', () async {
      await remote.deleteFile(p('N.onf'));
      final report = await engine.sync();
      expect(await text(local, 'N.onf'), isNull);
      expect(report.deletedLocally, [p('N.onf')]);
    });

    test('a local deletion loses against a server edit', () async {
      await local.deleteFile(p('N.onf'));
      await put(remote, 'N.onf', 'v2');
      await engine.sync();
      expect(await text(local, 'N.onf'), 'v2');
      expect(await text(remote, 'N.onf'), 'v2');
    });

    test('a server deletion loses against a local edit', () async {
      await remote.deleteFile(p('N.onf'));
      await put(local, 'N.onf', 'v2');
      await engine.sync();
      expect(await text(local, 'N.onf'), 'v2');
      expect(await text(remote, 'N.onf'), 'v2');
    });
  });

  group('changes on both sides', () {
    setUp(() async {
      await put(local, 'N.onf', 'v1');
      await engine.sync();
      clock.advance(const Duration(minutes: 1));
    });

    test('equal contents are not a conflict', () async {
      await put(local, 'N.onf', 'same');
      await put(remote, 'N.onf', 'same');
      final report = await engine.sync();
      expect(report.conflicts, isEmpty);
      expect(report.changedAnything, isFalse);
      expect((await engine.sync()).changedAnything, isFalse);
    });

    test('keepBoth saves the local version as a copy', () async {
      await put(local, 'N.onf', 'mine');
      await put(remote, 'N.onf', 'theirs');

      final report = await engine.sync();

      const copy = 'N (conflict 2026-10-26 12-30).onf';
      expect(await text(local, 'N.onf'), 'theirs');
      expect(await text(remote, 'N.onf'), 'theirs');
      expect(await text(local, copy), 'mine');
      expect(await text(remote, copy), 'mine');
      expect(report.conflicts.single.outcome, ConflictOutcome.keptBoth);
      expect(report.conflicts.single.copy, p(copy));
      expect(report.isClean, isTrue);
      expect((await engine.sync()).changedAnything, isFalse);
    });

    test('a second conflict in the same minute gets another copy', () async {
      await put(local, 'N.onf', 'mine');
      await put(remote, 'N.onf', 'theirs');
      await engine.sync();
      await put(local, 'N.onf', 'mine 2');
      await put(remote, 'N.onf', 'theirs 2');
      await engine.sync();
      expect(await names(local), hasLength(3));
      expect(await names(remote), await names(local));
    });

    test('newerWins: the later local edit replaces the server', () async {
      engine = makeEngine(policy: ConflictPolicy.newerWins);
      await put(remote, 'N.onf', 'theirs');
      clock.advance(const Duration(minutes: 1));
      await put(local, 'N.onf', 'mine');
      final report = await engine.sync();
      expect(await text(remote, 'N.onf'), 'mine');
      expect(await text(local, 'N.onf'), 'mine');
      expect(report.conflicts.single.outcome, ConflictOutcome.localWon);
    });

    test('newerWins: the later server edit replaces the cache', () async {
      engine = makeEngine(policy: ConflictPolicy.newerWins);
      await put(local, 'N.onf', 'mine');
      clock.advance(const Duration(minutes: 1));
      await put(remote, 'N.onf', 'theirs');
      final report = await engine.sync();
      expect(await text(local, 'N.onf'), 'theirs');
      expect(report.conflicts.single.outcome, ConflictOutcome.remoteWon);
    });

    test('newerWins with equal times keeps both', () async {
      engine = makeEngine(policy: ConflictPolicy.newerWins);
      await put(local, 'N.onf', 'mine');
      await put(remote, 'N.onf', 'theirs');
      final report = await engine.sync();
      expect(report.conflicts.single.outcome, ConflictOutcome.keptBoth);
    });

    test('both sides new with different contents is a conflict', () async {
      await put(local, 'New.onf', 'mine');
      await put(remote, 'New.onf', 'theirs');
      final report = await engine.sync();
      expect(report.conflicts.single.outcome, ConflictOutcome.keptBoth);
      expect(await text(local, 'New.onf'), 'theirs');
    });
  });

  group('folders', () {
    setUp(() async {
      await local.createFolder(p('F'));
      await put(local, 'F/A.onf', 'a');
      await engine.sync();
    });

    test('a folder deleted on the server is deleted in the cache', () async {
      await remote.deleteFile(p('F/A.onf'));
      await remote.deleteFolder(p('F'));
      final report = await engine.sync();
      expect(await local.stat(p('F')), isNull);
      expect(report.deletedLocally, containsAll([p('F/A.onf'), p('F')]));
    });

    test('a folder deleted in the cache is deleted on the server', () async {
      await local.deleteFile(p('F/A.onf'));
      await local.deleteFolder(p('F'));
      await engine.sync();
      expect(await remote.stat(p('F')), isNull);
    });

    test('a folder deleted on the server keeps a changed file', () async {
      await remote.deleteFile(p('F/A.onf'));
      await remote.deleteFolder(p('F'));
      await put(local, 'F/A.onf', 'edited');
      await engine.sync();
      expect(await text(local, 'F/A.onf'), 'edited');
      expect(await text(remote, 'F/A.onf'), 'edited');
    });

    test('a new file in a folder deleted on the server survives', () async {
      await remote.deleteFile(p('F/A.onf'));
      await remote.deleteFolder(p('F'));
      await put(local, 'F/B.onf', 'b');
      await engine.sync();
      expect(await text(remote, 'F/B.onf'), 'b');
      expect(await local.stat(p('F')), isNotNull);
    });

    test('a folder with an ignored file is restored, not lost', () async {
      await put(local, 'F/notes.txt', 'x');
      await remote.deleteFile(p('F/A.onf'));
      await remote.deleteFolder(p('F'));
      await engine.sync();
      expect(await text(local, 'F/notes.txt'), 'x');
      expect(await remote.stat(p('F')), isNotNull);
    });

    test(
      'a folder that vanished on the server is not recreated empty',
      () async {
        await remote.deleteFile(p('F/A.onf'));
        await remote.deleteFolder(p('F'));
        await expectLater(
          engine.sync(folder: p('F')),
          throwsA(isA<NotFound>()),
        );
        expect(await text(local, 'F/A.onf'), 'a');
        expect(await remote.stat(p('F')), isNull);
      },
    );

    test('a folder synced on its own is remembered, too', () async {
      await local.createFolder(p('H'));
      await put(local, 'H/B.onf', 'b');
      await engine.sync(folder: p('H'));
      await remote.deleteFile(p('H/B.onf'));
      await remote.deleteFolder(p('H'));
      await expectLater(engine.sync(folder: p('H')), throwsA(isA<NotFound>()));
      expect(await text(local, 'H/B.onf'), 'b');
    });

    test(
      'a folder that was never synced is created on the other side',
      () async {
        await put(local, 'New.onf', 'n');
        await local.createFolder(p('G'));
        await engine.sync(folder: p('G'));
        expect(await remote.stat(p('G')), isNotNull);
      },
    );

    test('non-recursive sync stays in its folder', () async {
      await put(local, 'Top.onf', 't');
      await put(local, 'F/B.onf', 'b');
      await engine.sync(recursive: false);
      expect(await text(remote, 'Top.onf'), 't');
      expect(await text(remote, 'F/B.onf'), isNull);
    });

    test('syncing a subfolder leaves the rest alone', () async {
      await put(local, 'Top.onf', 't');
      await put(local, 'F/B.onf', 'b');
      await engine.sync(folder: p('F'));
      expect(await text(remote, 'F/B.onf'), 'b');
      expect(await text(remote, 'Top.onf'), isNull);
    });

    test('a file against a folder of the same name is a problem', () async {
      await local.createFolder(p('X.onf'));
      await put(remote, 'X.onf', 'file');
      final report = await engine.sync();
      expect(report.problems.single.path, p('X.onf'));
      expect(report.problems.single.error, isA<InvalidPath>());
      expect(await text(remote, 'X.onf'), 'file');
    });
  });

  group('failures', () {
    test('offline stops the run, keeps progress and recovers', () async {
      await put(local, 'A.onf', 'a');
      remote.simulateOffline();
      await expectLater(engine.sync(), throwsA(isA<Offline>()));
      expect(await text(local, 'A.onf'), 'a');

      remote.clearFailures();
      final report = await engine.sync();
      expect(await text(remote, 'A.onf'), 'a');
      expect(report.uploaded, [p('A.onf')]);
    });

    test('a failing file does not stop the others', () async {
      await put(local, 'A.onf', 'a');
      await put(local, 'B.onf', 'b');
      remote.failWith(const NoSpace(), on: {StorageOperation.write}, times: 1);
      final report = await engine.sync();
      expect(report.problems.single.error, isA<NoSpace>());
      expect(report.uploaded, hasLength(1));

      final again = await engine.sync();
      expect(again.isClean, isTrue);
      expect(await names(remote), {'A.onf', 'B.onf'});
    });

    test('a cache file edited during the run is not overwritten', () async {
      await put(local, 'N.onf', 'v1');
      await engine.sync();
      await put(remote, 'N.onf', 'v2');
      // The editor saves while the sync reads the server.
      local.failWith(
        const StorageConflict('N.onf', expected: VersionToken('x')),
        on: {StorageOperation.write},
        times: 1,
      );
      final report = await engine.sync();
      expect(report.problems.single.error, isA<StorageConflict>());
      expect(await text(local, 'N.onf'), 'v1');

      final again = await engine.sync();
      expect(again.isClean, isTrue);
      expect(await text(local, 'N.onf'), 'v2');
    });

    test('a lost index never loses a note', () async {
      await put(local, 'Same.onf', 's');
      await put(local, 'Diff.onf', 'mine');
      await engine.sync();
      await put(remote, 'Diff.onf', 'theirs');

      store = MemorySyncIndexStore();
      engine = makeEngine();
      final report = await engine.sync();

      expect(report.conflicts, hasLength(1));
      expect(report.conflicts.single.path, p('Diff.onf'));
      final all = await names(remote);
      expect(all, contains('Same.onf'));
      expect(all.where((n) => n.startsWith('Diff')), hasLength(2));
    });

    test('a missing server root deletes nothing in the cache', () async {
      await put(local, 'A.onf', 'a');
      await engine.sync();
      final empty = _RootlessStorage(remote);
      engine = SyncEngine(local: local, remote: empty, indexStore: store);
      await expectLater(engine.sync(), throwsA(isA<NotFound>()));
      expect(await text(local, 'A.onf'), 'a');
    });

    test('runs started together are serialized', () async {
      await put(local, 'A.onf', 'a');
      final reports = await Future.wait([engine.sync(), engine.sync()]);
      expect(reports[0].uploaded, [p('A.onf')]);
      expect(reports[1].changedAnything, isFalse);
    });
  });

  group('SyncIndex', () {
    test('survives a round trip', () {
      final index = SyncIndex({
        p('A.onf'): const SyncRecord(
          kind: EntryKind.note,
          local: VersionToken('l'),
          remote: VersionToken('r'),
        ),
        p('F'): const SyncRecord(kind: EntryKind.folder),
      });
      final back = SyncIndex.fromJson(index.toJson());
      expect(back.length, 2);
      expect(back[p('A.onf')]!.remote, const VersionToken('r'));
      expect(back[p('F')]!.isFolder, isTrue);
    });

    test('garbage gives an empty index', () {
      expect(SyncIndex.fromJson('not json').length, 0);
      expect(SyncIndex.fromJson('{"format":99,"records":[]}').length, 0);
    });
  });
}

/// A storage whose root does not exist (as a WebDAV base folder that was
/// removed on the server).
class _RootlessStorage implements NoteStorage {
  _RootlessStorage(this._inner);

  final NoteStorage _inner;

  @override
  StorageCapabilities get capabilities => _inner.capabilities;

  @override
  Future<StorageEntry?> stat(StoragePath path) async =>
      path.isRoot ? null : _inner.stat(path);

  @override
  Future<List<StorageEntry>> list(StoragePath folder) =>
      throw NotFound(folder.value);

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}
