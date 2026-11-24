// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

// The typed groups of the app settings. Every group reads leniently (a wrong
// type or an out-of-range value gives the default) and writes only plain JSON
// values. The meaning of each key is documented in docs/settings.md; keep both
// in sync.

// Lenient JSON readers.

T _pick<T extends Enum>(List<T> values, Object? name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

bool _bool(Object? v, bool fallback) => v is bool ? v : fallback;

String _string(Object? v, String fallback) => v is String ? v : fallback;

int _int(Object? v, int fallback, int min, int max) =>
    v is int && v >= min && v <= max ? v : fallback;

double _double(Object? v, double fallback, double min, double max) =>
    v is num && v.isFinite && v >= min && v <= max ? v.toDouble() : fallback;

Map<Object?, Object?> _map(Object? v) => v is Map ? v : const {};

// Storage

/// Where notes are stored.
enum StorageMode { local, nextcloud }

/// Which part of the Nextcloud is kept on this device.
enum NextcloudScope {
  /// Every folder of the user's files.
  root,

  /// One folder on the server (default `InkFlux`).
  appFolder,

  /// Only the folders the user picked.
  selected,
}

/// The Nextcloud connection. The app password is NOT here: it belongs in the
/// secure storage (see `credential_store.dart`).
@immutable
class NextcloudSettings {
  const NextcloudSettings({
    this.serverUrl = '',
    this.username = '',
    this.baseFolder = defaultAppFolder,
    this.scope = NextcloudScope.appFolder,
    this.folders = const [],
  });

  static const defaultAppFolder = 'InkFlux';

  final String serverUrl;
  final String username;

  /// For [NextcloudScope.appFolder]: the folder on the server below which the
  /// notes are kept. Blank means [defaultAppFolder].
  final String baseFolder;

  final NextcloudScope scope;

  /// For [NextcloudScope.selected]: the folders to keep, as paths on the
  /// server (`Work/Notes`).
  final List<String> folders;

  NextcloudSettings copyWith({
    String? serverUrl,
    String? username,
    String? baseFolder,
    NextcloudScope? scope,
    List<String>? folders,
  }) => NextcloudSettings(
    serverUrl: serverUrl ?? this.serverUrl,
    username: username ?? this.username,
    baseFolder: baseFolder ?? this.baseFolder,
    scope: scope ?? this.scope,
    folders: folders ?? this.folders,
  );

  Map<String, Object?> toJson() => {
    'server_url': serverUrl,
    'username': username,
    'base_folder': baseFolder,
    'scope': scope.name,
    'folders': folders,
  };

  static NextcloudSettings fromJson(Object? json) {
    final m = _map(json);
    const d = NextcloudSettings();
    final base = _string(m['base_folder'], d.baseFolder);
    // Files from before the scope existed: an empty folder meant the whole
    // Nextcloud.
    final legacy = base.trim().isEmpty
        ? NextcloudScope.root
        : NextcloudScope.appFolder;
    final rawFolders = m['folders'];
    return NextcloudSettings(
      serverUrl: _string(m['server_url'], d.serverUrl),
      username: _string(m['username'], d.username),
      baseFolder: base,
      scope: _pick(NextcloudScope.values, m['scope'], legacy),
      folders: rawFolders is List
          ? [
              for (final f in rawFolders)
                if (f is String) f,
            ]
          : d.folders,
    );
  }
}

// Sync

enum SyncMode { automatic, manual }

enum ConflictBehavior { keepBoth, newerWins }

@immutable
class SyncSettings {
  const SyncSettings({
    this.mode = SyncMode.automatic,
    this.conflict = ConflictBehavior.keepBoth,
    this.wifiOnly = true,
    this.intervalMinutes = 15,
  });

  final SyncMode mode;
  final ConflictBehavior conflict;

  /// [later] Sync only on Wi-Fi.
  final bool wifiOnly;

  /// [later] Minutes between automatic syncs.
  final int intervalMinutes;

  static const intervalRange = (min: 1, max: 1440);

  SyncSettings copyWith({
    SyncMode? mode,
    ConflictBehavior? conflict,
    bool? wifiOnly,
    int? intervalMinutes,
  }) => SyncSettings(
    mode: mode ?? this.mode,
    conflict: conflict ?? this.conflict,
    wifiOnly: wifiOnly ?? this.wifiOnly,
    intervalMinutes: intervalMinutes ?? this.intervalMinutes,
  );

  Map<String, Object?> toJson() => {
    'mode': mode.name,
    'conflict': conflict.name,
    'wifi_only': wifiOnly,
    'interval_minutes': intervalMinutes,
  };

  static SyncSettings fromJson(Object? json) {
    final m = _map(json);
    const d = SyncSettings();
    return SyncSettings(
      mode: _pick(SyncMode.values, m['mode'], d.mode),
      conflict: _pick(ConflictBehavior.values, m['conflict'], d.conflict),
      wifiOnly: _bool(m['wifi_only'], d.wifiOnly),
      intervalMinutes: _int(
        m['interval_minutes'],
        d.intervalMinutes,
        intervalRange.min,
        intervalRange.max,
      ),
    );
  }
}

// Appearance

enum ThemePreference { system, light, dark }

/// [later] The language of the UI.
enum LanguagePreference { system, de, en }

@immutable
class AppearanceSettings {
  const AppearanceSettings({
    this.theme = ThemePreference.system,
    this.language = LanguagePreference.system,
    this.uiScale = 1.0,
    this.invertPagesInDarkMode = true,
  });

  final ThemePreference theme;

  /// In dark mode, show pages (paper, ink, images, imported PDFs) with
  /// inverted brightness. The note itself is not changed.
  final bool invertPagesInDarkMode;

  /// [later]
  final LanguagePreference language;

  /// [later] Scale factor of the UI.
  final double uiScale;

  static const uiScaleRange = (min: 0.8, max: 1.5);

  AppearanceSettings copyWith({
    ThemePreference? theme,
    LanguagePreference? language,
    double? uiScale,
    bool? invertPagesInDarkMode,
  }) => AppearanceSettings(
    theme: theme ?? this.theme,
    language: language ?? this.language,
    uiScale: uiScale ?? this.uiScale,
    invertPagesInDarkMode: invertPagesInDarkMode ?? this.invertPagesInDarkMode,
  );

  Map<String, Object?> toJson() => {
    'theme': theme.name,
    'language': language.name,
    'ui_scale': uiScale,
    'invert_pages_in_dark_mode': invertPagesInDarkMode,
  };

  static AppearanceSettings fromJson(Object? json) {
    final m = _map(json);
    const d = AppearanceSettings();
    return AppearanceSettings(
      theme: _pick(ThemePreference.values, m['theme'], d.theme),
      language: _pick(LanguagePreference.values, m['language'], d.language),
      uiScale: _double(
        m['ui_scale'],
        d.uiScale,
        uiScaleRange.min,
        uiScaleRange.max,
      ),
      invertPagesInDarkMode: _bool(
        m['invert_pages_in_dark_mode'],
        d.invertPagesInDarkMode,
      ),
    );
  }
}

// Defaults for new notes

/// Paper of a new note. `followsTheme` is an app-side rule (the note itself
/// is written with light paper, see docs/settings.md).
enum DefaultPaper { followsTheme, light, dark, blank, grid, lined, dotted }

enum DefaultPageFormat { a4, a5, letter }

enum DefaultOrientation { portrait, landscape }

@immutable
class NewNoteDefaults {
  const NewNoteDefaults({
    this.paper = DefaultPaper.followsTheme,
    this.format = DefaultPageFormat.a4,
    this.orientation = DefaultOrientation.portrait,
  });

  final DefaultPaper paper;
  final DefaultPageFormat format;
  final DefaultOrientation orientation;

  NewNoteDefaults copyWith({
    DefaultPaper? paper,
    DefaultPageFormat? format,
    DefaultOrientation? orientation,
  }) => NewNoteDefaults(
    paper: paper ?? this.paper,
    format: format ?? this.format,
    orientation: orientation ?? this.orientation,
  );

  Map<String, Object?> toJson() => {
    'paper': paper.name,
    'format': format.name,
    'orientation': orientation.name,
  };

  static NewNoteDefaults fromJson(Object? json) {
    final m = _map(json);
    const d = NewNoteDefaults();
    return NewNoteDefaults(
      paper: _pick(DefaultPaper.values, m['paper'], d.paper),
      format: _pick(DefaultPageFormat.values, m['format'], d.format),
      orientation: _pick(
        DefaultOrientation.values,
        m['orientation'],
        d.orientation,
      ),
    );
  }
}

// Pen and input

/// [later] What the side button of a stylus does.
enum StylusButtonAction { none, eraser, undo }

@immutable
class InputSettings {
  const InputSettings({
    this.onlyPenDraws = true,
    this.smoothing = 5,
    this.stylusButton = StylusButtonAction.none,
    this.detectEraserEnd = true,
    this.pressureSensitivity = true,
  });

  /// Only the pen draws; fingers scroll and zoom.
  final bool onlyPenDraws;

  /// Pen smoothing, 0 (none) to 10 (strong).
  final int smoothing;

  /// [later]
  final StylusButtonAction stylusButton;

  /// [later] Treat the eraser end of a stylus as the eraser.
  final bool detectEraserEnd;

  /// [later] Pressure changes the line width.
  final bool pressureSensitivity;

  static const smoothingRange = (min: 0, max: 10);

  InputSettings copyWith({
    bool? onlyPenDraws,
    int? smoothing,
    StylusButtonAction? stylusButton,
    bool? detectEraserEnd,
    bool? pressureSensitivity,
  }) => InputSettings(
    onlyPenDraws: onlyPenDraws ?? this.onlyPenDraws,
    smoothing: smoothing ?? this.smoothing,
    stylusButton: stylusButton ?? this.stylusButton,
    detectEraserEnd: detectEraserEnd ?? this.detectEraserEnd,
    pressureSensitivity: pressureSensitivity ?? this.pressureSensitivity,
  );

  Map<String, Object?> toJson() => {
    'only_pen_draws': onlyPenDraws,
    'smoothing': smoothing,
    'stylus_button': stylusButton.name,
    'detect_eraser_end': detectEraserEnd,
    'pressure_sensitivity': pressureSensitivity,
  };

  static InputSettings fromJson(Object? json) {
    final m = _map(json);
    const d = InputSettings();
    return InputSettings(
      onlyPenDraws: _bool(m['only_pen_draws'], d.onlyPenDraws),
      smoothing: _int(
        m['smoothing'],
        d.smoothing,
        smoothingRange.min,
        smoothingRange.max,
      ),
      stylusButton: _pick(
        StylusButtonAction.values,
        m['stylus_button'],
        d.stylusButton,
      ),
      detectEraserEnd: _bool(m['detect_eraser_end'], d.detectEraserEnd),
      pressureSensitivity: _bool(
        m['pressure_sensitivity'],
        d.pressureSensitivity,
      ),
    );
  }
}

// Gestures

@immutable
class GestureSettings {
  const GestureSettings({
    this.zoomMin = 0.5,
    this.zoomMax = 8.0,
    this.twoFingerTapUndo = false,
    this.threeFingerTapRedo = false,
    this.pageSwipe = false,
  });

  /// Smallest zoom, as a factor of the zoom that fits the page width.
  final double zoomMin;

  /// Largest zoom, as a factor of the page at its natural size.
  final double zoomMax;

  /// [later]
  final bool twoFingerTapUndo;

  /// [later]
  final bool threeFingerTapRedo;

  /// [later] Switch pages with a swipe.
  final bool pageSwipe;

  static const zoomMinRange = (min: 0.1, max: 1.0);
  static const zoomMaxRange = (min: 2.0, max: 16.0);

  GestureSettings copyWith({
    double? zoomMin,
    double? zoomMax,
    bool? twoFingerTapUndo,
    bool? threeFingerTapRedo,
    bool? pageSwipe,
  }) => GestureSettings(
    zoomMin: zoomMin ?? this.zoomMin,
    zoomMax: zoomMax ?? this.zoomMax,
    twoFingerTapUndo: twoFingerTapUndo ?? this.twoFingerTapUndo,
    threeFingerTapRedo: threeFingerTapRedo ?? this.threeFingerTapRedo,
    pageSwipe: pageSwipe ?? this.pageSwipe,
  );

  Map<String, Object?> toJson() => {
    'zoom_min': zoomMin,
    'zoom_max': zoomMax,
    'two_finger_tap_undo': twoFingerTapUndo,
    'three_finger_tap_redo': threeFingerTapRedo,
    'page_swipe': pageSwipe,
  };

  static GestureSettings fromJson(Object? json) {
    final m = _map(json);
    const d = GestureSettings();
    return GestureSettings(
      zoomMin: _double(
        m['zoom_min'],
        d.zoomMin,
        zoomMinRange.min,
        zoomMinRange.max,
      ),
      zoomMax: _double(
        m['zoom_max'],
        d.zoomMax,
        zoomMaxRange.min,
        zoomMaxRange.max,
      ),
      twoFingerTapUndo: _bool(m['two_finger_tap_undo'], d.twoFingerTapUndo),
      threeFingerTapRedo: _bool(
        m['three_finger_tap_redo'],
        d.threeFingerTapRedo,
      ),
      pageSwipe: _bool(m['page_swipe'], d.pageSwipe),
    );
  }
}

// Editor behavior

@immutable
class EditorSettings {
  const EditorSettings({
    this.autosaveSeconds = 5,
    this.rememberTool = true,
    this.keepScreenAwake = false,
  });

  final int autosaveSeconds;

  /// Restore the last tool, color and width at the next start.
  final bool rememberTool;

  /// [later]
  final bool keepScreenAwake;

  static const autosaveRange = (min: 1, max: 60);

  EditorSettings copyWith({
    int? autosaveSeconds,
    bool? rememberTool,
    bool? keepScreenAwake,
  }) => EditorSettings(
    autosaveSeconds: autosaveSeconds ?? this.autosaveSeconds,
    rememberTool: rememberTool ?? this.rememberTool,
    keepScreenAwake: keepScreenAwake ?? this.keepScreenAwake,
  );

  Map<String, Object?> toJson() => {
    'autosave_seconds': autosaveSeconds,
    'remember_tool': rememberTool,
    'keep_screen_awake': keepScreenAwake,
  };

  static EditorSettings fromJson(Object? json) {
    final m = _map(json);
    const d = EditorSettings();
    return EditorSettings(
      autosaveSeconds: _int(
        m['autosave_seconds'],
        d.autosaveSeconds,
        autosaveRange.min,
        autosaveRange.max,
      ),
      rememberTool: _bool(m['remember_tool'], d.rememberTool),
      keepScreenAwake: _bool(m['keep_screen_awake'], d.keepScreenAwake),
    );
  }
}

// Export

enum ExportFormat { pdf, png, onf }

@immutable
class ExportSettings {
  const ExportSettings({
    this.format = ExportFormat.pdf,
    this.includePaper = true,
    this.dpi = 150,
  });

  final ExportFormat format;
  final bool includePaper;

  /// [later] Resolution of raster output.
  final int dpi;

  static const dpiRange = (min: 72, max: 600);

  ExportSettings copyWith({
    ExportFormat? format,
    bool? includePaper,
    int? dpi,
  }) => ExportSettings(
    format: format ?? this.format,
    includePaper: includePaper ?? this.includePaper,
    dpi: dpi ?? this.dpi,
  );

  Map<String, Object?> toJson() => {
    'format': format.name,
    'include_paper': includePaper,
    'dpi': dpi,
  };

  static ExportSettings fromJson(Object? json) {
    final m = _map(json);
    const d = ExportSettings();
    return ExportSettings(
      // Only PDF export exists. A stored `png` or `onf` (a hand-edited or
      // newer file) is read as PDF until those formats are implemented.
      format: ExportFormat.pdf,
      includePaper: _bool(m['include_paper'], d.includePaper),
      dpi: _int(m['dpi'], d.dpi, dpiRange.min, dpiRange.max),
    );
  }
}

/// Reads an enum by name; null if absent or unknown. Used for settings whose
/// absence means something (the first-run choice).
T? pickEnum<T extends Enum>(List<T> values, Object? name) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return null;
}

/// Reads a map of paper color modes leniently.
Map<String, V> pickEnumMap<V extends Enum>(List<V> values, Object? raw) {
  final out = <String, V>{};
  if (raw is Map) {
    raw.forEach((k, v) {
      final mode = pickEnum(values, v);
      if (k is String && mode != null) out[k] = mode;
    });
  }
  return out;
}
