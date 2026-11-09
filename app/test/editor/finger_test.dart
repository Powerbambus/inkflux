// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/editor_viewport.dart';
import 'package:inkflux/editor/tool_store.dart';
import 'package:inkflux_core/inkflux_core.dart';

import 'editor_screen_test.dart';

NoteEditor editorOf(WidgetTester tester) =>
    tester.widget<EditorViewport>(find.byType(EditorViewport)).editor;

List<TextElement> textsOnPage(WidgetTester tester) => [
  for (final l in editorOf(tester).pages[0].layers) ...l.texts,
];

Future<TestGesture> finger(WidgetTester tester, Offset at) =>
    tester.startGesture(at, kind: PointerDeviceKind.touch);

Offset onScreen(WidgetTester tester, TextElement t, double fx, double fy) {
  final state = tester.state<EditorViewportState>(find.byType(EditorViewport));
  return tester.getTopLeft(find.byType(EditorViewport)) +
      state.pageToScreen(0, Offset(t.x + t.width * fx, t.y + t.height * fy));
}

void main() {
  late Harness h;

  Future<void> start(WidgetTester tester) async {
    h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
  }

  testWidgets('a finger with the text tool places and edits text', (
    tester,
  ) async {
    await start(tester);
    await pickTool(tester, 'text');
    final g = await finger(tester, onPage(tester, 150, 200));
    await g.up();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('text-field')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('text-field')), 'Finger');
    await tester.pump();
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    expect(textsOnPage(tester).single.content, 'Finger');
    // A tap of the finger on it edits it again.
    final t = textsOnPage(tester).single;
    final g2 = await finger(tester, onScreen(tester, t, 0.3, 0.5));
    await g2.up();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('text-field')), findsOneWidget);
  });

  testWidgets('a finger selects and moves with the select tool', (
    tester,
  ) async {
    await start(tester);
    await pickTool(tester, 'text');
    final g = await finger(tester, onPage(tester, 150, 200));
    await g.up();
    await tester.pump();
    await tester.enterText(find.byKey(const Key('text-field')), 'Move me');
    await tester.pump();
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    final t = textsOnPage(tester).single;
    await pickTool(tester, 'select');
    await tester.tap(find.byKey(const Key('finger-toggle')));
    await tester.pump();
    // A tap selects.
    final tap = await finger(tester, onScreen(tester, t, 0.5, 0.5));
    await tap.up();
    await tester.pump();
    expect(find.text('1 element selected'), findsOneWidget);
    // A drag moves.
    final from = onScreen(tester, t, 0.5, 0.5);
    final drag = await finger(tester, from);
    for (var i = 1; i <= 5; i++) {
      await drag.moveTo(from + Offset(12.0 * i, 8.0 * i));
    }
    await drag.up();
    await tester.pump();
    final moved = textsOnPage(tester).single;
    expect(moved.x, greaterThan(t.x));
    expect(moved.y, greaterThan(t.y));
    // A lasso with the finger selects, too.
    await tester.tap(find.byKey(const Key('selection-clear')));
    await tester.pump();
    final area = tester.getRect(find.byType(EditorViewport));
    final lasso = await finger(tester, area.topLeft + const Offset(30, 30));
    for (final p in [
      area.topRight + const Offset(-30, 30),
      area.bottomRight - const Offset(30, 30),
      area.bottomLeft + const Offset(30, -30),
    ]) {
      await lasso.moveTo(p);
    }
    await lasso.up();
    await tester.pump();
    expect(find.text('1 element selected'), findsOneWidget);
  });

  Future<TextElement> placeText(WidgetTester tester) async {
    await pickTool(tester, 'text');
    final g = await finger(tester, onPage(tester, 150, 200));
    await g.up();
    await tester.pump();
    await tester.enterText(find.byKey(const Key('text-field')), 'Stay');
    await tester.pump();
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    return textsOnPage(tester).single;
  }

  testWidgets('in pen mode a finger does not select', (tester) async {
    await start(tester);
    final t = await placeText(tester);
    await pickTool(tester, 'select');
    final tap = await finger(tester, onScreen(tester, t, 0.5, 0.5));
    await tap.up();
    await tester.pump();
    expect(find.byKey(const Key('selection-bar')), findsNothing);
    final area = tester.getRect(find.byType(EditorViewport));
    final lasso = await finger(tester, area.topLeft + const Offset(30, 30));
    for (final p in [
      area.topRight + const Offset(-30, 30),
      area.bottomRight - const Offset(30, 30),
      area.bottomLeft + const Offset(30, -30),
    ]) {
      await lasso.moveTo(p);
    }
    await lasso.up();
    await tester.pump();
    expect(find.byKey(const Key('selection-bar')), findsNothing);
  });

  testWidgets('with a selection a finger scrolls outside it, moves inside', (
    tester,
  ) async {
    await start(tester);
    final t = await placeText(tester);
    await pickTool(tester, 'select');
    // Select with the stylus.
    final at = onScreen(tester, t, 0.5, 0.5);
    final pen = await tester.startGesture(at, kind: PointerDeviceKind.stylus);
    await pen.up();
    await tester.pump();
    expect(find.text('1 element selected'), findsOneWidget);
    final state = tester.state<EditorViewportState>(
      find.byType(EditorViewport),
    );
    // A finger on the selection moves it.
    final inside = onScreen(tester, t, 0.5, 0.5);
    final drag = await finger(tester, inside);
    for (var i = 1; i <= 5; i++) {
      await drag.moveTo(inside - Offset(10.0 * i, 8.0 * i));
    }
    await drag.up();
    await tester.pump();
    expect(textsOnPage(tester).single.x, lessThan(t.x));
    final moved = textsOnPage(tester).single;
    // Zoom in so that the page can be scrolled (far from the selection).
    final c = onPage(tester, 450, 650);
    final a = await finger(tester, c - const Offset(20, 0));
    final b = await finger(tester, c + const Offset(20, 0));
    await a.moveTo(c - const Offset(80, 0));
    await b.moveTo(c + const Offset(80, 0));
    await a.up();
    await b.up();
    await tester.pump();
    expect(state.zoom, greaterThan(1));
    expect(find.text('1 element selected'), findsOneWidget);
    // A finger away from the selection scrolls the page.
    final origin = state.pageToScreen(0, Offset.zero);
    final from = onPage(tester, 400, 600);
    final scroll = await finger(tester, from);
    for (var i = 1; i <= 5; i++) {
      await scroll.moveTo(from + Offset(0, -20.0 * i));
    }
    await scroll.up();
    await tester.pump();
    expect(state.pageToScreen(0, Offset.zero), isNot(origin));
    expect(find.text('1 element selected'), findsOneWidget);
    expect(textsOnPage(tester).single.y, moved.y);
  });

  testWidgets('in pen mode a tap beside the selection drops it', (
    tester,
  ) async {
    await start(tester);
    final t = await placeText(tester);
    await pickTool(tester, 'select');
    final at = onScreen(tester, t, 0.5, 0.5);
    final pen = await tester.startGesture(at, kind: PointerDeviceKind.stylus);
    await pen.up();
    await tester.pump();
    expect(find.text('1 element selected'), findsOneWidget);
    // A finger that scrolls keeps it.
    final from = onPage(tester, 400, 600);
    final scroll = await finger(tester, from);
    await scroll.moveTo(from + const Offset(0, -60));
    await scroll.up();
    await tester.pump();
    expect(find.text('1 element selected'), findsOneWidget);
    // A tap of a finger drops it.
    final tap = await finger(tester, onPage(tester, 400, 600));
    await tap.up();
    await tester.pump();
    expect(find.byKey(const Key('selection-bar')), findsNothing);
  });

  testWidgets('a scroll glides on, and a new finger stops it', (tester) async {
    await start(tester);
    final state = tester.state<EditorViewportState>(
      find.byType(EditorViewport),
    );
    // Zoom in so that the page can be scrolled.
    final c = tester.getCenter(find.byType(EditorViewport));
    final a = await finger(tester, c - const Offset(20, 0));
    final b = await finger(tester, c + const Offset(20, 0));
    await a.moveTo(c - const Offset(120, 0));
    await b.moveTo(c + const Offset(120, 0));
    await a.up();
    await b.up();
    await tester.pump(const Duration(seconds: 3));
    final from = c + const Offset(0, 100);
    final g = await finger(tester, from);
    for (var i = 1; i <= 6; i++) {
      await g.moveTo(
        from + Offset(0, 25.0 * i),
        timeStamp: Duration(milliseconds: 10 * i),
      );
    }
    final atRelease = state.pageToScreen(0, Offset.zero);
    await g.up(timeStamp: const Duration(milliseconds: 70));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final gliding = state.pageToScreen(0, Offset.zero);
    expect(gliding.dy, greaterThan(atRelease.dy));
    // A finger on the page stops the glide.
    final stop = await finger(tester, c);
    await tester.pump();
    final stopped = state.pageToScreen(0, Offset.zero);
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(state.pageToScreen(0, Offset.zero), stopped);
    await stop.up();
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('two fingers move and zoom with the select tool', (tester) async {
    await start(tester);
    await pickTool(tester, 'select');
    final state = tester.state<EditorViewportState>(
      find.byType(EditorViewport),
    );
    final zoom = state.zoom;
    final center = tester.getCenter(find.byType(EditorViewport));
    final a = await finger(tester, center - const Offset(40, 0));
    final b = await finger(tester, center + const Offset(40, 0));
    await a.moveTo(center - const Offset(100, 0));
    await b.moveTo(center + const Offset(100, 0));
    await a.up();
    await b.up();
    await tester.pump();
    expect(state.zoom, greaterThan(zoom));
    // Nothing was selected by the first finger.
    expect(find.byKey(const Key('selection-bar')), findsNothing);
  });

  testWidgets('a finger with the pen still moves the page, not draws', (
    tester,
  ) async {
    await start(tester);
    final before = await h.inkInStorage();
    final g = await finger(tester, onPage(tester, 200, 200));
    await g.moveTo(onPage(tester, 260, 280));
    await g.up();
    await tester.pump();
    expect(editorOf(tester).hasUnsavedChanges, isFalse);
    expect(before, 0);
  });

  testWidgets('the toolbar button lets a finger draw with the pens', (
    tester,
  ) async {
    await start(tester);
    final toggle = find.byKey(const Key('finger-toggle'));
    expect(toggle, findsOneWidget);
    // Off: a finger moves the page.
    final g = await finger(tester, onPage(tester, 200, 200));
    await g.moveTo(onPage(tester, 300, 260));
    await g.up();
    await tester.pump();
    expect(editorOf(tester).hasUnsavedChanges, isFalse);
    // On: it draws, and the button says so.
    await tester.tap(toggle);
    await tester.pump();
    final d = await finger(tester, onPage(tester, 200, 200));
    for (var i = 1; i <= 5; i++) {
      await d.moveTo(onPage(tester, 200 + 40.0 * i, 200 + 20.0 * i));
    }
    await d.up();
    await tester.pump();
    expect(editorOf(tester).hasUnsavedChanges, isTrue);
    // Off again.
    await tester.tap(toggle);
    await tester.pump();
    final before = editorOf(tester).history.canUndo;
    final e = await finger(tester, onPage(tester, 200, 400));
    await e.moveTo(onPage(tester, 300, 460));
    await e.up();
    await tester.pump();
    expect(editorOf(tester).history.canUndo, before);
  });

  testWidgets('the choice is kept with the other tool settings', (
    tester,
  ) async {
    final store = MemoryToolStore();
    h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h, toolStore: store);
    await tester.tap(find.byKey(const Key('finger-toggle')));
    await tester.pump(const Duration(seconds: 1));
    expect((store.json! as Map)['finger_draws'], true);
  });
}
