// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/settings/app_settings.dart';
import 'package:inkflux/settings/settings_scope.dart';
import 'package:inkflux/theme/page_inversion.dart';

void main() {
  test('the setting is on by default and survives a round trip', () {
    const a = AppearanceSettings();
    expect(a.invertPagesInDarkMode, isTrue);
    final off = a.copyWith(invertPagesInDarkMode: false);
    expect(
      AppearanceSettings.fromJson(off.toJson()).invertPagesInDarkMode,
      isFalse,
    );
    expect(
      AppearanceSettings.fromJson(<String, Object?>{}).invertPagesInDarkMode,
      isTrue,
    );
  });

  testWidgets('pages are inverted only in a dark theme', (tester) async {
    late bool result;
    Future<void> pump(Brightness b) => tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: b),
        home: SettingsScope(
          child: Builder(
            builder: (c) {
              result = invertPagesOf(c);
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    await pump(Brightness.light);
    expect(result, isFalse);
    await pump(Brightness.dark);
    await tester.pumpAndSettle();
    expect(result, isTrue);
  });
}
