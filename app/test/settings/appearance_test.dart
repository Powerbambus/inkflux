// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/settings/app_settings.dart';

import '../library/helpers.dart';

void main() {
  ThemeMode appThemeMode(WidgetTester tester) =>
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode!;

  testWidgets('the theme setting changes the app and is saved', (tester) async {
    final store = await pumpApp(tester, storage: newStorage());
    expect(appThemeMode(tester), ThemeMode.light);

    await tester.tap(find.byTooltip('Settings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();

    expect(appThemeMode(tester), ThemeMode.dark);
    expect(store.settings.appearance.theme, ThemePreference.dark);
  });

  testWidgets('a saved theme is applied at start', (tester) async {
    await pumpApp(
      tester,
      storage: newStorage(),
      settings: configuredSettings.copyWith(
        appearance: const AppearanceSettings(theme: ThemePreference.dark),
      ),
    );
    expect(appThemeMode(tester), ThemeMode.dark);
  });
}
