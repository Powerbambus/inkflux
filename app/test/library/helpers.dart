// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/exchange/file_exchange.dart';
import 'package:inkflux/file_opening.dart';
import 'package:inkflux/library/new_note.dart';
import 'package:inkflux/main.dart';
import 'package:inkflux/settings/app_settings.dart';
import 'package:inkflux/settings/folder_service.dart';
import 'package:inkflux/workspace/workspace_store.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

/// A fixed "now" for relative dates: 2026-10-24 12:00 UTC.
final testNow = DateTime.utc(2026, 10, 24, 12);

class FakeFolderService implements FolderService {
  FakeFolderService({
    this.canChoose = true,
    this.chosen = '/chosen',
    this.insideApp = false,
  });

  final bool canChoose;
  final bool insideApp;
  String? chosen;
  int asked = 0;

  @override
  bool get canChooseFolder => canChoose;

  @override
  bool get storesInsideApp => insideApp;

  @override
  Future<String?> chooseFolder(String dialogTitle) async {
    asked++;
    return chosen;
  }

  @override
  Future<String> defaultFolder() async => '/default';
}

/// A file exchange without dialogs: tests set what the user "picks" and read
/// what was "saved".
class FakeFileExchange implements FileExchange {
  PickedNote? nextPick;
  Object? pickError;
  ExportOutcome outcome = ExportOutcome.saved;
  Object? saveError;
  bool shareSheet = false;
  IncomingNote? initial;
  final saved = <(String, Uint8List)>[];
  final controller = StreamController<IncomingNote>.broadcast();

  @override
  bool get exportsThroughShareSheet => shareSheet;

  @override
  Future<PickedNote?> pickNote() async {
    if (pickError != null) throw pickError!;
    final pick = nextPick;
    nextPick = null;
    return pick;
  }

  PickedNote? nextPdf;

  @override
  Future<PickedNote?> pickPdf() async {
    final pick = nextPdf;
    nextPdf = null;
    return pick;
  }

  PickedNote? nextImage;

  @override
  Future<PickedNote?> pickImage() async {
    final pick = nextImage;
    nextImage = null;
    return pick;
  }

  @override
  Future<ExportOutcome> saveCopy(String suggestedName, Uint8List bytes) async {
    if (saveError != null) throw saveError!;
    saved.add((suggestedName, bytes));
    return outcome;
  }

  @override
  Future<IncomingNote?> takeInitialIncoming() async {
    final note = initial;
    initial = null;
    return note;
  }

  @override
  Stream<IncomingNote> get incoming => controller.stream;
}

PickedNote pickOf(String name, Uint8List bytes) =>
    PickedNote(name: name, read: () async => bytes);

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
  FakeFileExchange? exchange,
  MemorySettingsStore? store,
  String? initialFile,
  FileReader reader = readFileFromDisk,
  WorkspaceStore? workspaceStore,
}) async {
  await setView(tester, size);
  final settingsStore = store ?? MemorySettingsStore(settings);
  await tester.pumpWidget(
    InkFluxApp(
      settingsStore: settingsStore,
      folders: folders ?? FakeFolderService(),
      exchange: exchange ?? FakeFileExchange(),
      storageFactory: storageFactory ?? (_) => storage,
      locale: locale,
      themeMode: themeMode,
      now: () => testNow,
      initialFile: initialFile,
      reader: reader,
      workspaceStore: workspaceStore,
      writeThumbnails: false,
    ),
  );
  await tester.pumpAndSettle();
  return settingsStore;
}
