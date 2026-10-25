// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/settings/app_settings.dart';
import 'package:inkflux/ui/about_screen.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../library/helpers.dart';

void main() {
  group('FileSettingsStore', () {
    late Directory dir;
    late String path;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('inkflux_settings_');
      path = '${dir.path}/support/settings.json';
    });
    tearDown(() => dir.delete(recursive: true));

    test('a missing file gives the defaults', () async {
      final s = await FileSettingsStore(path).load();
      expect(s.isConfigured, isFalse);
      expect(s.watchFolder, isTrue);
      expect(s.showPdfs, isTrue);
      expect(s.paperColors, isEmpty);
    });

    test('saves and loads everything; the folder is created', () async {
      final store = FileSettingsStore(path);
      await store.save(
        const AppSettings(
          storageMode: StorageMode.local,
          localFolderPath: '/home/me/Notes',
          watchFolder: false,
          showPdfs: false,
          paperColors: {'a/b.onf': PaperColorMode.dark},
        ),
      );
      final s = await FileSettingsStore(path).load();
      expect(s.storageMode, StorageMode.local);
      expect(s.localFolderPath, '/home/me/Notes');
      expect(s.watchFolder, isFalse);
      expect(s.showPdfs, isFalse);
      expect(s.paperColors, {'a/b.onf': PaperColorMode.dark});
      expect(s.isConfigured, isTrue);
    });

    test('is written atomically and leaves no temporary file', () async {
      final store = FileSettingsStore(path);
      for (var i = 0; i < 5; i++) {
        await store.save(AppSettings(localFolderPath: '/x$i'));
      }
      final files = Directory('${dir.path}/support')
          .listSync()
          .map((e) => e.path.split('/').last)
          .toList();
      expect(files, ['settings.json']);
      expect(
        jsonDecode(File(path).readAsStringSync()),
        isA<Map<String, Object?>>(),
      );
    });

    test('a damaged file gives the defaults and does not throw', () async {
      Directory('${dir.path}/support').createSync();
      File(path).writeAsStringSync('{"storage_mode": "loc');
      expect((await FileSettingsStore(path).load()).isConfigured, isFalse);
      File(path).writeAsStringSync('[1, 2, 3]');
      expect((await FileSettingsStore(path).load()).isConfigured, isFalse);
    });

    test('unknown keys and wrong types are ignored', () async {
      Directory('${dir.path}/support').createSync();
      File(path).writeAsStringSync(
        jsonEncode({
          'storage_mode': 'local',
          'local_folder_path': '/n',
          'watch_folder': 'yes',
          'show_pdfs': 3,
          'paper_colors': {'a.onf': 'dark', 'b.onf': 'purple', 'c.onf': 7},
          'something_new': {'x': 1},
        }),
      );
      final s = await FileSettingsStore(path).load();
      expect(s.storageMode, StorageMode.local);
      expect(s.watchFolder, isTrue);
      expect(s.showPdfs, isTrue);
      expect(s.paperColors, {'a.onf': PaperColorMode.dark});
    });

    test('a value for a storage mode that does not exist is "not chosen"', () {
      expect(
        AppSettings.fromJson({
          'storage_mode': 'floppy',
          'local_folder_path': '/x',
        }).isConfigured,
        isFalse,
      );
    });

    test('the controller saves every change at once', () async {
      final store = MemorySettingsStore();
      final controller = SettingsController(store, const AppSettings());
      var notified = 0;
      controller.addListener(() => notified++);
      await controller.update((s) => s.copyWith(watchFolder: false));
      expect(store.saves, 1);
      expect(store.settings.watchFolder, isFalse);
      expect(notified, 1);
    });
  });

  group('first run', () {
    testWidgets('shows the choice; Nextcloud is unavailable', (tester) async {
      await pumpApp(
        tester,
        storage: newStorage(),
        settings: const AppSettings(),
      );
      expect(find.text('Where should your notes live?'), findsOneWidget);
      expect(find.text('Nextcloud'), findsOneWidget);
      expect(find.text('Nextcloud'), findsOneWidget);
      expect(find.text('On this device'), findsOneWidget);
    });

    testWidgets('Continue asks for a folder and opens the library', (
      tester,
    ) async {
      final folders = FakeFolderService(chosen: '/Notes');
      final storage = newStorage();
      await addNote(storage, 'Erste.onf');
      final store = await pumpApp(
        tester,
        storage: storage,
        settings: const AppSettings(),
        folders: folders,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();
      expect(folders.asked, 1);
      expect(store.settings.localFolderPath, '/Notes');
      expect(store.settings.storageMode, StorageMode.local);
      expect(find.text('Erste'), findsOneWidget);
    });

    testWidgets('cancelling the folder dialog stays on the choice', (
      tester,
    ) async {
      final folders = FakeFolderService(chosen: null);
      final store = await pumpApp(
        tester,
        storage: newStorage(),
        settings: const AppSettings(),
        folders: folders,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Where should your notes live?'), findsOneWidget);
      expect(store.settings.isConfigured, isFalse);
    });

    testWidgets('where no folder can be chosen the default folder is used', (
      tester,
    ) async {
      final folders = FakeFolderService(canChoose: false);
      final store = await pumpApp(
        tester,
        storage: newStorage(),
        settings: const AppSettings(),
        folders: folders,
        size: phone,
      );
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Continue'));
      await tester.tap(find.widgetWithText(FilledButton, 'Continue'));
      await tester.pumpAndSettle();
      expect(folders.asked, 0);
      expect(store.settings.localFolderPath, '/default');
    });

    testWidgets('a stored folder that cannot be opened says so', (
      tester,
    ) async {
      var fail = true;
      await pumpApp(
        tester,
        storage: newStorage(),
        storageFactory: (path) {
          if (fail) throw NotFound(path, 'gone');
          return newStorage();
        },
      );
      expect(find.text('The notes folder is not available'), findsOneWidget);
      expect(
        find.textContaining('/memory could not be opened'),
        findsOneWidget,
      );
      fail = false;
      await tester.tap(find.widgetWithText(OutlinedButton, 'Try again'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing here yet'), findsOneWidget);
    });
  });

  group('settings', () {
    Future<MemorySettingsStore> openSettings(
      WidgetTester tester, {
      Size size = tablet,
      FakeFolderService? folders,
      NoteStorage Function(String)? factory,
      MemoryStorage? storage,
    }) async {
      final store = await pumpApp(
        tester,
        storage: storage ?? newStorage(),
        size: size,
        folders: folders,
        storageFactory: factory,
      );
      await tester.tap(find.byTooltip('Settings').first);
      await tester.pumpAndSettle();
      return store;
    }

    testWidgets('shows the storage location and what is stored there', (
      tester,
    ) async {
      final storage = newStorage();
      await storage.createFolder(p('A'));
      await addNote(storage, 'A/x.onf');
      await addNote(storage, 'y.onf');
      await openSettings(tester, storage: storage);
      expect(find.text('/memory'), findsOneWidget);
      expect(find.textContaining('2 notes'), findsOneWidget);
      expect(find.text('Nextcloud'), findsOneWidget);
      expect(find.text('Change folder'), findsOneWidget);
      expect(
        find.textContaining('does not sync this folder itself'),
        findsOneWidget,
      );
    });

    testWidgets('the folder options are saved', (tester) async {
      final store = await openSettings(tester);
      await tester.ensureVisible(find.text('Watch the folder for changes'));
      await tester.tap(find.text('Watch the folder for changes'));
      await tester.pumpAndSettle();
      expect(store.settings.watchFolder, isFalse);
      await tester.ensureVisible(find.text('Show PDF files from this folder'));
      await tester.tap(find.text('Show PDF files from this folder'));
      await tester.pumpAndSettle();
      expect(store.settings.showPdfs, isFalse);
    });

    testWidgets('changing the folder asks first, then shows the other folder', (
      tester,
    ) async {
      final other = newStorage();
      await addNote(other, 'Im anderen Ordner.onf');
      final first = newStorage();
      final folders = FakeFolderService(chosen: '/other');
      final store = await openSettings(
        tester,
        storage: first,
        folders: folders,
        factory: (path) => path == '/other' ? other : first,
      );
      await tester.tap(find.text('Change folder'));
      await tester.pumpAndSettle();
      expect(find.text('Use this folder?'), findsOneWidget);
      expect(find.textContaining('/other'), findsWidgets);
      // Cancel: nothing changes.
      await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(store.settings.localFolderPath, '/memory');

      await tester.tap(find.text('Change folder'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Use folder'));
      await tester.pumpAndSettle();
      expect(store.settings.localFolderPath, '/other');
      expect(find.text('Im anderen Ordner'), findsOneWidget);
    });

    testWidgets('on a phone the sections are a list', (tester) async {
      await openSettings(
        tester,
        size: phone,
        folders: FakeFolderService(canChoose: false, insideApp: true),
      );
      expect(find.text('Storage & sync'), findsOneWidget);
      expect(find.text('About'), findsOneWidget);
      await tester.tap(find.text('Storage & sync'));
      await tester.pumpAndSettle();
      expect(find.textContaining('stored inside the app'), findsWidgets);
      expect(find.text('Change folder'), findsNothing);
    });

    testWidgets('About shows the license and the source link', (tester) async {
      await openSettings(tester);
      await tester.tap(find.text('About'));
      await tester.pumpAndSettle();
      expect(find.textContaining('AGPL-3.0-or-later'), findsOneWidget);
      expect(find.text(sourceCodeUrl), findsOneWidget);
      expect(find.text('Version $appVersion'), findsOneWidget);
      expect(find.text('Open-source licenses'), findsOneWidget);
    });

    testWidgets('the link can be copied', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await openSettings(tester);
      await tester.tap(find.text('About'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Copy link'));
      await tester.pump();
      expect(copied, sourceCodeUrl);
      expect(find.text('Link copied'), findsOneWidget);
    });

    testWidgets('German', (tester) async {
      await pumpApp(tester, storage: newStorage(), locale: const Locale('de'));
      await tester.tap(find.byTooltip('Einstellungen').first);
      await tester.pumpAndSettle();
      expect(find.text('Speicher & Sync'), findsWidgets);
      expect(find.text('Nextcloud'), findsOneWidget);
      expect(find.text('Über InkFlux'), findsOneWidget);
    });
  });
}
