// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'file_opening.dart';
import 'l10n/app_localizations.dart';
import 'home_screen.dart';

void main(List<String> args) {
  // A file passed on the command line is opened at start.
  runApp(InkFluxApp(initialFile: args.isEmpty ? null : args.first));
}

class InkFluxApp extends StatelessWidget {
  const InkFluxApp({
    super.key,
    this.locale,
    this.initialFile,
    this.reader = readFileFromDisk,
    this.picker = pickFileWithDialog,
  });

  /// A file to open at start.
  final String? initialFile;

  /// Reads file bytes; replaced in tests.
  final FileReader reader;

  /// Shows the file dialog; replaced in tests.
  final FilePicker picker;

  /// Overrides the system language; used by tests.
  final Locale? locale;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      onGenerateTitle: (context) => AppLocalizations.of(context).appName,
      locale: locale,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      localeListResolutionCallback: _resolveLocale,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      ),
      home: HomeScreen(
        initialFile: initialFile,
        reader: reader,
        picker: picker,
      ),
    );
  }
}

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
