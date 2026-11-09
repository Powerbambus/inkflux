// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:inkflux_storage/local.dart';

import 'settings_model.dart';

export 'settings_model.dart';

/// How the paper of a note is shown: follow the app theme, or force one.
/// A display setting of the app, not stored in the note file.
enum PaperColorMode { auto, light, dark }

/// The settings of the app (global, per device), saved as JSON in the app
/// support directory. Nothing here is stored in a note file, and the Nextcloud
/// app password is never stored here (it belongs in the secure storage).
@immutable
class AppSettings {
  const AppSettings({
    this.storageMode,
    this.localFolderPath,
    this.watchFolder = true,
    this.showPdfs = true,
    this.restoreTabs = true,
    this.lastFolder = '',
    this.paperColors = const {},
    this.nextcloud = const NextcloudSettings(),
    this.sync = const SyncSettings(),
    this.appearance = const AppearanceSettings(),
    this.newNotes = const NewNoteDefaults(),
    this.input = const InputSettings(),
    this.gestures = const GestureSettings(),
    this.editor = const EditorSettings(),
    this.export = const ExportSettings(),
  });

  /// Null until the first-run choice has been made.
  final StorageMode? storageMode;

  /// The folder of the local storage.
  final String? localFolderPath;

  /// Pick up changes made by other programs while the library is open.
  final bool watchFolder;

  /// List PDF files in the library (as plain files).
  final bool showPdfs;

  /// Open the notes that were open at the last close again at start.
  final bool restoreTabs;

  /// The folder of the library that was open last, as a storage path (empty
  /// for the root). The library starts there again.
  final String lastFolder;

  /// Paper colour mode per note, by the note's path in the storage.
  final Map<String, PaperColorMode> paperColors;

  final NextcloudSettings nextcloud;
  final SyncSettings sync;
  final AppearanceSettings appearance;
  final NewNoteDefaults newNotes;
  final InputSettings input;
  final GestureSettings gestures;
  final EditorSettings editor;
  final ExportSettings export;

  bool get isConfigured => storageMode != null && localFolderPath != null;

  PaperColorMode paperColorOf(String notePath) =>
      paperColors[notePath] ?? PaperColorMode.auto;

  AppSettings copyWith({
    StorageMode? storageMode,
    String? localFolderPath,
    bool? watchFolder,
    bool? showPdfs,
    bool? restoreTabs,
    String? lastFolder,
    Map<String, PaperColorMode>? paperColors,
    NextcloudSettings? nextcloud,
    SyncSettings? sync,
    AppearanceSettings? appearance,
    NewNoteDefaults? newNotes,
    InputSettings? input,
    GestureSettings? gestures,
    EditorSettings? editor,
    ExportSettings? export,
  }) => AppSettings(
    storageMode: storageMode ?? this.storageMode,
    localFolderPath: localFolderPath ?? this.localFolderPath,
    watchFolder: watchFolder ?? this.watchFolder,
    showPdfs: showPdfs ?? this.showPdfs,
    restoreTabs: restoreTabs ?? this.restoreTabs,
    lastFolder: lastFolder ?? this.lastFolder,
    paperColors: paperColors ?? this.paperColors,
    nextcloud: nextcloud ?? this.nextcloud,
    sync: sync ?? this.sync,
    appearance: appearance ?? this.appearance,
    newNotes: newNotes ?? this.newNotes,
    input: input ?? this.input,
    gestures: gestures ?? this.gestures,
    editor: editor ?? this.editor,
    export: export ?? this.export,
  );

  /// Version 2 adds the grouped settings; version 1 files (the first five
  /// keys only) still load, the new groups then have their defaults.
  Map<String, Object?> toJson() => {
    'version': 2,
    'storage_mode': storageMode?.name,
    'local_folder_path': localFolderPath,
    'watch_folder': watchFolder,
    'show_pdfs': showPdfs,
    'restore_tabs': restoreTabs,
    'last_folder': lastFolder,
    'paper_colors': {for (final e in paperColors.entries) e.key: e.value.name},
    'nextcloud': nextcloud.toJson(),
    'sync': sync.toJson(),
    'appearance': appearance.toJson(),
    'new_notes': newNotes.toJson(),
    'input': input.toJson(),
    'gestures': gestures.toJson(),
    'editor': editor.toJson(),
    'export': export.toJson(),
  };

  /// Reads settings leniently: unknown keys are ignored and a wrong type
  /// falls back to the default, so that a damaged file never blocks the app.
  static AppSettings fromJson(Object? json) {
    if (json is! Map) return const AppSettings();
    return AppSettings(
      storageMode: pickEnum(StorageMode.values, json['storage_mode']),
      localFolderPath: json['local_folder_path'] is String
          ? json['local_folder_path'] as String
          : null,
      watchFolder: json['watch_folder'] is bool
          ? json['watch_folder'] as bool
          : true,
      showPdfs: json['show_pdfs'] is bool ? json['show_pdfs'] as bool : true,
      restoreTabs: json['restore_tabs'] is bool
          ? json['restore_tabs'] as bool
          : true,
      lastFolder: json['last_folder'] is String
          ? json['last_folder'] as String
          : '',
      paperColors: pickEnumMap(PaperColorMode.values, json['paper_colors']),
      nextcloud: NextcloudSettings.fromJson(json['nextcloud']),
      sync: SyncSettings.fromJson(json['sync']),
      appearance: AppearanceSettings.fromJson(json['appearance']),
      newNotes: NewNoteDefaults.fromJson(json['new_notes']),
      input: InputSettings.fromJson(json['input']),
      gestures: GestureSettings.fromJson(json['gestures']),
      editor: EditorSettings.fromJson(json['editor']),
      export: ExportSettings.fromJson(json['export']),
    );
  }
}

/// Where settings are kept.
abstract class SettingsStore {
  Future<AppSettings> load();

  Future<void> save(AppSettings settings);
}

/// Settings in a JSON file, written atomically (temporary file, flush,
/// rename). A missing or damaged file gives the defaults.
class FileSettingsStore implements SettingsStore {
  FileSettingsStore(this.path);

  final String path;

  @override
  Future<AppSettings> load() async {
    try {
      final text = await File(path).readAsString();
      return AppSettings.fromJson(jsonDecode(text));
    } on FileSystemException {
      return const AppSettings();
    } on FormatException {
      return const AppSettings();
    }
  }

  @override
  Future<void> save(AppSettings settings) async {
    final dir = File(path).parent;
    if (!await dir.exists()) await dir.create(recursive: true);
    final bytes = Uint8List.fromList(
      utf8.encode(
        const JsonEncoder.withIndent('  ').convert(settings.toJson()),
      ),
    );
    await writeFileAtomically(path, bytes);
  }
}

/// Settings in memory, for tests.
class MemorySettingsStore implements SettingsStore {
  MemorySettingsStore([this.settings = const AppSettings()]);

  AppSettings settings;
  int saves = 0;

  @override
  Future<AppSettings> load() async => settings;

  @override
  Future<void> save(AppSettings settings) async {
    this.settings = settings;
    saves++;
  }
}

/// The settings of the running app. Changes are saved at once.
class SettingsController extends ChangeNotifier {
  SettingsController(this._store, this._settings);

  final SettingsStore _store;
  AppSettings _settings;

  AppSettings get value => _settings;

  Future<void> update(AppSettings Function(AppSettings) change) async {
    _settings = change(_settings);
    notifyListeners();
    await _store.save(_settings);
  }
}
