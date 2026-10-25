// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path_provider/path_provider.dart';

import 'app_root.dart';
import 'exchange/file_exchange.dart';
import 'editor/tool_store.dart';
import 'file_opening.dart';
import 'l10n/app_localizations.dart';
import 'settings/app_settings.dart';
import 'settings/folder_service.dart';
import 'theme/app_theme.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final support = await getApplicationSupportDirectory();
  runApp(
    InkFluxApp(
      settingsStore: FileSettingsStore('${support.path}/settings.json'),
      toolStore: FileToolStore('${support.path}/tools.json'),
      // A file passed on the command line is opened at start.
      initialFile: args.isEmpty ? null : args.first,
    ),
  );
}

class InkFluxApp extends StatelessWidget {
  const InkFluxApp({
    super.key,
    required this.settingsStore,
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
  Widget build(BuildContext context) {
    final exchange = this.exchange ?? _platformExchange;
    return ExchangeScope(
      exchange: exchange,
      child: ToolStoreScope(
        store: toolStore,
        child: MaterialApp(
          onGenerateTitle: (context) => AppLocalizations.of(context).appName,
          debugShowCheckedModeBanner: false,
          locale: locale,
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
          themeMode: themeMode,
          home: AppRoot(
            settingsStore: settingsStore,
            folders: folders,
            exchange: exchange,
            storageFactory: storageFactory,
            initialFile: initialFile,
            reader: reader,
            now: now,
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
