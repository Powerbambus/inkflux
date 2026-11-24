// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';

import 'app_root.dart';
import 'diagnostics/jank_monitor.dart';
import 'exchange/file_exchange.dart';
import 'editor/tool_store.dart';
import 'file_opening.dart';
import 'l10n/app_localizations.dart';
import 'workspace/workspace_store.dart';
import 'settings/app_settings.dart';
import 'settings/settings_scope.dart';
import 'settings/folder_service.dart';
import 'theme/app_theme.dart';
import 'ui/bundled_licenses.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  JankMonitor.start(); // debug and profile builds only
  registerBundledLicenses(); // PDFium and its libraries, for the licenses page
  final support = await getApplicationSupportDirectory();
  runApp(
    InkFluxApp(
      settingsStore: FileSettingsStore('${support.path}/settings.json'),
      supportPath: support.path,
      toolStore: FileToolStore('${support.path}/tools.json'),
      // A file passed on the command line is opened at start.
      initialFile: args.isEmpty ? null : args.first,
    ),
  );
}

class InkFluxApp extends StatefulWidget {
  const InkFluxApp({
    super.key,
    required this.settingsStore,
    this.supportPath,
    this.workspaceStore,
    this.writeThumbnails = true,
    this.folders = const PlatformFolderService(),
    this.toolStore,
    this.exchange,
    this.storageFactory = openLocalFolder,
    this.locale,
    this.themeMode = ThemeMode.system,
    this.initialFile,
    this.reader = readFileFromDisk,
    this.now,
  });

  final SettingsStore settingsStore;

  /// The app support directory; without it there is no Nextcloud mode (tests).
  final String? supportPath;

  /// Where the open tabs are kept; by default a file in [supportPath].
  final WorkspaceStore? workspaceStore;

  /// Whether saving a note also writes its thumbnail (tests turn it off).
  final bool writeThumbnails;
  final FolderService folders;

  /// The system file dialogs and files from other apps; the real ones by
  /// default.
  final FileExchange? exchange;

  /// Keeps the tool settings of the editor between runs; none by default.
  final ToolStore? toolStore;
  final StorageFactory storageFactory;

  /// Overrides the system language; used by tests.
  final Locale? locale;

  /// The theme follows the system unless a test says otherwise.
  final ThemeMode themeMode;
  final String? initialFile;
  final FileReader reader;
  final DateTime Function()? now;

  @override
  State<InkFluxApp> createState() => _InkFluxAppState();
}

class _InkFluxAppState extends State<InkFluxApp> {
  SettingsController? _settings;

  /// The theme chosen in the settings. `system` defers to
  /// [InkFluxApp.themeMode], which only tests change.
  ThemeMode get _themeMode => switch (_settings?.value.appearance.theme) {
    ThemePreference.light => ThemeMode.light,
    ThemePreference.dark => ThemeMode.dark,
    _ => widget.themeMode,
  };

  void _onSettingsReady(SettingsController settings) {
    _settings?.removeListener(_onSettingsChanged);
    _settings = settings..addListener(_onSettingsChanged);
    _onSettingsChanged();
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _settings?.removeListener(_onSettingsChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final exchange = w.exchange ?? _platformExchange;
    return ExchangeScope(
      exchange: exchange,
      child: SettingsScope(
        notifier: _settings,
        child: ToolStoreScope(
          store: w.toolStore,
          child: MaterialApp(
            onGenerateTitle: (context) => AppLocalizations.of(context).appName,
            debugShowCheckedModeBanner: false,
            locale: w.locale,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            localeListResolutionCallback: _resolveLocale,
            theme: buildTheme(Brightness.light),
            darkTheme: buildTheme(Brightness.dark),
            themeMode: _themeMode,
            home: AppRoot(
              settingsStore: w.settingsStore,
              supportPath: w.supportPath,
              workspaceStore: w.workspaceStore,
              writeThumbnails: w.writeThumbnails,
              folders: w.folders,
              exchange: exchange,
              storageFactory: w.storageFactory,
              initialFile: w.initialFile,
              reader: w.reader,
              now: w.now,
              onSettingsReady: _onSettingsReady,
            ),
          ),
        ),
      ),
    );
  }
}

/// One instance for the whole run: it owns the platform channel.
final FileExchange _platformExchange = PlatformFileExchange();

/// English is the template language, so it is the fallback. Flutter's default
/// would pick the first supported locale, which is German (sorted order).
Locale _resolveLocale(List<Locale>? preferred, Iterable<Locale> supported) {
  for (final locale in preferred ?? const <Locale>[]) {
    for (final s in supported) {
      if (s.languageCode == locale.languageCode) return s;
    }
  }
  return const Locale('en');
}
