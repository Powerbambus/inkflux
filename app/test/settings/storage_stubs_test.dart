// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/settings/app_settings.dart';

import '../library/helpers.dart';

void main() {
  Future<MemorySettingsStore> openSettings(
    WidgetTester tester, {
    AppSettings settings = configuredSettings,
  }) async {
    final store = await pumpApp(
      tester,
      storage: newStorage(),
      settings: settings,
    );
    await tester.tap(find.byTooltip('Settings').first);
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets('switching storage asks first and only calls the stub', (
    tester,
  ) async {
    final store = await openSettings(tester);
    await tester.tap(find.text('Nextcloud'));
    await tester.pumpAndSettle();
    expect(find.text('Switch storage?'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('This is not available yet.'), findsNothing);

    await tester.tap(find.text('Nextcloud'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Switch'));
    await tester.pumpAndSettle();
    expect(find.text('This is not available yet.'), findsOneWidget);
    // The stub changes nothing.
    expect(store.settings.storageMode, StorageMode.local);
  });

  testWidgets('the Use Nextcloud button asks to switch', (tester) async {
    await openSettings(tester);
    final button = find.widgetWithText(FilledButton, 'Use Nextcloud');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Switch storage?'), findsOneWidget);
  });

  testWidgets('Nextcloud fields are saved; the password is not', (
    tester,
  ) async {
    final store = await openSettings(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Server address'),
      'https://cloud.example.org',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(store.settings.nextcloud.serverUrl, 'https://cloud.example.org');

    await tester.ensureVisible(find.widgetWithText(TextField, 'App password'));
    await tester.enterText(
      find.widgetWithText(TextField, 'App password'),
      'secret-app-password',
    );
    await tester.ensureVisible(find.text('Save password'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save password'));
    await tester.pumpAndSettle();
    expect(find.text('This is not available yet.'), findsOneWidget);
    expect(jsonEncode(store.settings.toJson()), isNot(contains('secret')));
  });

  testWidgets('test connection calls the stub', (tester) async {
    await openSettings(tester);
    await tester.ensureVisible(find.text('Test connection'));
    await tester.tap(find.text('Test connection'));
    await tester.pumpAndSettle();
    expect(find.text('This is not available yet.'), findsOneWidget);
  });

  testWidgets('clear cache is visible only in Nextcloud mode', (tester) async {
    await openSettings(tester);
    expect(find.text('Clear cache'), findsNothing);
  });

  testWidgets('clear cache calls the stub in Nextcloud mode', (tester) async {
    await openSettings(
      tester,
      settings: configuredSettings.copyWith(storageMode: StorageMode.nextcloud),
    );
    await tester.ensureVisible(
      find.widgetWithText(OutlinedButton, 'Clear cache'),
    );
    await tester.tap(find.widgetWithText(OutlinedButton, 'Clear cache'));
    await tester.pumpAndSettle();
    expect(find.text('This is not available yet.'), findsOneWidget);
  });

  testWidgets('sync settings are saved', (tester) async {
    final store = await openSettings(tester);
    await tester.tap(find.text('Sync').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manual'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Newer wins'));
    await tester.pumpAndSettle();
    expect(store.settings.sync.mode, SyncMode.manual);
    expect(store.settings.sync.conflict, ConflictBehavior.newerWins);
  });

  testWidgets('About shows the supported ONF version', (tester) async {
    await openSettings(tester);
    await tester.tap(find.text('About'));
    await tester.pumpAndSettle();
    expect(find.text('Supported ONF version 0.5.0'), findsOneWidget);
  });
}
