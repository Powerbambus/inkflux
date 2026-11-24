// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/settings/app_settings.dart';

void main() {
  test('Nextcloud scope: default, old files and unknown values', () {
    expect(const NextcloudSettings().scope, NextcloudScope.appFolder);
    // A file written before the scope existed.
    expect(
      NextcloudSettings.fromJson({'base_folder': ''}).scope,
      NextcloudScope.root,
    );
    expect(
      NextcloudSettings.fromJson({'base_folder': 'Notes'}).scope,
      NextcloudScope.appFolder,
    );
    expect(
      NextcloudSettings.fromJson({'scope': 'nonsense'}).scope,
      NextcloudScope.appFolder,
    );
    expect(
      NextcloudSettings.fromJson({
        'scope': 'selected',
        'folders': ['A', 3, 'B/C'],
      }).folders,
      ['A', 'B/C'],
    );
    expect(NextcloudSettings.fromJson({'folders': 'x'}).folders, isEmpty);
  });

  test('the defaults are those of docs/settings.md', () {
    const s = AppSettings();
    expect(s.nextcloud.baseFolder, 'InkFlux');
    expect(s.sync.mode, SyncMode.automatic);
    expect(s.sync.conflict, ConflictBehavior.keepBoth);
    expect(s.sync.wifiOnly, isTrue);
    expect(s.appearance.theme, ThemePreference.system);
    expect(s.newNotes.paper, DefaultPaper.followsTheme);
    expect(s.newNotes.format, DefaultPageFormat.a4);
    expect(s.newNotes.orientation, DefaultOrientation.portrait);
    expect(s.input.onlyPenDraws, isTrue);
    expect(s.input.smoothing, 5);
    expect(s.gestures.zoomMin, 0.5);
    expect(s.gestures.zoomMax, 8.0);
    expect(s.editor.autosaveSeconds, 5);
    expect(s.editor.rememberTool, isTrue);
    expect(s.export.format, ExportFormat.pdf);
    expect(s.export.includePaper, isTrue);
  });

  test('every group survives a JSON round trip', () {
    const s = AppSettings(
      storageMode: StorageMode.nextcloud,
      nextcloud: NextcloudSettings(
        serverUrl: 'https://cloud.example.org',
        username: 'me',
        baseFolder: 'Notes',
        scope: NextcloudScope.selected,
        folders: ['Uni', 'Work/Notes'],
      ),
      sync: SyncSettings(
        mode: SyncMode.manual,
        conflict: ConflictBehavior.newerWins,
        wifiOnly: false,
        intervalMinutes: 30,
      ),
      appearance: AppearanceSettings(
        theme: ThemePreference.dark,
        language: LanguagePreference.de,
        uiScale: 1.2,
      ),
      newNotes: NewNoteDefaults(
        paper: DefaultPaper.dotted,
        format: DefaultPageFormat.letter,
        orientation: DefaultOrientation.landscape,
      ),
      input: InputSettings(
        onlyPenDraws: false,
        smoothing: 9,
        stylusButton: StylusButtonAction.undo,
        detectEraserEnd: false,
        pressureSensitivity: false,
      ),
      gestures: GestureSettings(
        zoomMin: 0.25,
        zoomMax: 12,
        twoFingerTapUndo: true,
        threeFingerTapRedo: true,
        pageSwipe: true,
      ),
      editor: EditorSettings(
        autosaveSeconds: 20,
        rememberTool: false,
        keepScreenAwake: true,
      ),
      export: ExportSettings(includePaper: false, dpi: 300),
    );
    final back = AppSettings.fromJson(jsonDecode(jsonEncode(s.toJson())));
    expect(jsonEncode(back.toJson()), jsonEncode(s.toJson()));
    expect(back.sync.mode, SyncMode.manual);
  });

  test('a version 1 file loads with the defaults for the new groups', () {
    final s = AppSettings.fromJson({
      'version': 1,
      'storage_mode': 'local',
      'local_folder_path': '/n',
      'watch_folder': false,
    });
    expect(s.storageMode, StorageMode.local);
    expect(s.watchFolder, isFalse);
    expect(s.editor.autosaveSeconds, 5);
  });

  test('a stored export format that is not implemented reads as PDF', () {
    for (final f in ['png', 'onf']) {
      final s = AppSettings.fromJson({
        'export': {'format': f},
      });
      expect(s.export.format, ExportFormat.pdf);
    }
  });

  test('wrong types and out-of-range values give the defaults', () {
    final s = AppSettings.fromJson({
      'sync': {'mode': 'sometimes', 'interval_minutes': 0},
      'input': {'smoothing': 11, 'only_pen_draws': 'yes'},
      'gestures': {'zoom_min': 5, 'zoom_max': double.infinity},
      'editor': {'autosave_seconds': -3},
      'appearance': 'dark',
      'export': {'dpi': 1000000},
    });
    expect(s.sync.mode, SyncMode.automatic);
    expect(s.sync.intervalMinutes, 15);
    expect(s.input.smoothing, 5);
    expect(s.input.onlyPenDraws, isTrue);
    expect(s.gestures.zoomMin, 0.5);
    expect(s.gestures.zoomMax, 8.0);
    expect(s.editor.autosaveSeconds, 5);
    expect(s.appearance.theme, ThemePreference.system);
    expect(s.export.dpi, 150);
  });

  test('the saved JSON has no credential key', () {
    final text = jsonEncode(const AppSettings().toJson());
    expect(text.contains('password'), isFalse);
  });

  test('the controller saves each change', () async {
    final store = MemorySettingsStore();
    final c = SettingsController(store, const AppSettings());
    await c.update(
      (s) => s.copyWith(
        appearance: s.appearance.copyWith(theme: ThemePreference.light),
      ),
    );
    expect(c.value.appearance.theme, ThemePreference.light);
    expect(store.settings.appearance.theme, ThemePreference.light);
    expect(store.saves, 1);
  });
}
