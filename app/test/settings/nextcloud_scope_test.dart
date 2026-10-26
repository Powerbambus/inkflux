// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/l10n/app_localizations.dart';
import 'package:inkflux/settings/app_settings.dart';
import 'package:inkflux/settings/sync_interfaces.dart';
import 'package:inkflux/theme/app_theme.dart';
import 'package:inkflux/ui/nextcloud_folder_picker.dart';
import 'package:inkflux/ui/onboarding_screen.dart';

class _Store implements SettingsStore {
  @override
  Future<AppSettings> load() async => const AppSettings();

  @override
  Future<void> save(AppSettings settings) async {}
}

/// A server with folders, for the picker.
class _Folders implements RemoteFolders {
  _Folders(this.tree);

  final Map<String, List<String>> tree;
  Object? failWith;
  final asked = <String>[];

  @override
  Future<List<String>> folders(String parent) async {
    asked.add(parent);
    if (failWith != null) throw failWith!;
    return tree[parent] ?? [];
  }
}

Widget _app(Widget home) => MaterialApp(
  theme: buildTheme(Brightness.light),
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  locale: const Locale('en'),
  home: home,
);

void main() {
  void tall(WidgetTester tester) {
    tester.view
      ..physicalSize = const Size(1000, 2800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  group('the scope in the Nextcloud card', () {
    late SettingsController settings;
    late _Folders remote;

    Future<void> pump(WidgetTester tester) async {
      tall(tester);
      settings = SettingsController(_Store(), const AppSettings());
      remote = _Folders({
        '': ['Uni', 'Work'],
        'Work': ['Notes'],
      });
      await tester.pumpWidget(
        _app(
          OnboardingScreen(
            onContinue: () {},
            settings: settings,
            services: StorageServices(remoteFolders: remote),
            onContinueNextcloud: () async {},
          ),
        ),
      );
      await tester.tap(find.text('Nextcloud'));
      await tester.pumpAndSettle();
    }

    testWidgets('the InkFlux folder is the default and has a name field', (
      tester,
    ) async {
      await pump(tester);
      expect(settings.value.nextcloud.scope, NextcloudScope.appFolder);
      expect(find.text('Whole Nextcloud'), findsOneWidget);
      expect(find.text('InkFlux folder'), findsOneWidget);
      expect(find.text('Choose specific folders'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Folder on the server'), findsOne);
      expect(find.text('Choose folders…'), findsNothing);
    });

    testWidgets('the whole Nextcloud needs no folder', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Whole Nextcloud'));
      await tester.pumpAndSettle();
      expect(settings.value.nextcloud.scope, NextcloudScope.root);
      expect(
        find.widgetWithText(TextField, 'Folder on the server'),
        findsNothing,
      );
      expect(find.text('Choose folders…'), findsNothing);
    });

    testWidgets('specific folders: empty list, then the picker', (
      tester,
    ) async {
      await pump(tester);
      await tester.tap(find.text('Choose specific folders'));
      await tester.pumpAndSettle();
      expect(settings.value.nextcloud.scope, NextcloudScope.selected);
      expect(find.text('No folders chosen yet.'), findsOneWidget);

      await tester.tap(find.text('Choose folders…'));
      await tester.pumpAndSettle();
      expect(find.text('Uni'), findsOneWidget);
      expect(find.text('Work'), findsOneWidget);

      await tester.tap(find.byType(Checkbox).first); // Uni
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(settings.value.nextcloud.folders, ['Uni']);
      expect(find.widgetWithText(InputChip, 'Uni'), findsOneWidget);
    });

    testWidgets('a chip removes a folder', (tester) async {
      await pump(tester);
      await settings.update(
        (s) => s.copyWith(
          nextcloud: s.nextcloud.copyWith(
            scope: NextcloudScope.selected,
            folders: ['Uni', 'Work'],
          ),
        ),
      );
      await tester.tap(find.text('Whole Nextcloud'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choose specific folders'));
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsNWidgets(2));
      await tester.tap(
        find
            .descendant(
              of: find.widgetWithText(InputChip, 'Uni'),
              matching: find.byType(Icon),
            )
            .last,
      );
      await tester.pumpAndSettle();
      expect(settings.value.nextcloud.folders, ['Work']);
    });
  });

  group('the folder picker', () {
    late _Folders remote;
    List<String>? result;

    Future<void> open(
      WidgetTester tester, {
      List<String> initial = const [],
    }) async {
      tall(tester);
      remote = _Folders({
        '': ['Uni', 'Work'],
        'Work': ['Notes', 'Plans'],
        'Work/Notes': [],
      });
      result = null;
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async => result = await showFolderPicker(
                  context,
                  remote: remote,
                  initial: initial,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('opens subfolders and goes back up', (tester) async {
      await open(tester);
      await tester.tap(find.byTooltip('Open folder').last); // Work
      await tester.pumpAndSettle();
      expect(find.text('/Work'), findsOneWidget);
      expect(find.text('Notes'), findsOneWidget);
      await tester.tap(find.byTooltip('Up'));
      await tester.pumpAndSettle();
      expect(find.text('Uni'), findsOneWidget);
      expect(remote.asked, ['', 'Work', '']);
    });

    testWidgets('a picked folder covers what is inside it', (tester) async {
      await open(tester);
      await tester.tap(find.byType(Checkbox).last); // Work
      await tester.pump();
      await tester.tap(find.byTooltip('Open folder').last);
      await tester.pumpAndSettle();
      final boxes = tester.widgetList<Checkbox>(find.byType(Checkbox));
      expect(
        boxes.every((b) => b.value == true && b.onChanged == null),
        isTrue,
      );
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(result, ['Work']);
    });

    testWidgets('picking a folder drops the ones inside it', (tester) async {
      await open(tester, initial: ['Work/Notes', 'Uni']);
      await tester.tap(find.byType(Checkbox).last); // Work
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(result, ['Uni', 'Work']);
    });

    testWidgets('cancel returns nothing', (tester) async {
      await open(tester);
      await tester.tap(find.byType(Checkbox).first);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(result, isNull);
    });

    testWidgets('a server problem is shown instead of the list', (
      tester,
    ) async {
      tall(tester);
      remote = _Folders({})
        ..failWith = const StorageActionException(ActionProblem.unreachable);
      await tester.pumpWidget(
        _app(
          Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showFolderPicker(
                  context,
                  remote: remote,
                  initial: const [],
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('The server cannot be reached.'), findsOneWidget);
    });
  });
}
