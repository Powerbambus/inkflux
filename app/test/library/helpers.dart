// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/file_opening.dart';
import 'package:inkflux/library/new_note.dart';
import 'package:inkflux/main.dart';
import 'package:inkflux/settings/app_settings.dart';
import 'package:inkflux/settings/folder_service.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

/// A fixed "now" for relative dates: 2026-10-24 12:00 UTC.
final testNow = DateTime.utc(2026, 10, 24, 12);

class FakeFolderService implements FolderService {
  FakeFolderService({this.canChoose = true, this.chosen = '/chosen'});

  final bool canChoose;
  String? chosen;
  int asked = 0;

  @override
  bool get canChooseFolder => canChoose;

  @override
  Future<String?> chooseFolder(String dialogTitle) async {
    asked++;
    return chosen;
  }

  @override
  Future<String> defaultFolder() async => '/default';
}

const configuredSettings = AppSettings(
  storageMode: StorageMode.local,
  localFolderPath: '/memory',
);

Uint8List noteBytes(String title, {Paper paper = Paper.dots}) => buildEmptyNote(
  title: title,
  paper: paper,
  size: PaperSize.a4,
  landscape: false,
  now: testNow,
);

Uint8List corpus(String name) =>
    File('../testdata/onf/$name').readAsBytesSync();

StoragePath p(String s) => StoragePath.parse(s);

/// A storage whose clock is [testNow].
MemoryStorage newStorage() => MemoryStorage(clock: ManualClock(testNow).call);

Future<void> addNote(MemoryStorage s, String path, {String? title}) => s.write(
  p(path),
  noteBytes(title ?? path.split('/').last.replaceAll('.onf', '')),
);

Future<void> setView(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

const tablet = Size(1180, 820);
const phone = Size(390, 844);

/// Pumps the whole app on [storage].
Future<MemorySettingsStore> pumpApp(
  WidgetTester tester, {
  required MemoryStorage storage,
  NoteStorage Function(String path)? storageFactory,
  AppSettings settings = configuredSettings,
  Size size = tablet,
  Locale locale = const Locale('en'),
  ThemeMode themeMode = ThemeMode.light,
  FakeFolderService? folders,
  MemorySettingsStore? store,
  String? initialFile,
  FileReader reader = readFileFromDisk,
}) async {
  await setView(tester, size);
  final settingsStore = store ?? MemorySettingsStore(settings);
  await tester.pumpWidget(
    InkFluxApp(
      settingsStore: settingsStore,
      folders: folders ?? FakeFolderService(),
      storageFactory: storageFactory ?? (_) => storage,
      locale: locale,
      themeMode: themeMode,
      now: () => testNow,
      initialFile: initialFile,
      reader: reader,
    ),
  );
  await tester.pumpAndSettle();
  return settingsStore;
}
