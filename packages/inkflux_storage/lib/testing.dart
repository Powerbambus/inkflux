// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The contract test suite that every [NoteStorage] backend must pass.
///
/// A backend's test file calls [runStorageContract] with a factory that
/// creates a fresh, empty storage:
///
/// ```dart
/// void main() => runStorageContract('my backend', () async => MyHarness());
/// ```
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:test/test.dart';

import 'inkflux_storage.dart';

/// A storage under test, plus what the tests need to change it from outside.
abstract class StorageHarness {
  NoteStorage get storage;

  /// Writes (creates or replaces) a file as another program would, without
  /// going through [storage]. Throw [UnsupportedError] if that is not
  /// possible; the tests that need it are skipped.
  Future<void> externalWrite(StoragePath path, Uint8List bytes);

  /// Deletes a file as another program would. Same rule as [externalWrite].
  Future<void> externalDelete(StoragePath path);

  /// Removes the storage and its resources.
  Future<void> dispose();
}

StoragePath _p(String s) => StoragePath.parse(s);

Uint8List _bytes(String s) => Uint8List.fromList(s.codeUnits);

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  final end = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(end)) fail('timed out waiting for a change');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

/// Runs the contract against backends made by [create]. [create] returns a
/// fresh, empty storage for every test.
void runStorageContract(
  String backend,
  Future<StorageHarness> Function() create,
) {
  group('storage contract: $backend', () {
    late StorageHarness h;
    late NoteStorage s;

    setUp(() async {
      h = await create();
      s = h.storage;
    });
    tearDown(() => h.dispose());

    Future<VersionToken> put(String path, String content) =>
        s.write(_p(path), _bytes(content));

    Future<void> expectUnchanged(
      String path,
      String content,
      VersionToken token,
    ) async {
      final r = await s.read(_p(path));
      expect(String.fromCharCodes(r.bytes), content);
      expect(r.version, token);
    }

    group('list and stat', () {
      test('a new storage has an empty root', () async {
        expect(await s.list(StoragePath.root), isEmpty);
        final root = await s.stat(StoragePath.root);
        expect(root, isNotNull);
        expect(root!.isFolder, isTrue);
      });

      test('stat of a missing path is null', () async {
        expect(await s.stat(_p('nothing.onf')), isNull);
        expect(await s.stat(_p('no/folder/nothing.onf')), isNull);
      });

      test(
        'list a missing folder is NotFound, a file is InvalidPath',
        () async {
          await expectLater(s.list(_p('missing')), throwsA(isA<NotFound>()));
          await put('a.onf', 'x');
          await expectLater(s.list(_p('a.onf')), throwsA(isA<InvalidPath>()));
        },
      );

      test('entries have kind, size, UTC time and the written token', () async {
        final t1 = await put('Note.onf', 'abc');
        final t2 = await put('Doc.pdf', 'abcd');
        await put('readme.txt', 'abcde');
        await s.createFolder(_p('Folder'));
        final entries = {
          for (final e in await s.list(StoragePath.root)) e.name: e,
        };
        expect(entries.keys.toSet(), {
          'Note.onf',
          'Doc.pdf',
          'readme.txt',
          'Folder',
        });
        expect(entries['Note.onf']!.kind, EntryKind.note);
        expect(entries['Doc.pdf']!.kind, EntryKind.pdf);
        expect(entries['readme.txt']!.kind, EntryKind.other);
        expect(entries['Folder']!.kind, EntryKind.folder);
        expect(entries['Note.onf']!.size, 3);
        expect(entries['Doc.pdf']!.size, 4);
        expect(entries['Note.onf']!.version, t1);
        expect(entries['Doc.pdf']!.version, t2);
        expect(entries['Note.onf']!.modified.isUtc, isTrue);
        expect(entries['Note.onf']!.path, _p('Note.onf'));
      });

      test('the extension is compared without regard to case', () async {
        await put('A.ONF', 'x');
        expect((await s.stat(_p('A.ONF')))!.kind, EntryKind.note);
      });

      test('list returns direct children only', () async {
        await s.createFolder(_p('f'));
        await s.createFolder(_p('f/g'));
        await put('f/a.onf', 'x');
        await put('f/g/b.onf', 'x');
        await put('top.onf', 'x');
        expect((await s.list(_p('f'))).map((e) => e.name).toSet(), {
          'a.onf',
          'g',
        });
        expect((await s.list(_p('f/g'))).single.name, 'b.onf');
      });

      test('names keep Unicode and spaces', () async {
        const name = 'Übung ö – 日本 😀.onf';
        await put(name, 'x');
        expect((await s.list(StoragePath.root)).single.name, name);
        expect(await s.stat(_p(name)), isNotNull);
      });
    });

    group('read', () {
      test('returns what was written, with the token of the write', () async {
        final t = await put('a.onf', 'hello');
        final r = await s.read(_p('a.onf'));
        expect(String.fromCharCodes(r.bytes), 'hello');
        expect(r.version, t);
      });

      test('keeps every byte value and large and empty files', () async {
        final all = Uint8List.fromList(List.generate(256, (i) => i));
        await s.write(_p('all.onf'), all);
        expect((await s.read(_p('all.onf'))).bytes, all);
        final big = Uint8List(2 * 1024 * 1024)
          ..fillRange(0, 2 * 1024 * 1024, 7);
        await s.write(_p('big.onf'), big);
        expect((await s.read(_p('big.onf'))).bytes, big);
        await s.write(_p('empty.onf'), Uint8List(0));
        expect((await s.read(_p('empty.onf'))).bytes, isEmpty);
        expect((await s.stat(_p('empty.onf')))!.size, 0);
      });

      test('a missing file is NotFound, a folder is InvalidPath', () async {
        await expectLater(s.read(_p('x.onf')), throwsA(isA<NotFound>()));
        await s.createFolder(_p('d'));
        await expectLater(s.read(_p('d')), throwsA(isA<InvalidPath>()));
      });

      test('the bytes are copies', () async {
        final input = _bytes('abc');
        await s.write(_p('a.onf'), input);
        input[0] = 0x7A;
        final r = await s.read(_p('a.onf'));
        expect(String.fromCharCodes(r.bytes), 'abc');
        r.bytes[0] = 0x7A;
        expect(String.fromCharCodes((await s.read(_p('a.onf'))).bytes), 'abc');
      });

      test('reading twice without a change gives the same token', () async {
        await put('a.onf', 'x');
        final a = await s.read(_p('a.onf'));
        final b = await s.read(_p('a.onf'));
        expect(a.version, b.version);
        expect((await s.stat(_p('a.onf')))!.version, a.version);
      });
    });

    group('write', () {
      test('creates a file; a second create is AlreadyExists', () async {
        final t = await put('a.onf', 'one');
        await expectLater(put('a.onf', 'two'), throwsA(isA<AlreadyExists>()));
        await expectUnchanged('a.onf', 'one', t);
      });

      test('overwrite replaces and gives a new token', () async {
        final t1 = await put('a.onf', 'one');
        final t2 = await s.write(_p('a.onf'), _bytes('two'), overwrite: true);
        expect(t2, isNot(t1));
        await expectUnchanged('a.onf', 'two', t2);
      });

      test('overwrite creates a missing file too', () async {
        final t = await s.write(_p('a.onf'), _bytes('x'), overwrite: true);
        await expectUnchanged('a.onf', 'x', t);
      });

      test('with the current token it replaces', () async {
        final t1 = await put('a.onf', 'one');
        final t2 = await s.write(_p('a.onf'), _bytes('two'), expected: t1);
        expect(t2, isNot(t1));
        await expectUnchanged('a.onf', 'two', t2);
        // The new token is the next expected one.
        final t3 = await s.write(_p('a.onf'), _bytes('three'), expected: t2);
        await expectUnchanged('a.onf', 'three', t3);
      });

      test(
        'with a stale token it is a StorageConflict and changes nothing',
        () async {
          final t1 = await put('a.onf', 'one');
          final t2 = await s.write(_p('a.onf'), _bytes('two'), expected: t1);
          Object? error;
          try {
            await s.write(_p('a.onf'), _bytes('three'), expected: t1);
          } on Object catch (e) {
            error = e;
          }
          expect(error, isA<StorageConflict>());
          final conflict = error! as StorageConflict;
          expect(conflict.expected, t1);
          expect(conflict.actual, t2);
          await expectUnchanged('a.onf', 'two', t2);
        },
      );

      test('with a token for a missing file it is a StorageConflict', () async {
        final t = await put('a.onf', 'one');
        await s.deleteFile(_p('a.onf'));
        Object? error;
        try {
          await s.write(_p('a.onf'), _bytes('two'), expected: t);
        } on Object catch (e) {
          error = e;
        }
        expect(error, isA<StorageConflict>());
        expect((error! as StorageConflict).actual, isNull);
        expect(await s.stat(_p('a.onf')), isNull);
      });

      test('expected and overwrite together are rejected', () async {
        final t = await put('a.onf', 'one');
        await expectLater(
          s.write(_p('a.onf'), _bytes('x'), expected: t, overwrite: true),
          throwsA(isA<ArgumentError>()),
        );
        await expectUnchanged('a.onf', 'one', t);
      });

      test('the parent must exist and be a folder', () async {
        await expectLater(put('no/a.onf', 'x'), throwsA(isA<NotFound>()));
        await put('file.onf', 'x');
        await expectLater(
          put('file.onf/a.onf', 'x'),
          throwsA(isA<InvalidPath>()),
        );
      });

      test('a folder or the root cannot be written', () async {
        await s.createFolder(_p('d'));
        await expectLater(put('d', 'x'), throwsA(isA<AlreadyExists>()));
        await expectLater(
          s.write(_p('d'), _bytes('x'), overwrite: true),
          throwsA(isA<AlreadyExists>()),
        );
        await expectLater(
          s.write(StoragePath.root, _bytes('x')),
          throwsA(isA<InvalidPath>()),
        );
      });

      test('readers never see a mix of two versions', () async {
        const size = 256 * 1024;
        final a = Uint8List(size)..fillRange(0, size, 0x41);
        final b = Uint8List(size)..fillRange(0, size, 0x42);
        await s.write(_p('a.onf'), a);
        var writing = true;
        final seen = <int>{};
        final reader = () async {
          while (writing) {
            final r = await s.read(_p('a.onf'));
            expect(r.bytes.length, size);
            final first = r.bytes.first;
            expect(r.bytes.every((v) => v == first), isTrue);
            seen.add(first);
          }
        }();
        for (var i = 0; i < 20; i++) {
          await s.write(_p('a.onf'), i.isEven ? b : a, overwrite: true);
        }
        writing = false;
        await reader;
        expect(seen, isNotEmpty);
      });

      test('a failed write leaves no trace', () async {
        final t = await put('a.onf', 'one');
        await expectLater(put('a.onf', 'two'), throwsA(isA<AlreadyExists>()));
        await expectLater(
          s.write(_p('new.onf'), _bytes('x'), expected: t),
          throwsA(isA<StorageConflict>()),
        );
        expect((await s.list(StoragePath.root)).map((e) => e.name), ['a.onf']);
      });
    });

    group('createFolder', () {
      test('creates nested folders', () async {
        await s.createFolder(_p('a'));
        await s.createFolder(_p('a/b'));
        expect((await s.stat(_p('a/b')))!.isFolder, isTrue);
        expect((await s.list(_p('a'))).single.name, 'b');
      });

      test('an existing entry is AlreadyExists', () async {
        await s.createFolder(_p('a'));
        await put('f.onf', 'x');
        await expectLater(
          s.createFolder(_p('a')),
          throwsA(isA<AlreadyExists>()),
        );
        await expectLater(
          s.createFolder(_p('f.onf')),
          throwsA(isA<AlreadyExists>()),
        );
        await expectLater(
          s.createFolder(StoragePath.root),
          throwsA(isA<AlreadyExists>()),
        );
      });

      test('the parent must exist and be a folder', () async {
        await expectLater(s.createFolder(_p('x/y')), throwsA(isA<NotFound>()));
        await put('f.onf', 'x');
        await expectLater(
          s.createFolder(_p('f.onf/y')),
          throwsA(isA<InvalidPath>()),
        );
      });
    });

    group('move', () {
      test('renames a file and keeps its content', () async {
        await put('a.onf', 'content');
        await s.move(_p('a.onf'), _p('b.onf'));
        expect(await s.stat(_p('a.onf')), isNull);
        expect(
          String.fromCharCodes((await s.read(_p('b.onf'))).bytes),
          'content',
        );
      });

      test('moves a file into another folder', () async {
        await s.createFolder(_p('d'));
        await put('a.onf', 'content');
        await s.move(_p('a.onf'), _p('d/a.onf'));
        expect(
          await s.list(StoragePath.root).then((l) => l.map((e) => e.name)),
          ['d'],
        );
        expect((await s.list(_p('d'))).single.name, 'a.onf');
      });

      test('moves a folder with its content', () async {
        await s.createFolder(_p('a'));
        await s.createFolder(_p('a/sub'));
        await put('a/one.onf', '1');
        await put('a/sub/two.onf', '2');
        await s.move(_p('a'), _p('b'));
        expect(await s.stat(_p('a')), isNull);
        expect(await s.stat(_p('a/one.onf')), isNull);
        expect(
          String.fromCharCodes((await s.read(_p('b/one.onf'))).bytes),
          '1',
        );
        expect(
          String.fromCharCodes((await s.read(_p('b/sub/two.onf'))).bytes),
          '2',
        );
      });

      test('an existing target is AlreadyExists and nothing changes', () async {
        final ta = await put('a.onf', 'A');
        final tb = await put('b.onf', 'B');
        await s.createFolder(_p('d'));
        await expectLater(
          s.move(_p('a.onf'), _p('b.onf')),
          throwsA(isA<AlreadyExists>()),
        );
        await expectLater(
          s.move(_p('a.onf'), _p('d')),
          throwsA(isA<AlreadyExists>()),
        );
        await expectLater(
          s.move(_p('a.onf'), _p('a.onf')),
          throwsA(isA<AlreadyExists>()),
        );
        await expectUnchanged('a.onf', 'A', ta);
        await expectUnchanged('b.onf', 'B', tb);
      });

      test('a missing source or target folder is NotFound', () async {
        await put('a.onf', 'A');
        await expectLater(
          s.move(_p('x.onf'), _p('y.onf')),
          throwsA(isA<NotFound>()),
        );
        await expectLater(
          s.move(_p('a.onf'), _p('no/a.onf')),
          throwsA(isA<NotFound>()),
        );
        expect(await s.stat(_p('a.onf')), isNotNull);
      });

      test('the root and a folder into itself are InvalidPath', () async {
        await s.createFolder(_p('a'));
        await s.createFolder(_p('a/b'));
        await expectLater(
          s.move(StoragePath.root, _p('x')),
          throwsA(isA<InvalidPath>()),
        );
        await expectLater(
          s.move(_p('a'), _p('a/b/c')),
          throwsA(isA<InvalidPath>()),
        );
        expect(await s.stat(_p('a/b')), isNotNull);
      });

      test('a rename that only changes the case works', () async {
        await put('note.onf', 'x');
        await s.move(_p('note.onf'), _p('Note.onf'));
        expect((await s.list(StoragePath.root)).single.name, 'Note.onf');
      });
    });

    group('delete', () {
      test('deleteFile removes the file', () async {
        await put('a.onf', 'x');
        await s.deleteFile(_p('a.onf'));
        expect(await s.stat(_p('a.onf')), isNull);
        expect(await s.list(StoragePath.root), isEmpty);
      });

      test(
        'deleteFile: missing is NotFound, a folder is InvalidPath',
        () async {
          await expectLater(
            s.deleteFile(_p('x.onf')),
            throwsA(isA<NotFound>()),
          );
          await s.createFolder(_p('d'));
          await expectLater(s.deleteFile(_p('d')), throwsA(isA<InvalidPath>()));
          expect(await s.stat(_p('d')), isNotNull);
        },
      );

      test('deleteFolder removes an empty folder', () async {
        await s.createFolder(_p('d'));
        await s.deleteFolder(_p('d'));
        expect(await s.stat(_p('d')), isNull);
      });

      test('a non-empty folder needs recursive', () async {
        await s.createFolder(_p('d'));
        final t = await put('d/a.onf', 'x');
        await expectLater(
          s.deleteFolder(_p('d')),
          throwsA(isA<FolderNotEmpty>()),
        );
        await expectUnchanged('d/a.onf', 'x', t);
        await s.deleteFolder(_p('d'), recursive: true);
        expect(await s.stat(_p('d')), isNull);
        expect(await s.stat(_p('d/a.onf')), isNull);
      });

      test('recursive removes nested content', () async {
        await s.createFolder(_p('d'));
        await s.createFolder(_p('d/e'));
        await put('d/e/a.onf', 'x');
        await s.deleteFolder(_p('d'), recursive: true);
        expect(await s.list(StoragePath.root), isEmpty);
      });

      test('deleteFolder: missing, a file and the root', () async {
        await expectLater(s.deleteFolder(_p('x')), throwsA(isA<NotFound>()));
        await put('a.onf', 'x');
        await expectLater(
          s.deleteFolder(_p('a.onf')),
          throwsA(isA<InvalidPath>()),
        );
        await expectLater(
          s.deleteFolder(StoragePath.root, recursive: true),
          throwsA(isA<InvalidPath>()),
        );
        expect(await s.stat(_p('a.onf')), isNotNull);
      });
    });

    group('changes by another program', () {
      test('a token that was read is stale after an external write', () async {
        final t = await put('a.onf', 'mine');
        try {
          await h.externalWrite(_p('a.onf'), _bytes('theirs'));
        } on UnsupportedError {
          markTestSkipped('this harness cannot change files from outside');
          return;
        }
        if (!s.capabilities.supportsVersionTokens) {
          markTestSkipped('no reliable version tokens');
          return;
        }
        expect((await s.read(_p('a.onf'))).version, isNot(t));
        await expectLater(
          s.write(_p('a.onf'), _bytes('mine, edited'), expected: t),
          throwsA(isA<StorageConflict>()),
        );
        expect(
          String.fromCharCodes((await s.read(_p('a.onf'))).bytes),
          'theirs',
        );
      });

      test(
        'an external delete is a StorageConflict for a write with a token',
        () async {
          final t = await put('a.onf', 'mine');
          try {
            await h.externalDelete(_p('a.onf'));
          } on UnsupportedError {
            markTestSkipped('this harness cannot change files from outside');
            return;
          }
          await expectLater(
            s.write(_p('a.onf'), _bytes('x'), expected: t),
            throwsA(isA<StorageConflict>()),
          );
        },
      );

      test('a new external file shows up in list', () async {
        try {
          await h.externalWrite(_p('new.onf'), _bytes('x'));
        } on UnsupportedError {
          markTestSkipped('this harness cannot change files from outside');
          return;
        }
        expect((await s.list(StoragePath.root)).single.name, 'new.onf');
      });
    });

    group('watch', () {
      late List<StorageChange> events;
      StreamSubscription<StorageChange>? sub;

      // A backend may need a moment to set up its watches; changes made
      // before that are not required to be reported.
      Future<void> startWatching(String folder) async {
        events = [];
        sub = s.watch(_p(folder)).listen(events.add);
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }

      tearDown(() async => sub?.cancel());

      test('without the capability watch is unsupported', () {
        if (s.capabilities.supportsWatch) {
          markTestSkipped('this backend can watch');
          return;
        }
        expect(() => s.watch(StoragePath.root), throwsUnsupportedError);
      });

      test('reports created, modified, moved and removed', () async {
        if (!s.capabilities.supportsWatch) {
          markTestSkipped('this backend cannot watch');
          return;
        }
        await startWatching('');
        final t1 = await s.write(_p('a.onf'), _bytes('1'), origin: 'app');
        await _waitFor(() => events.isNotEmpty);
        final t2 = await s.write(
          _p('a.onf'),
          _bytes('2'),
          overwrite: true,
          origin: 'app',
        );
        await _waitFor(() => events.length >= 2);
        await s.move(_p('a.onf'), _p('b.onf'), origin: 'app');
        await _waitFor(() => events.length >= 3);
        await s.deleteFile(_p('b.onf'), origin: 'app');
        await _waitFor(() => events.length >= 4);

        expect(events.map((e) => e.kind), [
          ChangeKind.created,
          ChangeKind.modified,
          ChangeKind.moved,
          ChangeKind.removed,
        ]);
        expect(events[0].path, _p('a.onf'));
        expect(events[0].version, t1);
        expect(events[1].version, t2);
        expect(events[2].oldPath, _p('a.onf'));
        expect(events[2].path, _p('b.onf'));
        expect(events[3].path, _p('b.onf'));
        expect(events.every((e) => e.origin == 'app' && !e.isExternal), isTrue);
      });

      test('reports folders once', () async {
        if (!s.capabilities.supportsWatch) {
          markTestSkipped('this backend cannot watch');
          return;
        }
        await startWatching('');
        await s.createFolder(_p('d'), origin: 'app');
        await put('d/a.onf', 'x');
        await _waitFor(() => events.length >= 2);
        events.clear();
        await s.move(_p('d'), _p('e'), origin: 'app');
        await _waitFor(() => events.isNotEmpty);
        await s.deleteFolder(_p('e'), recursive: true, origin: 'app');
        await _waitFor(() => events.length >= 2);
        expect(events.map((e) => (e.kind, e.path.value)), [
          (ChangeKind.moved, 'e'),
          (ChangeKind.removed, 'e'),
        ]);
      });

      test('an external change has no origin', () async {
        if (!s.capabilities.supportsWatch) {
          markTestSkipped('this backend cannot watch');
          return;
        }
        await startWatching('');
        try {
          await h.externalWrite(_p('ext.onf'), _bytes('x'));
        } on UnsupportedError {
          markTestSkipped('this harness cannot change files from outside');
          return;
        }
        await _waitFor(() => events.isNotEmpty);
        expect(events.first.path, _p('ext.onf'));
        expect(events.first.isExternal, isTrue);
        expect(events.first.origin, isNull);
        // The token tells the app it is not its own write.
        final own = await s.write(_p('own.onf'), _bytes('y'), origin: 'app');
        await _waitFor(() => events.any((e) => e.path == _p('own.onf')));
        final ownEvent = events.firstWhere((e) => e.path == _p('own.onf'));
        expect(ownEvent.origin, 'app');
        expect(ownEvent.version, own);
      });

      test('covers the folder and everything below it, nothing else', () async {
        if (!s.capabilities.supportsWatch) {
          markTestSkipped('this backend cannot watch');
          return;
        }
        await s.createFolder(_p('watched'));
        await s.createFolder(_p('watched/sub'));
        await s.createFolder(_p('other'));
        await startWatching('watched');
        await put('other/x.onf', 'x');
        await put('top.onf', 'x');
        await put('watched/sub/deep.onf', 'x');
        await _waitFor(() => events.isNotEmpty);
        await put('watched/direct.onf', 'x');
        await _waitFor(() => events.length >= 2);
        expect(events.map((e) => e.path.value).toSet(), {
          'watched/sub/deep.onf',
          'watched/direct.onf',
        });
      });

      test('cancelling the subscription stops the events', () async {
        if (!s.capabilities.supportsWatch) {
          markTestSkipped('this backend cannot watch');
          return;
        }
        await startWatching('');
        await put('a.onf', 'x');
        await _waitFor(() => events.isNotEmpty);
        await sub!.cancel();
        sub = null;
        final count = events.length;
        await put('b.onf', 'x');
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(events.length, count);
      });
    });
  });
}
