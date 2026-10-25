// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:inkflux_storage/local.dart';

/// How the paper of a note is shown: follow the app theme, or force one.
/// A display setting of the app, not stored in the note file.
enum PaperColorMode { auto, light, dark }

/// Where notes are stored. Only the local folder exists so far.
enum StorageMode { local }

/// The settings of the app, saved as JSON in the app support directory.
@immutable
class AppSettings {
  const AppSettings({
    this.storageMode,
    this.localFolderPath,
    this.watchFolder = true,
    this.showPdfs = true,
    this.paperColors = const {},
  });

  /// Null until the first-run choice has been made.
  final StorageMode? storageMode;

  /// The folder of the local storage.
  final String? localFolderPath;

  /// Pick up changes made by other programs while the library is open.
  final bool watchFolder;

  /// List PDF files in the library (as plain files).
  final bool showPdfs;

  /// Paper colour mode per note, by the note's path in the storage.
  final Map<String, PaperColorMode> paperColors;

  bool get isConfigured => storageMode != null && localFolderPath != null;

  PaperColorMode paperColorOf(String notePath) =>
      paperColors[notePath] ?? PaperColorMode.auto;

  AppSettings copyWith({
    StorageMode? storageMode,
    String? localFolderPath,
    bool? watchFolder,
    bool? showPdfs,
    Map<String, PaperColorMode>? paperColors,
  }) => AppSettings(
    storageMode: storageMode ?? this.storageMode,
    localFolderPath: localFolderPath ?? this.localFolderPath,
    watchFolder: watchFolder ?? this.watchFolder,
    showPdfs: showPdfs ?? this.showPdfs,
    paperColors: paperColors ?? this.paperColors,
  );

  Map<String, Object?> toJson() => {
    'version': 1,
    'storage_mode': storageMode?.name,
    'local_folder_path': localFolderPath,
    'watch_folder': watchFolder,
    'show_pdfs': showPdfs,
    'paper_colors': {for (final e in paperColors.entries) e.key: e.value.name},
  };

  /// Reads settings leniently: unknown keys are ignored and a wrong type
  /// falls back to the default, so that a damaged file never blocks the app.
  static AppSettings fromJson(Object? json) {
    if (json is! Map) return const AppSettings();
    T? pick<T extends Enum>(List<T> values, Object? name) {
      for (final v in values) {
        if (v.name == name) return v;
      }
      return null;
    }

    final colors = <String, PaperColorMode>{};
    final raw = json['paper_colors'];
    if (raw is Map) {
      raw.forEach((k, v) {
        final mode = pick(PaperColorMode.values, v);
        if (k is String && mode != null) colors[k] = mode;
      });
    }
    return AppSettings(
      storageMode: pick(StorageMode.values, json['storage_mode']),
      localFolderPath: json['local_folder_path'] is String
          ? json['local_folder_path'] as String
          : null,
      watchFolder: json['watch_folder'] is bool
          ? json['watch_folder'] as bool
          : true,
      showPdfs: json['show_pdfs'] is bool ? json['show_pdfs'] as bool : true,
      paperColors: colors,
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
