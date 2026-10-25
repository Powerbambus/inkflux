// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/editor_screen.dart';
import 'package:inkflux/editor/editor_viewport.dart';
import 'package:inkflux/editor/tool_state.dart';
import 'package:inkflux_core/inkflux_core.dart';

import 'editor_screen_test.dart';
import 'pages_test.dart' show chooseFromMenu;

EditorViewportState viewport(WidgetTester tester) =>
    tester.state<EditorViewportState>(find.byType(EditorViewport));

NoteEditor editorOf(WidgetTester tester) =>
    tester.widget<EditorViewport>(find.byType(EditorViewport)).editor;

void main() {
  late Harness h;

  Future<void> start(WidgetTester tester, {Size? size}) async {
    h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h, size: size ?? const Size(1000, 1400));
  }

  group('laser pointer', () {
    testWidgets('it shows a tail and a dot, and changes nothing', (
      tester,
    ) async {
      await start(tester);
      await pickTool(tester, 'laser');
      final g = await tester.startGesture(
        onPage(tester, 200, 200),
        kind: PointerDeviceKind.stylus,
      );
      for (var i = 1; i <= 5; i++) {
        await g.moveTo(onPage(tester, 200 + 40.0 * i, 200 + 20.0 * i));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(viewport(tester).laserShown, isTrue);
      expect(viewport(tester).laserTrailLength, greaterThan(3));
      await g.up();
      await tester.pump();
      expect(editorOf(tester).hasUnsavedChanges, isFalse);
      expect(editorOf(tester).canUndo, isFalse);
    });

    testWidgets('after the pointer stopped the tail and the dot fade away', (
      tester,
    ) async {
      await start(tester);
      await pickTool(tester, 'laser');
      final g = await tester.startGesture(
        onPage(tester, 200, 200),
        kind: PointerDeviceKind.stylus,
      );
      await g.moveTo(onPage(tester, 300, 260));
      await tester.pump(const Duration(milliseconds: 16));
      await g.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(viewport(tester).laserShown, isTrue);
      expect(viewport(tester).laserTrailLength, greaterThan(0));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 16));
      expect(viewport(tester).laserTrailLength, 0);
      expect(viewport(tester).laserShown, isFalse);
      // Nothing keeps the frames going.
      await tester.pumpAndSettle();
    });

    testWidgets('a finger works the pointer, two fingers move and zoom', (
      tester,
    ) async {
      await start(tester);
      await pickTool(tester, 'laser');
      final one = await tester.startGesture(
        onPage(tester, 300, 300),
        kind: PointerDeviceKind.touch,
      );
      await one.moveTo(onPage(tester, 340, 330));
      await tester.pump(const Duration(milliseconds: 16));
      expect(viewport(tester).laserShown, isTrue);
      await one.up();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 16));

      final zoom = viewport(tester).zoom;
      final a = await tester.startGesture(
        onPage(tester, 300, 400),
        kind: PointerDeviceKind.touch,
      );
      final b = await tester.startGesture(
        onPage(tester, 400, 400),
        kind: PointerDeviceKind.touch,
      );
      await a.moveTo(onPage(tester, 200, 400));
      await b.moveTo(onPage(tester, 500, 400));
      await a.up();
      await b.up();
      await tester.pump();
      expect(viewport(tester).zoom, greaterThan(zoom));
      expect(editorOf(tester).hasUnsavedChanges, isFalse);
    });

    testWidgets('a mouse over the page shows the pointer without a click', (
      tester,
    ) async {
      await start(tester);
      await pickTool(tester, 'laser');
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: onPage(tester, 100, 100));
      await mouse.moveTo(onPage(tester, 160, 140));
      await tester.pump(const Duration(milliseconds: 16));
      expect(viewport(tester).laserShown, isTrue);
      await mouse.removePointer();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 16));
    });

    testWidgets('it works on a page that cannot be edited', (tester) async {
      h = await Harness.create('synthetic-faulty-pages.onf');
      await pumpEditor(tester, h);
      await pickTool(tester, 'laser');
      final g = await tester.startGesture(
        onPage(tester, 200, 200),
        kind: PointerDeviceKind.stylus,
      );
      await g.moveTo(onPage(tester, 260, 240));
      await tester.pump(const Duration(milliseconds: 16));
      expect(viewport(tester).laserShown, isTrue);
      await g.up();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 16));
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('its colour and size come from the toolbar', (tester) async {
      await start(tester);
      await pickTool(tester, 'laser');
      final tools = tester
          .widget<EditorViewport>(find.byType(EditorViewport))
          .tools;
      expect(tools.colorOf(EditorTool.laser)!.red, 229);
      expect(tools.widthOf(EditorTool.laser), 9);
      await tester.tap(find.byKey(const Key('width-2')));
      await tester.tap(find.byKey(Key('swatch-${penPaletteBlue()}')));
      await tester.pump();
      expect(tools.widthOf(EditorTool.laser), 14);
      expect(tools.colorOf(EditorTool.laser)!.blue, 232);
      // The pen keeps its own colour.
      expect(tools.colorOf(EditorTool.ballpoint)!.red, isNot(53));
      // The toolbar keeps its shape.
      expect(find.byKey(const Key('width-2')), findsOneWidget);
    });
  });

  group('fullscreen', () {
    testWidgets('the bars go, the page and a way back stay', (tester) async {
      await start(tester);
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byKey(const Key('page-strip')), findsOneWidget);
      await tester.tap(find.byKey(const Key('fullscreen-button')));
      await tester.pump();
      expect(find.byType(AppBar), findsNothing);
      expect(find.byKey(const Key('page-strip')), findsNothing);
      expect(find.byType(EditorViewport), findsOneWidget);
      // The tools float at the bottom, as on a phone.
      expect(find.byKey(const Key('tool-pen')), findsOneWidget);
      expect(find.byKey(const Key('tool-laser')), findsOneWidget);
      expect(find.byKey(const Key('fullscreen-exit')), findsOneWidget);
      await tester.tap(find.byKey(const Key('fullscreen-exit')));
      await tester.pump();
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byKey(const Key('page-strip')), findsOneWidget);
      expect(find.byKey(const Key('fullscreen-exit')), findsNothing);
    });

    testWidgets('F11 and Escape switch it, Back leaves it first', (
      tester,
    ) async {
      await start(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      expect(find.byType(AppBar), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      expect(find.byType(AppBar), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byType(AppBar), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      // The back button asks the route of the screen, which is the one
      // that holds the editor.
      await tester
          .state<NavigatorState>(find.byType(Navigator).last)
          .maybePop();
      await tester.pump();
      // Back brought the bars back and did not leave the note.
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(EditorScreen), findsOneWidget);
    });

    testWidgets('on a phone the menu enters it', (tester) async {
      await start(tester, size: const Size(390, 844));
      await chooseFromMenu(tester, 'Fullscreen');
      await tester.pump();
      expect(find.byType(AppBar), findsNothing);
      expect(find.byKey(const Key('fullscreen-exit')), findsOneWidget);
      expect(find.byKey(const Key('tool-pen')), findsOneWidget);
    });

    testWidgets('a text that is edited ends when fullscreen starts', (
      tester,
    ) async {
      await start(tester);
      await pickTool(tester, 'text');
      final g = await tester.startGesture(
        onPage(tester, 150, 200),
        kind: PointerDeviceKind.stylus,
      );
      await g.up();
      await tester.pump();
      await tester.pump();
      await tester.enterText(find.byKey(const Key('text-field')), 'Slide');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      expect(find.byKey(const Key('text-field')), findsNothing);
      expect(
        [for (final l in editorOf(tester).pages[0].layers) ...l.texts]
            .single
            .content,
        'Slide',
      );
    });

    testWidgets('the laser works in fullscreen', (tester) async {
      await start(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pump();
      await tester.tap(find.byKey(const Key('tool-laser')));
      await tester.pump();
      final g = await tester.startGesture(
        onPage(tester, 200, 300),
        kind: PointerDeviceKind.touch,
      );
      await g.moveTo(onPage(tester, 260, 320));
      await tester.pump(const Duration(milliseconds: 16));
      expect(viewport(tester).laserShown, isTrue);
      await g.up();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(milliseconds: 16));
    });
  });
}

String penPaletteBlue() => 'ff3548e8';
