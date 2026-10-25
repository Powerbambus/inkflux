// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/file_opening.dart';
import 'package:inkflux/l10n/app_localizations.dart';
import 'package:inkflux/theme/app_theme.dart';
import 'package:inkflux/render/font_resolver.dart';
import 'package:inkflux/viewer/document_viewport.dart';
import 'package:inkflux_core/inkflux_core.dart';

Uint8List corpus(String name) =>
    File('../testdata/onf/$name').readAsBytesSync();

FileReader readerOf(Map<String, Uint8List> files) =>
    (path) async => files[path] ?? (throw const FileSystemException('no file'));

/// The file the test button opens next.
String? chosen;

late FileReader _reader;

/// A screen with one button that opens [chosen] in the viewer, through the
/// same flow as the library (version confirmation, error dialogs).
Widget app({Locale locale = const Locale('en')}) => MaterialApp(
  locale: locale,
  localizationsDelegates: const [
    AppLocalizations.delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  theme: buildTheme(Brightness.light),
  home: Builder(
    builder: (context) => Scaffold(
      body: Center(
        child: FilledButton(
          onPressed: () => openBytes(
            context,
            () async => chosen == null ? null : _reader(chosen!),
          ),
          child: const Text('Open'),
        ),
      ),
    ),
  ),
);

Future<void> openViaDialog(WidgetTester tester, String name) async {
  chosen = name;
  await tester.tap(find.byType(FilledButton));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    chosen = null;
    _reader = readerOf({
      'pages.onf': corpus('synthetic-faulty-pages.onf'),
      'newer.onf': corpus('synthetic-newer-major.onf'),
      'bad.onf': Uint8List.fromList(List.filled(100, 1)),
      'minimal.onf': corpus('synthetic-minimal.onf'),
    });
  });

  testWidgets('opens a file with a broken page and counts the pages', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await openViaDialog(tester, 'pages.onf');
    expect(find.text('Faulty pages'), findsOneWidget);
    expect(find.text('1 / 5'), findsOneWidget);
    expect(find.byType(CustomPaint), findsWidgets);
  });

  testWidgets('the counter follows the scroll position', (tester) async {
    await tester.pumpWidget(app());
    await openViaDialog(tester, 'pages.onf');

    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    final centre = tester.getCenter(find.byType(DocumentViewport));
    await tester.sendEventToBinding(mouse.hover(centre));
    // The pages are tall; a large scroll reaches the last one.
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, 20000)));
    await tester.pump();
    await tester.pump();
    expect(find.text('5 / 5'), findsOneWidget);
    await tester.sendEventToBinding(mouse.scroll(const Offset(0, -40000)));
    await tester.pump();
    await tester.pump();
    expect(find.text('1 / 5'), findsOneWidget);
  });

  testWidgets('Ctrl and the wheel zoom without errors', (tester) async {
    await tester.pumpWidget(app());
    await openViaDialog(tester, 'minimal.onf');
    final mouse = TestPointer(1, PointerDeviceKind.mouse);
    final centre = tester.getCenter(find.byType(DocumentViewport));
    await tester.sendEventToBinding(mouse.hover(centre));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    for (final dy in [-300.0, -300.0, 900.0, 900.0, 900.0]) {
      await tester.sendEventToBinding(mouse.scroll(Offset(0, dy)));
      await tester.pump();
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pinch and drag are accepted', (tester) async {
    await tester.pumpWidget(app());
    await openViaDialog(tester, 'pages.onf');
    final c = tester.getCenter(find.byType(DocumentViewport));
    final a = await tester.startGesture(c - const Offset(20, 0));
    final b = await tester.startGesture(c + const Offset(20, 0));
    await a.moveBy(const Offset(-60, 0));
    await b.moveBy(const Offset(60, 0));
    await a.up();
    await b.up();
    await tester.drag(find.byType(DocumentViewport), const Offset(0, -200));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows the notices of a file', (tester) async {
    await tester.pumpWidget(app());
    await openViaDialog(tester, 'pages.onf');
    await tester.tap(find.byTooltip('Notices'));
    await tester.pumpAndSettle();
    // Test fonts cannot be Helvetica: a font substitution is reported.
    expect(find.textContaining('Helvetica'), findsOneWidget);
    expect(find.textContaining('Page 1'), findsOneWidget);
  });

  testWidgets('the German translation is used in the viewer', (tester) async {
    await tester.pumpWidget(app(locale: const Locale('de')));
    await openViaDialog(tester, 'pages.onf');
    expect(find.text('1 / 5'), findsOneWidget);
    await tester.tap(find.byTooltip('Hinweise'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Seite 1: Die Schrift „Helvetica“'),
      findsOneWidget,
    );
  });

  testWidgets('a file-level error is reported and nothing opens', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await openViaDialog(tester, 'bad.onf');
    expect(find.text('The file could not be opened'), findsOneWidget);
    expect(find.textContaining('spec section'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
  });

  testWidgets('cancelling the dialog opens nothing', (tester) async {
    await tester.pumpWidget(app());
    chosen = null;
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    expect(find.text('Open'), findsOneWidget);
    expect(find.byType(DocumentViewport), findsNothing);
  });

  testWidgets('a missing file is reported', (tester) async {
    await tester.pumpWidget(app());
    await openViaDialog(tester, 'nothing.onf');
    expect(find.text('The file could not be opened'), findsOneWidget);
    expect(find.textContaining('could not be read'), findsOneWidget);
  });

  group('higher MAJOR version', () {
    testWidgets('declining opens nothing', (tester) async {
      await tester.pumpWidget(app());
      await openViaDialog(tester, 'newer.onf');
      expect(find.text('Newer file version'), findsOneWidget);
      expect(find.textContaining('1.0.0'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Newer file version'), findsNothing);
      expect(find.byType(DocumentViewport), findsNothing);
    });

    testWidgets('confirming opens the file', (tester) async {
      await tester.pumpWidget(app());
      await openViaDialog(tester, 'newer.onf');
      await tester.tap(find.text('Open anyway'));
      await tester.pumpAndSettle();
      expect(find.text('Newer major version'), findsOneWidget);
      expect(find.text('1 / 1'), findsOneWidget);
    });
  });

  group('font substitution', () {
    testWidgets('an unavailable family is reported, a generic is not', (
      tester,
    ) async {
      final resolver = FontResolver();
      expect(
        resolver.isSubstituted(
          const FontRequest('No Such Family', GenericFamily.serif),
        ),
        isTrue,
      );
      expect(
        resolver.isSubstituted(
          const FontRequest('sans-serif', GenericFamily.sansSerif),
        ),
        isFalse,
      );
    });

    testWidgets('one notice per family, with the used generic family', (
      tester,
    ) async {
      final doc = (loadDocument(
        corpus('synthetic-text.onf'),
      ) as LoadedDocument).document;
      final notices = FontResolver().substitutionNotices(doc);
      final names = notices.map((n) => n.requested).toList();
      expect(names, containsAll(['Helvetica', 'No Such Font Family']));
      expect(names.toSet(), hasLength(names.length));
      final serif = notices.firstWhere((n) => n.requested == 'Times New Roman');
      expect(serif.used, 'serif');
    });
  });
}
