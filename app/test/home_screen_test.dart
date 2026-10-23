// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/main.dart';

void main() {
  testWidgets('shows the app name and an English button', (tester) async {
    await tester.pumpWidget(const InkFluxApp(locale: Locale('en')));
    await tester.pumpAndSettle();
    expect(find.text('InkFlux'), findsOneWidget);
    expect(find.text('Open file'), findsOneWidget);
  });

  testWidgets('shows the German translation', (tester) async {
    await tester.pumpWidget(const InkFluxApp(locale: Locale('de')));
    await tester.pumpAndSettle();
    expect(find.text('Datei öffnen'), findsOneWidget);
    expect(find.text('Open file'), findsNothing);
  });

  testWidgets('follows the system language', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('de', 'DE')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(const InkFluxApp());
    await tester.pumpAndSettle();
    expect(find.text('Datei öffnen'), findsOneWidget);
  });

  testWidgets('falls back to English for other languages', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('fr')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await tester.pumpWidget(const InkFluxApp());
    await tester.pumpAndSettle();
    expect(find.text('Open file'), findsOneWidget);
  });

  testWidgets('the button can be tapped', (tester) async {
    await tester.pumpWidget(const InkFluxApp(locale: Locale('en')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
  });
}
