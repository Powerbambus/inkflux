// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/editor_screen.dart';
import 'package:inkflux/library/new_note.dart';
import 'package:inkflux/settings/app_settings.dart';
import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:onf_format/onf_format.dart';

import 'helpers.dart';

/// The menu button of the card of [path] (cards are keyed by their path).
Future<void> openMenuOf(WidgetTester tester, String path) async {
  final card = find.byKey(ValueKey(p(path)));
  await tester.tap(
    find.descendant(of: card, matching: find.byTooltip('More actions')),
  );
  await tester.pumpAndSettle();
}

Future<void> openMenu(WidgetTester tester, String name) =>
    openMenuOf(tester, '$name.onf');

Future<void> openFolderMenu(WidgetTester tester, String name) =>
    openMenuOf(tester, name);

void main() {
  late MemoryStorage storage;
  setUp(() async {
    storage = newStorage();
    await storage.createFolder(p('Uni'));
    await storage.createFolder(p('Privat'));
    await addNote(storage, 'Einkaufsliste.onf');
    await addNote(storage, 'Uni/Vorlesung 12.onf');
    await storage.write(p('Skript.pdf'), noteBytes('x'));
    await storage.write(p('readme.txt'), noteBytes('x'));
    await storage.write(p('.hidden.onf'), noteBytes('x'));
  });

  group('listing', () {
    testWidgets('shows folders, notes and PDFs; leaves out other files', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      expect(find.text('Uni'), findsWidgets); // card and sidebar
      expect(find.text('Privat'), findsWidgets);
      expect(find.text('Einkaufsliste'), findsOneWidget); // no .onf
      expect(find.text('Skript.pdf'), findsOneWidget);
      expect(find.text('readme.txt'), findsNothing);
      expect(find.text('.hidden'), findsNothing);
      expect(find.text('1 note'), findsOneWidget);
      expect(find.text('no notes'), findsOneWidget);
    });

    testWidgets('a note shows its page count and date', (tester) async {
      await pumpApp(tester, storage: storage);
      expect(find.text('1 page · Today'), findsOneWidget);
      expect(find.text('PDF file · Today'), findsOneWidget);
      expect(find.text('PDF'), findsOneWidget); // the badge
    });

    testWidgets('opening a folder shows its content and the breadcrumb', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await tester.tap(find.widgetWithText(InkWell, 'Uni').first);
      await tester.pumpAndSettle();
      expect(find.text('Vorlesung 12'), findsOneWidget);
      expect(find.text('Einkaufsliste'), findsNothing);
      // Title and the way back.
      expect(find.text('On this device'), findsWidgets);
    });

    testWidgets('an empty folder says so', (tester) async {
      await pumpApp(tester, storage: storage);
      await tester.tap(find.widgetWithText(InkWell, 'Privat').first);
      await tester.pumpAndSettle();
      expect(find.text('Nothing here yet'), findsOneWidget);
    });

    testWidgets('PDF files can be hidden in the settings', (tester) async {
      await pumpApp(
        tester,
        storage: storage,
        settings: configuredSettings.copyWith(showPdfs: false),
      );
      expect(find.text('Skript.pdf'), findsNothing);
      expect(find.text('Einkaufsliste'), findsOneWidget);
    });

    testWidgets('tapping a PDF imports it; a file that is no PDF is refused', (
      tester,
    ) async {
      // `Skript.pdf` holds a note, not a PDF.
      await pumpApp(tester, storage: storage);
      await tester.tap(find.text('Skript.pdf'));
      await tester.pumpAndSettle();
      expect(find.text('Import PDF'), findsOneWidget);
      expect(find.text('This file is not a PDF.'), findsOneWidget);
    });

    testWidgets('a thumbnail of the note is shown', (tester) async {
      await storage.write(p('Mit Bild.onf'), corpus('synthetic-asset.onf'));
      await pumpApp(tester, storage: storage);
      expect(
        find.byWidgetPredicate((w) => w is Image && w.image is MemoryImage),
        findsOneWidget,
      );
    });

    testWidgets('German text and the dark theme', (tester) async {
      await pumpApp(
        tester,
        storage: storage,
        locale: const Locale('de'),
        themeMode: ThemeMode.dark,
      );
      expect(find.text('ORDNER'), findsOneWidget);
      expect(find.text('Neue Notiz'), findsOneWidget);
      expect(find.text('Einkaufsliste'), findsOneWidget);
      expect(find.text('1 Seite · Heute'), findsOneWidget);
    });
  });

  group('create note', () {
    testWidgets('creates a valid .onf with the chosen paper and opens it', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
      expect(find.text('A4 · 210 × 297 mm'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'Mein Test: Notiz?');
      await tester.pump();
      await tester.tap(find.text('Grid'));
      await tester.tap(find.text('Landscape'));
      await tester.pump();
      expect(find.textContaining('Mein Test_ Notiz_.onf'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();

      final read = await storage.read(p('Mein Test_ Notiz_.onf'));
      final result = readOnf(read.bytes);
      expect(result.issues, isEmpty);
      expect(result.document.title, 'Mein Test: Notiz?');
      final page = result.document.pages.single;
      expect(page.background.type, 'grid');
      expect((page.width, page.height), (29700, 21000)); // landscape A4
      // It is open in the viewer.
      expect(find.text('1 / 1'), findsOneWidget);
    });

    testWidgets('every paper and size gives a valid page', (tester) async {
      await pumpApp(tester, storage: storage);
      for (final (paper, type) in [
        (Paper.blank, 'blank'),
        (Paper.dots, 'dotted'),
        (Paper.grid, 'grid'),
        (Paper.ruled, 'ruled'),
      ]) {
        final doc = readOnf(
          buildEmptyNote(
            title: 't',
            paper: paper,
            size: PaperSize.letter,
            landscape: false,
            now: testNow,
          ),
        );
        expect(doc.issues, isEmpty);
        expect(doc.document.pages.single.background.type, type);
        expect(doc.document.pages.single.width, 21590);
        expect(doc.document.pages.single.height, 27940);
      }
    });

    testWidgets('an existing name is never overwritten', (tester) async {
      await addNote(storage, 'Untitled note.onf', title: 'first');
      final before = (await storage.read(p('Untitled note.onf'))).version;
      await pumpApp(tester, storage: storage);
      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();
      expect((await storage.read(p('Untitled note.onf'))).version, before);
      expect(await storage.stat(p('Untitled note 2.onf')), isNotNull);
    });

    testWidgets('the paper color is a display setting, not in the file', (
      tester,
    ) async {
      final settings = await pumpApp(tester, storage: storage);
      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dark'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();
      expect(
        settings.settings.paperColors['Untitled note.onf'],
        PaperColorMode.dark,
      );
      final doc = readOnf((await storage.read(p('Untitled note.onf'))).bytes);
      expect(doc.document.pages.single.background.color.rgba, 0xFFFFFFFF);
    });

    testWidgets('a custom size needs a valid width and height', (tester) async {
      await pumpApp(tester, storage: storage);
      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('A4 · 210 × 297 mm'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(1), '5');
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('between 10 and 1000'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Create'))
            .onPressed,
        isNull,
      );
      await tester.enterText(fields.at(1), '100');
      await tester.pump();
      await tester.enterText(fields.at(2), '150');
      await tester.pump();
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();
      final doc = readOnf((await storage.read(p('Untitled note.onf'))).bytes);
      expect(
        (doc.document.pages.single.width, doc.document.pages.single.height),
        (10000, 15000),
      );
    });

    testWidgets('the location can be changed in the folder picker', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Change'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Uni').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Choose this folder'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Saved as Uni/Untitled note.onf'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Uni/Untitled note.onf')), isNotNull);
    });

    testWidgets('a new folder', (tester) async {
      await pumpApp(tester, storage: storage);
      await tester.tap(find.text('New folder'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Neu/Ordner');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();
      expect((await storage.stat(p('Neu_Ordner')))!.isFolder, isTrue);
      expect(find.text('Neu_Ordner'), findsWidgets);
    });
  });

  group('rename', () {
    testWidgets('renames the file and keeps the extension', (tester) async {
      await pumpApp(tester, storage: storage);
      await openMenu(tester, 'Einkaufsliste');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Wocheneinkauf');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Einkaufsliste.onf')), isNull);
      expect(await storage.stat(p('Wocheneinkauf.onf')), isNotNull);
      expect(find.text('Wocheneinkauf'), findsOneWidget);
    });

    testWidgets('a taken name is refused and nothing is replaced', (
      tester,
    ) async {
      await addNote(storage, 'Zweite.onf');
      final before = (await storage.read(p('Zweite.onf'))).version;
      await pumpApp(tester, storage: storage);
      await openMenu(tester, 'Einkaufsliste');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      // Differs only by case: counts as taken.
      await tester.enterText(find.byType(TextField), 'ZWEITE');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(find.textContaining('already exists'), findsOneWidget);
      expect(await storage.stat(p('Einkaufsliste.onf')), isNotNull);
      expect((await storage.read(p('Zweite.onf'))).version, before);
    });

    testWidgets('a folder can be renamed', (tester) async {
      await pumpApp(tester, storage: storage);
      await openFolderMenu(tester, 'Uni');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Studium');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Studium/Vorlesung 12.onf')), isNotNull);
    });

    testWidgets('the paper color setting follows a rename', (tester) async {
      final store = MemorySettingsStore(
        configuredSettings.copyWith(
          paperColors: {'Einkaufsliste.onf': PaperColorMode.dark},
        ),
      );
      await pumpApp(tester, storage: storage, store: store);
      await openMenu(tester, 'Einkaufsliste');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Neu');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(store.settings.paperColors, {'Neu.onf': PaperColorMode.dark});
    });
  });

  group('move', () {
    testWidgets('moves a note into a folder with the picker', (tester) async {
      await pumpApp(tester, storage: storage);
      await openMenu(tester, 'Einkaufsliste');
      await tester.tap(find.text('Move'));
      await tester.pumpAndSettle();
      expect(find.text('Move “Einkaufsliste”'), findsOneWidget);
      await tester.tap(find.text('Privat').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('will be moved to Privat'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Move here'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Einkaufsliste.onf')), isNull);
      expect(await storage.stat(p('Privat/Einkaufsliste.onf')), isNotNull);
    });

    testWidgets('moving to where it already is is not offered', (tester) async {
      await pumpApp(tester, storage: storage);
      await openMenu(tester, 'Einkaufsliste');
      await tester.tap(find.text('Move'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Move here'),
            )
            .onPressed,
        isNull,
      );
    });

    testWidgets('a name that exists at the target is refused', (tester) async {
      await addNote(storage, 'Uni/Einkaufsliste.onf', title: 'other');
      final before = (await storage.read(p('Uni/Einkaufsliste.onf'))).version;
      await pumpApp(tester, storage: storage);
      await openMenu(tester, 'Einkaufsliste');
      await tester.tap(find.text('Move'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Uni').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Move here'));
      await tester.pumpAndSettle();
      expect(find.textContaining('already exists'), findsOneWidget);
      expect(await storage.stat(p('Einkaufsliste.onf')), isNotNull);
      expect((await storage.read(p('Uni/Einkaufsliste.onf'))).version, before);
    });

    testWidgets('a folder cannot be moved into itself', (tester) async {
      await storage.createFolder(p('Uni/Sub'));
      await pumpApp(tester, storage: storage);
      await openFolderMenu(tester, 'Uni');
      await tester.tap(find.text('Move'));
      await tester.pumpAndSettle();
      // The folder itself is not enterable in the picker.
      await tester.tap(find.text('Uni').last, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.textContaining('Uni/Sub'), findsNothing);
    });

    testWidgets('drag and drop onto a folder moves it (desktop)', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await pumpApp(tester, storage: storage);
        final from = tester.getCenter(find.text('Einkaufsliste'));
        final to = tester.getCenter(find.text('Privat').last);
        final g = await tester.startGesture(from);
        await tester.pump();
        await g.moveTo(from + const Offset(20, 0));
        await tester.pump();
        await g.moveTo(to);
        await tester.pump();
        await g.up();
        await tester.pumpAndSettle();
        expect(await storage.stat(p('Privat/Einkaufsliste.onf')), isNotNull);
        expect(await storage.stat(p('Einkaufsliste.onf')), isNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('dropping a note into its own folder does nothing', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await pumpApp(tester, storage: storage);
        final from = tester.getCenter(find.text('Einkaufsliste'));
        final g = await tester.startGesture(from);
        await tester.pump();
        await g.moveTo(from + const Offset(30, 0));
        await tester.pump();
        await g.moveTo(const Offset(700, 700));
        await g.up();
        await tester.pumpAndSettle();
        expect(await storage.stat(p('Einkaufsliste.onf')), isNotNull);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('delete', () {
    testWidgets('asks first; cancelling keeps the file', (tester) async {
      await pumpApp(tester, storage: storage);
      await openMenu(tester, 'Einkaufsliste');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete “Einkaufsliste”?'), findsOneWidget);
      expect(find.textContaining('cannot be undone'), findsOneWidget);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Einkaufsliste.onf')), isNotNull);
    });

    testWidgets('confirming deletes the file', (tester) async {
      await pumpApp(tester, storage: storage);
      await openMenu(tester, 'Einkaufsliste');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Einkaufsliste.onf')), isNull);
      expect(find.text('Einkaufsliste'), findsNothing);
    });

    testWidgets('a folder with content says so and needs confirmation', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFolderMenu(tester, 'Uni');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('everything in it are removed'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Uni/Vorlesung 12.onf')), isNotNull);

      await openFolderMenu(tester, 'Uni');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Uni')), isNull);
    });

    testWidgets('an empty folder is deleted after confirmation', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFolderMenu(tester, 'Privat');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('The empty folder is removed.'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Privat')), isNull);
    });

    testWidgets('the paper color setting is removed with the note', (
      tester,
    ) async {
      final store = MemorySettingsStore(
        configuredSettings.copyWith(
          paperColors: {'Einkaufsliste.onf': PaperColorMode.light},
        ),
      );
      await pumpApp(tester, storage: storage, store: store);
      await openMenu(tester, 'Einkaufsliste');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(store.settings.paperColors, isEmpty);
    });
  });

  group('errors are shown, not thrown', () {
    testWidgets('a full disk when creating a note', (tester) async {
      await pumpApp(tester, storage: storage);
      storage.simulateDiskFull();
      await tester.tap(find.text('New note'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.pumpAndSettle();
      expect(find.text('That did not work'), findsOneWidget);
      expect(find.textContaining('not enough space'), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Try again works once there is space.
      storage.clearFailures();
      await tester.tap(find.widgetWithText(FilledButton, 'Try again'));
      await tester.pumpAndSettle();
      expect(await storage.stat(p('Untitled note.onf')), isNotNull);
    });

    testWidgets('permission denied when deleting', (tester) async {
      await pumpApp(tester, storage: storage);
      storage.failWith(
        const PermissionDenied('Einkaufsliste.onf'),
        on: {StorageOperation.delete},
      );
      await openMenu(tester, 'Einkaufsliste');
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.textContaining('not allowed to do this'), findsOneWidget);
      expect(await storage.stat(p('Einkaufsliste.onf')), isNotNull);
    });

    testWidgets('an unavailable folder when renaming', (tester) async {
      await pumpApp(tester, storage: storage);
      storage.failWith(const Unavailable(), on: {StorageOperation.move});
      await openMenu(tester, 'Einkaufsliste');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Neu');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(find.textContaining('not available right now'), findsOneWidget);
    });

    testWidgets('a note that vanished: NotFound is a message', (tester) async {
      await pumpApp(tester, storage: storage);
      storage.externalDelete(p('Einkaufsliste.onf'));
      storage.failWith(
        const NotFound('Einkaufsliste.onf'),
        on: {StorageOperation.read},
      );
      await tester.tap(find.text('Skript.pdf'));
      await tester.pump();
      // A write conflict is a message too.
      expect(tester.takeException(), isNull);
    });

    testWidgets('the library shows a failed load with a retry button', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      storage.simulateOffline();
      await tester.tap(find.widgetWithText(InkWell, 'Uni').first);
      await tester.pumpAndSettle();
      expect(find.text('This folder could not be loaded.'), findsOneWidget);
      storage.clearFailures();
      await tester.tap(find.widgetWithText(FilledButton, 'Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Vorlesung 12'), findsOneWidget);
    });

    testWidgets('a StorageConflict message names the file', (tester) async {
      await pumpApp(tester, storage: storage);
      storage.failWith(
        const StorageConflict(
          'Einkaufsliste.onf',
          expected: VersionToken('a'),
          actual: VersionToken('b'),
        ),
        on: {StorageOperation.move},
      );
      await openMenu(tester, 'Einkaufsliste');
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Neu');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(find.textContaining('changed by another program'), findsOneWidget);
      expect(find.textContaining('Nothing was overwritten'), findsOneWidget);
    });
  });

  group('changes by other programs', () {
    testWidgets('a new file appears and a removed one disappears', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      expect(find.text('Extern'), findsNothing);
      storage.externalWrite(p('Extern.onf'), noteBytes('Extern'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Extern'), findsOneWidget);

      storage.externalDelete(p('Einkaufsliste.onf'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Einkaufsliste'), findsNothing);
    });

    testWidgets('a folder that was removed outside makes the view go up', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await tester.tap(find.widgetWithText(InkWell, 'Privat').first);
      await tester.pumpAndSettle();
      storage.externalDelete(p('Privat'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(find.text('Einkaufsliste'), findsOneWidget);
    });

    testWidgets('with the setting off nothing is picked up by itself', (
      tester,
    ) async {
      await pumpApp(
        tester,
        storage: storage,
        settings: configuredSettings.copyWith(watchFolder: false),
      );
      storage.externalWrite(p('Extern.onf'), noteBytes('Extern'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Extern'), findsNothing);
    });
  });

  group('phone layout', () {
    testWidgets('single column with bottom bar and a button for new notes', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage, size: phone);
      expect(find.byTooltip('Settings'), findsOneWidget);
      expect(find.text('Folders'), findsOneWidget); // bottom bar
      expect(find.bySemanticsLabel('New note'), findsOneWidget);
      expect(find.text('Sort: Modified'), findsOneWidget);
      expect(find.text('Einkaufsliste'), findsOneWidget);
    });

    testWidgets('folders open by tap and the back link goes up', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage, size: phone);
      await tester.tap(find.text('Uni'));
      await tester.pumpAndSettle();
      expect(find.text('Vorlesung 12'), findsOneWidget);
      expect(find.text('On this device'), findsWidgets);
      await tester.tap(find.text('On this device').first);
      await tester.pumpAndSettle();
      expect(find.text('Einkaufsliste'), findsOneWidget);
    });

    testWidgets('long press opens the actions of a folder', (tester) async {
      await pumpApp(tester, storage: storage, size: phone);
      await tester.longPress(find.text('Privat'));
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsOneWidget);
      expect(find.text('Move'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
    });

    testWidgets('sorting by name', (tester) async {
      await addNote(storage, 'Anfang.onf');
      await pumpApp(tester, storage: storage, size: phone);
      await tester.tap(find.text('Sort: Modified'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sort: Name').last);
      await tester.pumpAndSettle();
      expect(find.text('Sort: Name'), findsOneWidget);
      final a = tester.getTopLeft(find.text('Anfang'));
      final e = tester.getTopLeft(find.text('Einkaufsliste'));
      expect(a.dy <= e.dy && a.dx <= e.dx || a.dy < e.dy, isTrue);
    });
  });

  group('opening', () {
    testWidgets('a note opens in the editor', (tester) async {
      await pumpApp(tester, storage: storage);
      await tester.tap(find.text('Einkaufsliste'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 1'), findsOneWidget);
      expect(find.byType(EditorScreen), findsOneWidget);
    });

    testWidgets('a damaged note is reported, not a crash', (tester) async {
      await storage.write(
        p('Kaputt.onf'),
        Uint8List.fromList(List.filled(60, 1)),
      );
      await pumpApp(tester, storage: storage);
      expect(find.text('Kaputt'), findsOneWidget);
      await tester.tap(find.text('Kaputt'));
      await tester.pumpAndSettle();
      expect(find.text('The file could not be opened'), findsOneWidget);
    });

    testWidgets('a file from the command line opens at start', (tester) async {
      await pumpApp(
        tester,
        storage: storage,
        initialFile: '/some/file.onf',
        reader: (path) async => throw const FileSystemException('no such file'),
      );
      // The default reader cannot read that path: an error dialog, no crash.
      expect(find.text('The file could not be opened'), findsOneWidget);
    });
  });
}
