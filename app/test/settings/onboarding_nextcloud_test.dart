// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/l10n/app_localizations.dart';
import 'package:inkflux/settings/app_settings.dart';
import 'package:inkflux/settings/credential_store.dart';
import 'package:inkflux/settings/sync_interfaces.dart';
import 'package:inkflux/theme/app_theme.dart';
import 'package:inkflux/ui/onboarding_screen.dart';

class _Store implements SettingsStore {
  @override
  Future<AppSettings> load() async => const AppSettings();

  @override
  Future<void> save(AppSettings settings) async {}
}

class _Passwords implements CredentialStore {
  String? password;

  @override
  Future<String?> readAppPassword() async => password;

  @override
  Future<void> writeAppPassword(String p) async => password = p;

  @override
  Future<void> deleteAppPassword() async => password = null;
}

class _Switcher implements StorageModeSwitcher {
  final switched = <StorageMode>[];
  Object? failWith;

  @override
  Future<void> switchTo(StorageMode target) async {
    switched.add(target);
    if (failWith != null) throw failWith!;
  }
}

void main() {
  late _Passwords passwords;
  late _Switcher switcher;
  late int deviceContinues;

  Future<void> pump(WidgetTester tester, {bool nextcloud = true}) async {
    // Tall enough that the whole screen is visible without scrolling.
    tester.view
      ..physicalSize = const Size(1000, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    passwords = _Passwords();
    switcher = _Switcher();
    deviceContinues = 0;
    final settings = SettingsController(_Store(), const AppSettings());
    final services = StorageServices(
      credentials: passwords,
      switcher: switcher,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('en'),
        home: OnboardingScreen(
          onContinue: () => deviceContinues++,
          settings: nextcloud ? settings : null,
          services: nextcloud ? services : null,
          onContinueNextcloud: nextcloud
              ? () => services.switcher.switchTo(StorageMode.nextcloud)
              : null,
        ),
      ),
    );
  }

  testWidgets('without the Nextcloud services it is shown as coming later', (
    tester,
  ) async {
    await pump(tester, nextcloud: false);
    expect(find.text('Coming later'), findsOneWidget);
    await tester.tap(find.text('Nextcloud'));
    await tester.pump();
    expect(find.text('Server address'), findsNothing);
  });

  testWidgets('Continue on the device keeps working as before', (tester) async {
    await pump(tester);
    expect(find.text('Coming later'), findsNothing);
    await tester.tap(find.text('Continue'));
    await tester.pump();
    expect(deviceContinues, 1);
    expect(switcher.switched, isEmpty);
  });

  testWidgets('choosing Nextcloud shows its fields, Continue switches', (
    tester,
  ) async {
    await pump(tester);
    await tester.tap(find.text('Nextcloud'));
    await tester.pumpAndSettle();
    expect(find.text('Server address'), findsOneWidget);
    expect(find.text('Use Nextcloud'), findsNothing);

    await tester.enterText(
      find.widgetWithText(TextField, 'App password'),
      'secret',
    );
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(switcher.switched, [StorageMode.nextcloud]);
    expect(deviceContinues, 0);
    // The password that was typed but not saved is saved first.
    expect(passwords.password, 'secret');
  });

  testWidgets('a failed switch says why and stays on the screen', (
    tester,
  ) async {
    await pump(tester);
    switcher.failWith = const StorageActionException(ActionProblem.incomplete);
    await tester.tap(find.text('Nextcloud'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter the server address, user name and app password first.'),
      findsOneWidget,
    );
    expect(find.text('Server address'), findsOneWidget);
  });

  testWidgets('choosing the device again hides the fields', (tester) async {
    await pump(tester);
    await tester.tap(find.text('Nextcloud'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('On this device'));
    await tester.pumpAndSettle();
    expect(find.text('Server address'), findsNothing);
  });
}
