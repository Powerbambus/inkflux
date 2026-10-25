// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/exchange/file_exchange.dart';
import 'package:inkflux/library/library_controller.dart';
import 'package:inkflux/settings/app_settings.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../library/helpers.dart';

/// A ZIP file with no entries (only the end-of-central-directory record).
Uint8List emptyZip() =>
    Uint8List.fromList([0x50, 0x4B, 0x05, 0x06, ...List.filled(18, 0)]);

Future<void> openMenuOf(WidgetTester tester, String path) async {
  final card = find.byKey(ValueKey(p(path)));
  await tester.tap(
    find.descendant(of: card, matching: find.byTooltip('More actions')),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('importFileName', () {
    test('strips the extension and makes the name safe', () {
      expect(importFileName('Lecture.onf'), 'Lecture.onf');
      expect(importFileName('Lecture.ONF'), 'Lecture.onf');
      expect(importFileName('Lecture'), 'Lecture.onf');
      expect(importFileName('a/b/Lecture.onf'), 'Lecture.onf');
      expect(importFileName(r'C:\dir\Lecture.onf'), 'Lecture.onf');
      expect(importFileName('What?.onf'), 'What_.onf');
      expect(importFileName('Übung 1.onf'), 'Übung 1.onf');
      expect(importFileName('.onf'), 'Untitled note.onf');
      expect(importFileName('CON.onf'), 'CON_.onf');
      expect(importFileName('x.v2.onf'), 'x.v2.onf');
      // Another app saved the copy as .bin (Android does for unknown types).
      expect(importFileName('ExportTest.bin'), 'ExportTest.onf');
      expect(importFileName('Note.onf.bin'), 'Note.onf');
      expect(importFileName('Note.ZIP'), 'Note.onf');
      expect(importFileName('data.txt'), 'data.txt.onf');
    });
  });

  group('validateImport', () {
    late LibraryController library;
    setUp(() {
      final settings = SettingsController(
        MemorySettingsStore(),
        configuredSettings,
      );
      library = LibraryController(storage: newStorage(), settings: settings);
    });
    tearDown(() => library.dispose());

    test('accepts readable ONF containers', () {
      for (final name in [
        'synthetic-minimal.onf',
        'synthetic-vectors.onf',
        'synthetic-images.onf',
        // A damaged page is a placeholder when opened, not a refusal.
        'synthetic-faulty-pages.onf',
        // A newer version is confirmed when the note is opened.
        'synthetic-newer-major.onf',
      ]) {
        expect(
          library.validateImport(corpus(name)).pageCount,
          greaterThan(0),
          reason: name,
        );
      }
    });

    test('refuses what is not an ONF container, with the spec section', () {
      final cases = {
        'garbage': Uint8List.fromList(List.filled(100, 7)),
        'empty': Uint8List(0),
        'truncated': corpus('synthetic-minimal.onf').sublist(0, 200),
        'a zip without manifest': emptyZip(),
        'a PNG': Uint8List.fromList([
          0x89,
          0x50,
          0x4E,
          0x47,
          0x0D,
          0x0A,
          0x1A,
          0x0A,
          0,
          0,
          0,
          0,
        ]),
      };
      cases.forEach((why, bytes) {
        try {
          library.validateImport(bytes);
          fail('$why was accepted');
        } on ImportInvalid catch (e) {
          expect(e.section, isNotEmpty, reason: why);
          expect(e.message, isNotEmpty, reason: why);
        }
      });
    });

    test('the manifest rule names its section', () {
      try {
        library.validateImport(emptyZip());
        fail('accepted');
      } on ImportInvalid catch (e) {
        expect(e.section, '6.1');
      }
    });
  });

  group('importNote', () {
    late MemoryStorage storage;
    late LibraryController library;
    setUp(() async {
      storage = newStorage();
      final settings = SettingsController(
        MemorySettingsStore(),
        configuredSettings,
      );
      library = LibraryController(storage: storage, settings: settings);
      await library.start();
    });
    tearDown(() => library.dispose());

    test('copies the file byte for byte', () async {
      final bytes = corpus('synthetic-vectors.onf');
      final path = await library.importNote(bytes, 'Vektoren.onf');
      expect((await storage.read(path)).bytes, bytes);
    });

    test(
      'a taken name fails and nothing is replaced, case-insensitively',
      () async {
        await addNote(storage, 'Mein.onf');
        final before = (await storage.read(p('Mein.onf'))).version;
        await expectLater(
          library.importNote(corpus('synthetic-minimal.onf'), 'MEIN.onf'),
          throwsA(isA<AlreadyExists>()),
        );
        expect((await storage.read(p('Mein.onf'))).version, before);
      },
    );

    test('a folder with that name counts as taken', () async {
      await storage.createFolder(p('Ordner.onf'));
      await expectLater(
        library.importNote(corpus('synthetic-minimal.onf'), 'Ordner.onf'),
        throwsA(isA<AlreadyExists>()),
      );
    });

    test('goes into the given folder', () async {
      await storage.createFolder(p('F'));
      final path = await library.importNote(
        corpus('synthetic-minimal.onf'),
        'x.onf',
        folder: p('F'),
      );
      expect(path, p('F/x.onf'));
    });
  });

  group('import flow', () {
    late MemoryStorage storage;
    late FakeFileExchange exchange;
    setUp(() async {
      storage = newStorage();
      exchange = FakeFileExchange();
      await addNote(storage, 'Mein.onf');
    });

    Future<void> tapImport(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(OutlinedButton, 'Import note'));
      await tester.pumpAndSettle();
    }

    testWidgets('imports a valid note and says so', (tester) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.nextPick = pickOf(
        'Vektoren.onf',
        corpus('synthetic-vectors.onf'),
      );
      await tapImport(tester);
      expect(await storage.stat(p('Vektoren.onf')), isNotNull);
      expect(find.text('Vektoren'), findsOneWidget);
      expect(find.text('Imported “Vektoren”.'), findsOneWidget);
    });

    testWidgets('cancelling the file dialog does nothing', (tester) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      await tapImport(tester);
      expect((await storage.list(StoragePath.root)).length, 1);
    });

    testWidgets('a file that is not an ONF file is refused with a message', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.nextPick = pickOf(
        'photo.onf',
        Uint8List.fromList(List.filled(80, 9)),
      );
      await tapImport(tester);
      expect(find.text('This file cannot be imported'), findsOneWidget);
      expect(
        find.textContaining('not a readable ONF file (spec section'),
        findsOneWidget,
      );
      expect((await storage.list(StoragePath.root)).length, 1);
    });

    testWidgets('a file that cannot be read is reported', (tester) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.nextPick = PickedNote(
        name: 'x.onf',
        read: () async => throw const FileSystemException('gone'),
      );
      await tapImport(tester);
      expect(find.text('The file could not be read.'), findsOneWidget);
    });

    testWidgets('a failing file dialog is reported, not thrown', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.pickError = PlatformException(code: 'x');
      await tapImport(tester);
      expect(find.text('The file could not be read.'), findsOneWidget);
    });

    testWidgets('a taken name asks for another one; nothing is replaced', (
      tester,
    ) async {
      final before = (await storage.read(p('Mein.onf'))).version;
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.nextPick = pickOf('mein.onf', corpus('synthetic-vectors.onf'));
      await tapImport(tester);
      expect(find.text('A note called “mein” already exists'), findsOneWidget);
      // The suggestion is the next free name.
      expect(find.widgetWithText(TextField, 'mein 2'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Import'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('mein 2.onf')), isNotNull);
      expect((await storage.read(p('Mein.onf'))).version, before);
    });

    testWidgets('cancelling the question imports nothing', (tester) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.nextPick = pickOf('Mein.onf', corpus('synthetic-vectors.onf'));
      await tapImport(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect((await storage.list(StoragePath.root)).length, 1);
    });

    testWidgets('typing a name that is taken too asks again', (tester) async {
      await addNote(storage, 'Zwei.onf');
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.nextPick = pickOf('Mein.onf', corpus('synthetic-vectors.onf'));
      await tapImport(tester);
      await tester.enterText(find.byType(TextField), 'ZWEI');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Import'));
      await tester.pumpAndSettle();
      expect(find.text('A note called “ZWEI” already exists'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Drei');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Import'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Drei.onf')), isNotNull);
    });

    testWidgets('the import goes into the folder that is open', (tester) async {
      await storage.createFolder(p('Uni'));
      await pumpApp(tester, storage: storage, exchange: exchange);
      await tester.tap(find.byKey(ValueKey(p('Uni'))));
      await tester.pumpAndSettle();
      exchange.nextPick = pickOf('x.onf', corpus('synthetic-minimal.onf'));
      await tapImport(tester);
      expect(await storage.stat(p('Uni/x.onf')), isNotNull);
    });

    testWidgets('a full disk is a message', (tester) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      storage.simulateDiskFull();
      exchange.nextPick = pickOf('x.onf', corpus('synthetic-minimal.onf'));
      await tapImport(tester);
      expect(find.textContaining('not enough space'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('on a phone the import button is in the header', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage, exchange: exchange, size: phone);
      exchange.nextPick = pickOf('x.onf', corpus('synthetic-minimal.onf'));
      await tester.tap(find.byTooltip('Import note'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('x.onf')), isNotNull);
    });

    testWidgets('German', (tester) async {
      await pumpApp(
        tester,
        storage: storage,
        exchange: exchange,
        locale: const Locale('de'),
      );
      exchange.nextPick = pickOf('x.onf', corpus('synthetic-minimal.onf'));
      await tester.tap(
        find.widgetWithText(OutlinedButton, 'Notiz importieren'),
      );
      await tester.pumpAndSettle();
      expect(find.text('„x“ importiert.'), findsOneWidget);
    });
  });

  group('export flow', () {
    late MemoryStorage storage;
    late FakeFileExchange exchange;
    setUp(() async {
      storage = newStorage();
      exchange = FakeFileExchange();
      await storage.write(p('Notiz.onf'), corpus('synthetic-vectors.onf'));
      await storage.write(p('Skript.pdf'), noteBytes('x'));
    });

    testWidgets('exports the bytes of the note under its file name', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openMenuOf(tester, 'Notiz.onf');
      await tester.tap(find.text('Export a copy'));
      await tester.pumpAndSettle();
      expect(exchange.saved, hasLength(1));
      expect(exchange.saved.single.$1, 'Notiz.onf');
      expect(exchange.saved.single.$2, corpus('synthetic-vectors.onf'));
      expect(find.text('Copy saved.'), findsOneWidget);
      // The note itself is untouched.
      expect(await storage.stat(p('Notiz.onf')), isNotNull);
    });

    testWidgets('cancelling the save dialog says nothing', (tester) async {
      exchange.outcome = ExportOutcome.cancelled;
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openMenuOf(tester, 'Notiz.onf');
      await tester.tap(find.text('Export a copy'));
      await tester.pumpAndSettle();
      expect(find.text('Copy saved.'), findsNothing);
      expect(find.text('That did not work'), findsNothing);
    });

    testWidgets('the share sheet gives no "saved" message', (tester) async {
      exchange.outcome = ExportOutcome.shared;
      exchange.shareSheet = true;
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openMenuOf(tester, 'Notiz.onf');
      await tester.tap(find.text('Export a copy'));
      await tester.pumpAndSettle();
      expect(exchange.saved, hasLength(1));
      expect(find.text('Copy saved.'), findsNothing);
    });

    testWidgets('a failing export is a message', (tester) async {
      exchange.saveError = const FileSystemException('disk full');
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openMenuOf(tester, 'Notiz.onf');
      await tester.tap(find.text('Export a copy'));
      await tester.pumpAndSettle();
      expect(find.text('The copy could not be saved.'), findsOneWidget);
    });

    testWidgets('a storage failure while reading is a message', (tester) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      storage.failWith(const Unavailable(), on: {StorageOperation.read});
      await openMenuOf(tester, 'Notiz.onf');
      await tester.tap(find.text('Export a copy'));
      await tester.pumpAndSettle();
      expect(find.textContaining('not available right now'), findsOneWidget);
      expect(exchange.saved, isEmpty);
    });

    testWidgets('exports a note as a PDF file with its name', (tester) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openMenuOf(tester, 'Notiz.onf');
      await tester.tap(find.text('Export as PDF'));
      // The pictures of the export are made outside of the fake clock, the
      // pause between pages is on it.
      for (var i = 0; i < 20 && exchange.saved.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(exchange.saved, hasLength(1));
      expect(exchange.saved.single.$1, 'Notiz.pdf');
      expect(String.fromCharCodes(exchange.saved.single.$2.take(5)), '%PDF-');
      expect(find.text('Copy saved.'), findsOneWidget);
      expect(find.byKey(const Key('export-pdf-progress')), findsNothing);
      // The note itself is untouched.
      expect(await storage.stat(p('Notiz.onf')), isNotNull);
    });

    testWidgets('a note that cannot be read is no PDF', (tester) async {
      await storage.write(
        p('Kaputt.onf'),
        Uint8List.fromList(List.filled(100, 7)),
      );
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openMenuOf(tester, 'Kaputt.onf');
      await tester.tap(find.text('Export as PDF'));
      await tester.pumpAndSettle();
      expect(find.text('The PDF could not be created.'), findsOneWidget);
      expect(exchange.saved, isEmpty);
    });

    testWidgets('PDF files have no export entry', (tester) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openMenuOf(tester, 'Skript.pdf');
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Export a copy'), findsNothing);
      expect(find.text('Export as PDF'), findsNothing);
    });

    testWidgets('export, delete, import again, open', (tester) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openMenuOf(tester, 'Notiz.onf');
      await tester.tap(find.text('Export a copy'));
      await tester.pumpAndSettle();

      await openMenuOf(tester, 'Notiz.onf');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Notiz.onf')), isNull);

      final (name, bytes) = exchange.saved.single;
      exchange.nextPick = pickOf(name, bytes);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Import note'));
      await tester.pumpAndSettle();
      expect((await storage.read(p('Notiz.onf'))).bytes, bytes);

      await tester.tap(find.text('Notiz'));
      await tester.pumpAndSettle();
      expect(
        find.text('1 / 2'),
        findsOneWidget,
      ); // synthetic-vectors has 2 pages
    });
  });

  group('open with (files from other apps)', () {
    late MemoryStorage storage;
    late FakeFileExchange exchange;
    setUp(() async {
      storage = newStorage();
      exchange = FakeFileExchange();
    });

    IncomingNote incoming(String name, Uint8List bytes) =>
        IncomingNote(name: name, read: () async => bytes);

    testWidgets('a file that started the app is imported and opened', (
      tester,
    ) async {
      exchange.initial = incoming(
        'Vorlesung.onf',
        corpus('synthetic-minimal.onf'),
      );
      await pumpApp(tester, storage: storage, exchange: exchange);
      expect(await storage.stat(p('Vorlesung.onf')), isNotNull);
      expect(find.text('1 / 1'), findsOneWidget);
    });

    testWidgets('a file that arrives while the app runs', (tester) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.controller.add(
        incoming('Neu.onf', corpus('synthetic-vectors.onf')),
      );
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Neu.onf')), isNotNull);
      expect(find.text('1 / 2'), findsOneWidget);
    });

    testWidgets('the collision rule applies: it asks, then opens the copy', (
      tester,
    ) async {
      await addNote(storage, 'Neu.onf');
      final before = (await storage.read(p('Neu.onf'))).version;
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.controller.add(
        incoming('Neu.onf', corpus('synthetic-vectors.onf')),
      );
      await tester.pumpAndSettle();
      expect(find.text('A note called “Neu” already exists'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Import'));
      await tester.pumpAndSettle();
      expect((await storage.read(p('Neu.onf'))).version, before);
      expect(await storage.stat(p('Neu 2.onf')), isNotNull);
      expect(find.text('1 / 2'), findsOneWidget);
    });

    testWidgets('declining the question opens nothing', (tester) async {
      await addNote(storage, 'Neu.onf');
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.controller.add(
        incoming('Neu.onf', corpus('synthetic-vectors.onf')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(Scaffold), findsWidgets);
      expect(find.text('1 / 2'), findsNothing);
      expect(await storage.stat(p('Neu 2.onf')), isNull);
    });

    testWidgets('a file that is not an ONF file is refused', (tester) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.controller.add(
        incoming('x.onf', Uint8List.fromList(List.filled(60, 1))),
      );
      await tester.pumpAndSettle();
      expect(find.text('This file cannot be imported'), findsOneWidget);
      expect(await storage.list(StoragePath.root), isEmpty);
    });

    testWidgets(
      'a file that arrives during the first-run choice waits for the library',
      (tester) async {
        exchange.initial = incoming(
          'Wartet.onf',
          corpus('synthetic-minimal.onf'),
        );
        final store = await pumpApp(
          tester,
          storage: storage,
          exchange: exchange,
          settings: const AppSettings(),
        );
        expect(await storage.list(StoragePath.root), isEmpty);
        await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
        await tester.pumpAndSettle();
        expect(store.settings.isConfigured, isTrue);
        expect(await storage.stat(p('Wartet.onf')), isNotNull);
        expect(find.text('1 / 1'), findsOneWidget);
      },
    );

    testWidgets('a file that cannot be read is reported', (tester) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.controller.add(
        IncomingNote(
          name: 'x.onf',
          read: () async => throw const FileSystemException('gone'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('The file could not be read.'), findsOneWidget);
    });
  });

  group('wording on Android', () {
    testWidgets('first run says the notes are stored inside the app', (
      tester,
    ) async {
      await pumpApp(
        tester,
        storage: newStorage(),
        settings: const AppSettings(),
        folders: FakeFolderService(canChoose: false, insideApp: true),
        size: phone,
      );
      expect(find.textContaining('stored inside the app'), findsOneWidget);
      expect(
        find.textContaining('uninstall InkFlux or clear its data'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Export a note to keep a copy'),
        findsOneWidget,
      );
    });

    testWidgets('settings say it again and that export creates a copy', (
      tester,
    ) async {
      await pumpApp(
        tester,
        storage: newStorage(),
        folders: FakeFolderService(canChoose: false, insideApp: true),
      );
      await tester.tap(find.byTooltip('Settings').first);
      await tester.pumpAndSettle();
      expect(find.textContaining('stored inside the app'), findsWidgets);
      expect(
        find.textContaining('Exporting a note creates a copy outside the app'),
        findsOneWidget,
      );
      expect(find.text('Change folder'), findsNothing);
    });

    testWidgets('elsewhere the wording does not claim that', (tester) async {
      await pumpApp(
        tester,
        storage: newStorage(),
        settings: const AppSettings(),
      );
      expect(find.textContaining('stored inside the app'), findsNothing);
      expect(find.textContaining('Nothing leaves this device'), findsOneWidget);
    });

    testWidgets('German', (tester) async {
      await pumpApp(
        tester,
        storage: newStorage(),
        settings: const AppSettings(),
        folders: FakeFolderService(canChoose: false, insideApp: true),
        locale: const Locale('de'),
        size: phone,
      );
      expect(
        find.textContaining('in der App auf diesem Gerät gespeichert'),
        findsOneWidget,
      );
      expect(find.textContaining('deinstallierst'), findsOneWidget);
    });
  });
}
