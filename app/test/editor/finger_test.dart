// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/editor_viewport.dart';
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
}
