// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_storage/local.dart';
import 'package:test/test.dart';

StoragePath p(String s) => StoragePath.parse(s);
Uint8List b(String s) => Uint8List.fromList(s.codeUnits);
String text(Uint8List bytes) => String.fromCharCodes(bytes);

void main() {
  late Directory dir;
  late Directory outside;
  late LocalFolderStorage s;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('inkflux_local_');
    outside = await Directory.systemTemp.createTemp('inkflux_outside_');
    s = LocalFolderStorage(dir.path);
  });
  tearDown(() async {
    await s.close();
    await dir.delete(recursive: true);
    await outside.delete(recursive: true);
  });

  List<String> filesOnDisk() => [
    for (final e in dir.listSync(recursive: true))
      if (e is File) e.path.substring(s.rootPath.length + 1),
  ]..sort();

  group('atomic writes', () {
    test('a crash before the rename leaves the old file untouched', () async {
      final t = await s.write(p('a.onf'), b('old'));
      final crashing = LocalFolderStorage(
        dir.path,
        testHook: (stage, path) {
          if (stage == LocalWriteStage.afterTemporaryFile) {
            throw const SimulatedCrash();
          }
        },
      );
      await expectLater(
        crashing.write(p('a.onf'), b('new'), expected: t),
        throwsA(isA<SimulatedCrash>()),
      );
      // A reader sees the complete old content, with its old token.
      final r = await s.read(p('a.onf'));
      expect(text(r.bytes), 'old');
      expect(r.version, t);
      // The temporary file is stale, hidden from list, and cleaned up later.
      expect(
        filesOnDisk().where((f) => f.endsWith(temporaryFileSuffix)),
        hasLength(1),
      );
      expect((await s.list(StoragePath.root)).map((e) => e.name), ['a.onf']);
      expect(await s.cleanStaleTemporaryFiles(olderThan: Duration.zero), 1);
      expect(filesOnDisk(), ['a.onf']);
    });

    test('a crash before the rename of a new file creates nothing', () async {
      final crashing = LocalFolderStorage(
        dir.path,
        testHook: (stage, path) {
          if (stage == LocalWriteStage.beforeRename) {
            throw const SimulatedCrash();
          }
        },
      );
      await expectLater(
        crashing.write(p('new.onf'), b('x')),
        throwsA(isA<SimulatedCrash>()),
      );
      expect(await s.stat(p('new.onf')), isNull);
      expect(await s.list(StoragePath.root), isEmpty);
    });

    test('a failed write cleans up its temporary file', () async {
      await s.write(p('a.onf'), b('old'));
      await expectLater(
        s.write(p('a.onf'), b('new')),
        throwsA(isA<AlreadyExists>()),
      );
      final failing = LocalFolderStorage(
        dir.path,
        testHook: (stage, path) {
          if (stage == LocalWriteStage.beforeRename) {
            throw const Unavailable('disk gone');
          }
        },
      );
      await expectLater(
        failing.write(p('a.onf'), b('new'), overwrite: true),
        throwsA(isA<Unavailable>()),
      );
      expect(filesOnDisk(), ['a.onf']);
      expect(text((await s.read(p('a.onf'))).bytes), 'old');
    });

    test('stale cleanup keeps young temporary files and other files', () async {
      await s.write(p('keep.onf'), b('x'));
      File('${dir.path}/.x.abc.inkflux-tmp').writeAsStringSync('half');
      expect(await s.cleanStaleTemporaryFiles(), 0);
      expect(await s.cleanStaleTemporaryFiles(olderThan: Duration.zero), 1);
      expect(filesOnDisk(), ['keep.onf']);
    });

    test(
      'writeFileAtomically replaces a file and leaves nothing behind',
      () async {
        final path = '${dir.path}/settings.json';
        await writeFileAtomically(path, b('one'));
        await writeFileAtomically(path, b('two'));
        expect(File(path).readAsStringSync(), 'two');
        expect(filesOnDisk(), ['settings.json']);
        await expectLater(
          writeFileAtomically('${dir.path}/missing/x.json', b('x')),
          throwsA(isA<FileSystemException>()),
        );
      },
    );

    test('large files are written completely', () async {
      final big = Uint8List(5 * 1024 * 1024)..fillRange(0, 5 * 1024 * 1024, 9);
      await s.write(p('big.onf'), big);
      expect((await s.read(p('big.onf'))).bytes, big);
    });
  });

  group('changes by other programs', () {
    test('an external edit changes the token and stales a write', () async {
      final t = await s.write(p('a.onf'), b('mine'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      File('${dir.path}/a.onf').writeAsStringSync('theirs, longer');
      final r = await s.read(p('a.onf'));
      expect(text(r.bytes), 'theirs, longer');
      expect(r.version, isNot(t));
      await expectLater(
        s.write(p('a.onf'), b('x'), expected: t),
        throwsA(isA<StorageConflict>()),
      );
      expect(text((await s.read(p('a.onf'))).bytes), 'theirs, longer');
    });

    test(
      'a file made by another program is listed with kind and size',
      () async {
        File('${dir.path}/Ext.onf').writeAsBytesSync([1, 2, 3]);
        File('${dir.path}/doc.pdf').writeAsBytesSync([1]);
        Directory('${dir.path}/Folder').createSync();
        final entries = {
          for (final e in await s.list(StoragePath.root)) e.name: e,
        };
        expect(entries['Ext.onf']!.kind, EntryKind.note);
        expect(entries['Ext.onf']!.size, 3);
        expect(entries['doc.pdf']!.kind, EntryKind.pdf);
        expect(entries['Folder']!.isFolder, isTrue);
      },
    );

    test('equal token for an untouched file', () async {
      final t = await s.write(p('a.onf'), b('x'));
      expect((await s.stat(p('a.onf')))!.version, t);
      expect((await s.read(p('a.onf'))).version, t);
    });

    test(
      'the documented weakness: a same-size edit that keeps the time',
      () async {
        final t = await s.write(p('a.onf'), b('aaaa'));
        final file = File('${dir.path}/a.onf');
        final mtime = file.lastModifiedSync();
        file.writeAsStringSync('bbbb'); // same size
        file.setLastModifiedSync(mtime); // and the old time, like rsync -t
        // The token cannot tell: this is the known limit of the scheme.
        expect((await s.read(p('a.onf'))).version, t);
        expect(text((await s.read(p('a.onf'))).bytes), 'bbbb');
      },
    );

    test('a changed size is always noticed', () async {
      final t = await s.write(p('a.onf'), b('aaaa'));
      final file = File('${dir.path}/a.onf');
      final mtime = file.lastModifiedSync();
      file.writeAsStringSync('bbbbb');
      file.setLastModifiedSync(mtime);
      expect((await s.read(p('a.onf'))).version, isNot(t));
    });
  });

  group('paths cannot leave the root', () {
    test('a link to a folder outside is refused and not listed', () async {
      File('${outside.path}/secret.txt').writeAsStringSync('secret');
      Link('${dir.path}/evil').createSync(outside.path);
      await s.write(p('ok.onf'), b('x'));
      expect((await s.list(StoragePath.root)).map((e) => e.name), ['ok.onf']);
      await expectLater(s.list(p('evil')), throwsA(isA<PermissionDenied>()));
      await expectLater(
        s.read(p('evil/secret.txt')),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        s.stat(p('evil/secret.txt')),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        s.write(p('evil/new.onf'), b('x')),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        s.move(p('ok.onf'), p('evil/ok.onf')),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        s.deleteFile(p('evil/secret.txt')),
        throwsA(isA<PermissionDenied>()),
      );
      expect(File('${outside.path}/secret.txt').readAsStringSync(), 'secret');
      expect(File('${outside.path}/new.onf').existsSync(), isFalse);
    });

    test('a link to a file outside is refused', () async {
      File('${outside.path}/secret.txt').writeAsStringSync('secret');
      Link('${dir.path}/link.txt').createSync('${outside.path}/secret.txt');
      await expectLater(
        s.read(p('link.txt')),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        s.write(p('link.txt'), b('x'), overwrite: true),
        throwsA(isA<PermissionDenied>()),
      );
      expect(File('${outside.path}/secret.txt').readAsStringSync(), 'secret');
    });

    test('a link inside the root works', () async {
      await s.createFolder(p('real'));
      await s.write(p('real/a.onf'), b('x'));
      Link('${dir.path}/alias').createSync('${dir.path}/real');
      expect(text((await s.read(p('alias/a.onf'))).bytes), 'x');
    });

    test('.. cannot be expressed at all', () {
      expect(() => StoragePath.parse('../x'), throwsA(isA<InvalidPath>()));
      expect(() => StoragePath.parse('a/../../x'), throwsA(isA<InvalidPath>()));
    });

    test('a missing root is NotFound', () {
      expect(
        () => LocalFolderStorage('${dir.path}/does-not-exist'),
        throwsA(isA<NotFound>()),
      );
    });
  });

  group('errors', () {
    test('a read-only folder gives PermissionDenied', () async {
      if (Platform.isWindows ||
          (await Process.run('id', ['-u'])).stdout.toString().trim() == '0') {
        markTestSkipped('permissions are not enforced here');
        return;
      }
      await s.createFolder(p('ro'));
      Process.runSync('chmod', ['555', '${dir.path}/ro']);
      addTearDown(() => Process.runSync('chmod', ['755', '${dir.path}/ro']));
      await expectLater(
        s.write(p('ro/a.onf'), b('x')),
        throwsA(isA<PermissionDenied>()),
      );
      await expectLater(
        s.createFolder(p('ro/sub')),
        throwsA(isA<PermissionDenied>()),
      );
    });

    test('a name that is a folder on disk and a file in the call', () async {
      await s.createFolder(p('d'));
      await expectLater(s.read(p('d')), throwsA(isA<InvalidPath>()));
    });
  });

  group('names', () {
    test('case-only rename keeps the content', () async {
      await s.write(p('note.onf'), b('x'));
      await s.move(p('note.onf'), p('Note.onf'));
      expect(filesOnDisk(), ['Note.onf']);
    });

    test('Unicode names round trip', () async {
      await s.write(p('Übung – 日本.onf'), b('x'));
      expect(filesOnDisk(), ['Übung – 日本.onf']);
    });

    test('hidden files are listed, temporary files are not', () async {
      File('${dir.path}/.hidden').writeAsStringSync('x');
      File('${dir.path}/.a.onf.zz.inkflux-tmp').writeAsStringSync('x');
      expect((await s.list(StoragePath.root)).map((e) => e.name), ['.hidden']);
    });
  });

  group('watch', () {
    test(
      'an external folder with content is reported with its content',
      () async {
        final events = <StorageChange>[];
        final sub = s.watch(StoragePath.root).listen(events.add);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        Directory('${dir.path}/ext/sub').createSync(recursive: true);
        File('${dir.path}/ext/sub/a.onf').writeAsBytesSync([1]);
        File('${dir.path}/ext/b.onf').writeAsBytesSync([1]);
        final end = DateTime.now().add(const Duration(seconds: 5));
        while (events.where((e) => e.kind == ChangeKind.created).length < 4 &&
            DateTime.now().isBefore(end)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await sub.cancel();
        expect(events.map((e) => e.path.value).toSet(), {
          'ext',
          'ext/sub',
          'ext/sub/a.onf',
          'ext/b.onf',
        });
        expect(events.every((e) => e.isExternal), isTrue);
        // A folder comes before its content.
        final names = events.map((e) => e.path.value).toList();
        expect(names.indexOf('ext'), lessThan(names.indexOf('ext/b.onf')));
      },
    );

    test(
      'rapid writes are debounced into one modified event per file',
      () async {
        await s.write(p('a.onf'), b('0'));
        final events = <StorageChange>[];
        final sub = s.watch(StoragePath.root).listen(events.add);
        await Future<void>.delayed(const Duration(milliseconds: 150));
        for (var i = 1; i <= 8; i++) {
          File('${dir.path}/a.onf').writeAsStringSync('v' * (i + 1));
        }
        await Future<void>.delayed(const Duration(milliseconds: 600));
        await sub.cancel();
        expect(events, hasLength(1));
        expect(events.single.kind, ChangeKind.modified);
      },
    );

    test('a folder that appears later is watched too', () async {
      final events = <StorageChange>[];
      final sub = s.watch(StoragePath.root).listen(events.add);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await s.createFolder(p('later'));
      await Future<void>.delayed(const Duration(milliseconds: 400));
      File('${dir.path}/later/x.onf').writeAsBytesSync([1]);
      final end = DateTime.now().add(const Duration(seconds: 5));
      while (!events.any((e) => e.path.value == 'later/x.onf') &&
          DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      await sub.cancel();
      expect(events.any((e) => e.path.value == 'later/x.onf'), isTrue);
    });

    test('watching a missing folder is a NotFound error', () async {
      await expectLater(s.watch(p('nope')), emitsError(isA<NotFound>()));
    });

    test('close stops all watchers', () async {
      final done = Completer<void>();
      s.watch(StoragePath.root).listen((_) {}, onDone: done.complete);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await s.close();
      await done.future.timeout(const Duration(seconds: 2));
    });
  });
}
