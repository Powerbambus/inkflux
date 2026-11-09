// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/library/library_controller.dart';
import 'package:inkflux/library/new_note.dart';
import 'package:inkflux/settings/app_settings.dart';
import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:onf_format/onf_format.dart';
import 'package:inkflux_storage/local.dart';

import 'helpers.dart';

void main() {
  late ManualClock clock;
  late MemoryStorage storage;
  late MemorySettingsStore store;
  late SettingsController settings;
  late LibraryController library;

  setUp(() async {
    clock = ManualClock(testNow);
    storage = MemoryStorage(clock: clock.call);
    store = MemorySettingsStore(configuredSettings);
    settings = SettingsController(store, configuredSettings);
    library = LibraryController(
      storage: storage,
      settings: settings,
      now: () => testNow,
    );
  });
  tearDown(() async {
    library.dispose();
    await storage.close();
  });

  group('last folder', () {
    LibraryController fresh() => LibraryController(
      storage: storage,
      settings: settings,
      now: () => testNow,
    );

    test(
      'the open folder is saved and the next start comes back to it',
      () async {
        await storage.createFolder(p('a'));
        await storage.createFolder(p('a/b'));
        await library.start();
        expect(library.folder.isRoot, isTrue);
        await library.openFolder(p('a/b'));
        await Future<void>.delayed(Duration.zero);
        expect(settings.value.lastFolder, 'a/b');
        expect(store.settings.lastFolder, 'a/b');
        final again = fresh();
        addTearDown(again.dispose);
        await again.start();
        expect(again.folder, p('a/b'));
      },
    );

    test('a folder that is gone starts at the root', () async {
      await settings.update((s) => s.copyWith(lastFolder: 'gone/away'));
      await library.start();
      expect(library.folder.isRoot, isTrue);
      expect(library.error, isNull);
    });

    test('a damaged path starts at the root', () async {
      await settings.update((s) => s.copyWith(lastFolder: '../x//y'));
      await library.start();
      expect(library.folder.isRoot, isTrue);
    });
  });

  test(
    'notes are sorted by modified time, newest first; folders by name',
    () async {
      await storage.createFolder(p('b'));
      await storage.createFolder(p('A'));
      clock.set(testNow.subtract(const Duration(days: 3)));
      await addNote(storage, 'old.onf');
      clock.set(testNow);
      await addNote(storage, 'new.onf');
      clock.set(testNow.subtract(const Duration(days: 1)));
      await addNote(storage, 'mid.onf');
      await library.start();
      expect(library.files.map((e) => e.name), [
        'new.onf',
        'mid.onf',
        'old.onf',
      ]);
      expect(library.folders.map((e) => e.name), ['A', 'b']);
      library.setSort(SortMode.name);
      expect(library.files.map((e) => e.name), [
        'mid.onf',
        'new.onf',
        'old.onf',
      ]);
    },
  );

  test(
    'hidden entries, other files and optionally PDFs are left out',
    () async {
      await addNote(storage, 'n.onf');
      await addNote(storage, '.secret.onf');
      await storage.createFolder(p('.git'));
      await storage.write(p('a.pdf'), noteBytes('x'));
      await storage.write(p('b.txt'), noteBytes('x'));
      await library.start();
      expect(
        library.files.map((e) => e.name),
        unorderedEquals(['n.onf', 'a.pdf']),
      );
      expect(library.folders, isEmpty);
      await settings.update((s) => s.copyWith(showPdfs: false));
      expect(library.files.map((e) => e.name), ['n.onf']);
    },
  );

  test('displayName drops .onf from notes only', () async {
    await addNote(storage, 'Mein.onf');
    await storage.write(p('x.pdf'), noteBytes('x'));
    await library.start();
    final names = {for (final e in library.files) e.name: displayName(e)};
    expect(names, {'Mein.onf': 'Mein', 'x.pdf': 'x.pdf'});
  });

  test('rename keeps the extension, sanitises, and does not replace', () async {
    await addNote(storage, 'a.onf');
    await addNote(storage, 'b.onf');
    await library.start();
    final a = library.files.firstWhere((e) => e.name == 'a.onf');
    expect(await library.rename(a, 'What/Why?'), p('What_Why_.onf'));
    final b = library.files.firstWhere((e) => e.name == 'b.onf');
    await expectLater(
      library.rename(b, 'WHAT_WHY_'),
      throwsA(isA<AlreadyExists>()),
    );
    expect(await storage.stat(p('b.onf')), isNotNull);
  });

  test('a rename that only changes the case works', () async {
    await addNote(storage, 'note.onf');
    await library.start();
    final n = library.files.single;
    await library.rename(n, 'Note');
    expect(library.files.single.name, 'Note.onf');
  });

  test('canMove: not to the same folder, not into itself', () async {
    await storage.createFolder(p('a'));
    await storage.createFolder(p('a/b'));
    await addNote(storage, 'n.onf');
    await library.start();
    final a = library.folders.single;
    final n = library.files.single;
    expect(library.canMove(n, p('a')), isTrue);
    expect(library.canMove(n, StoragePath.root), isFalse);
    expect(library.canMove(a, p('a/b')), isFalse);
    expect(library.canMove(a, p('a')), isFalse);
    expect(library.canMove(a, StoragePath.root), isFalse);
  });

  test('move and delete keep the paper color setting right', () async {
    await storage.createFolder(p('f'));
    await storage.createFolder(p('g'));
    await addNote(storage, 'f/n.onf');
    await settings.update(
      (s) => s.copyWith(
        paperColors: {
          'f/n.onf': PaperColorMode.dark,
          'other.onf': PaperColorMode.light,
        },
      ),
    );
    await library.start();
    final f = library.folders.firstWhere((e) => e.name == 'f');
    await library.move(f, p('g'));
    expect(settings.value.paperColors, {
      'g/f/n.onf': PaperColorMode.dark,
      'other.onf': PaperColorMode.light,
    });
    final g = library.folders.single;
    await library.delete(g);
    expect(settings.value.paperColors, {'other.onf': PaperColorMode.light});
    expect(await storage.stat(p('g')), isNull);
  });

  test('createNote makes a free name and a valid file', () async {
    await library.start();
    for (var i = 0; i < 3; i++) {
      await library.createNote(
        title: 'Untitled note',
        paper: Paper.ruled,
        size: PaperSize.a5,
        landscape: false,
        paperColor: PaperColorMode.auto,
        folder: StoragePath.root,
      );
    }
    expect(
      library.files.map((e) => e.name),
      unorderedEquals([
        'Untitled note.onf',
        'Untitled note 2.onf',
        'Untitled note 3.onf',
      ]),
    );
    expect(settings.value.paperColors, isEmpty);
  });

  test('createNote with an empty title uses the default name', () async {
    await library.start();
    final path = await library.createNote(
      title: '   ',
      paper: Paper.blank,
      size: PaperSize.a4,
      landscape: false,
      paperColor: PaperColorMode.auto,
      folder: StoragePath.root,
    );
    expect(path.name, 'Untitled note.onf');
  });

  test('summaries are cached and damaged notes have none', () async {
    await addNote(storage, 'ok.onf');
    await storage.write(p('bad.onf'), noteBytes('x').sublist(0, 30));
    await library.start();
    final ok = library.files.firstWhere((e) => e.name == 'ok.onf');
    final bad = library.files.firstWhere((e) => e.name == 'bad.onf');
    final s1 = library.summaryOf(ok);
    expect(identical(s1, library.summaryOf(ok)), isTrue);
    expect((await s1)!.pageCount, 1);
    expect(await library.summaryOf(bad), isNull);
  });

  test('watching refreshes the view; turning it off stops that', () async {
    await library.start();
    storage.externalWrite(p('x.onf'), noteBytes('x'));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(library.files.map((e) => e.name), ['x.onf']);
    await settings.update((s) => s.copyWith(watchFolder: false));
    storage.externalWrite(p('y.onf'), noteBytes('y'));
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(library.files.map((e) => e.name), ['x.onf']);
    await library.refresh();
    expect(library.files, hasLength(2));
  });

  test('a failing load is an error state, not an exception', () async {
    storage.simulateOffline();
    await library.start();
    expect(library.error, isA<Offline>());
    expect(library.loading, isFalse);
    storage.clearFailures();
    await library.refresh();
    expect(library.error, isNull);
  });

  test('works on a real folder: create, rename, move, delete', () async {
    final dir = await Directory.systemTemp.createTemp('inkflux_library_');
    addTearDown(() => dir.delete(recursive: true));
    final local = LocalFolderStorage(dir.path);
    addTearDown(local.close);
    final real = LibraryController(
      storage: local,
      settings: settings,
      now: () => testNow,
    );
    addTearDown(real.dispose);
    await real.start();

    await real.createFolder('Uni');
    final note = await real.createNote(
      title: 'Test',
      paper: Paper.dots,
      size: PaperSize.a4,
      landscape: false,
      paperColor: PaperColorMode.dark,
      folder: StoragePath.root,
    );
    expect(File('${dir.path}/Test.onf').existsSync(), isTrue);
    expect(settings.value.paperColors, {'Test.onf': PaperColorMode.dark});

    final entry = real.files.single;
    await real.rename(entry, 'Umbenannt');
    expect(File('${dir.path}/Umbenannt.onf').existsSync(), isTrue);
    expect(File('${dir.path}/Test.onf').existsSync(), isFalse);

    await real.move(real.files.single, p('Uni'));
    expect(File('${dir.path}/Uni/Umbenannt.onf').existsSync(), isTrue);
    expect(settings.value.paperColors, {
      'Uni/Umbenannt.onf': PaperColorMode.dark,
    });
    expect(note.value, 'Test.onf');

    await real.delete(real.folders.single);
    expect(Directory('${dir.path}/Uni').existsSync(), isFalse);
    expect(settings.value.paperColors, isEmpty);
    // Nothing is left behind besides what the user made.
    expect(dir.listSync(), isEmpty);
  });

  test('a very long title is cut and still gives a valid note', () async {
    await library.start();
    final path = await library.createNote(
      title: 'ä' * 5000,
      paper: Paper.blank,
      size: PaperSize.a4,
      landscape: false,
      paperColor: PaperColorMode.auto,
      folder: StoragePath.root,
    );
    expect(path.name.length, lessThan(255));
    final doc = readOnf((await storage.read(path)).bytes);
    expect(doc.errors, isEmpty);
    expect(doc.document.title.runes.length, maxTitleCharacters);
  });
}
