// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux_core/inkflux_core.dart';

import 'package:inkflux/editor/tool_state.dart';

import 'editor_screen_test.dart';
import 'pages_test.dart' show settleSave;

/// A lasso around the stroke that `drag` draws.
Future<void> lasso(WidgetTester tester) async {
  final g = await tester.startGesture(
    onPage(tester, 100, 100),
    kind: PointerDeviceKind.stylus,
  );
  for (final p in const [
    Offset(700, 100),
    Offset(700, 500),
    Offset(100, 500),
  ]) {
    await g.moveTo(onPage(tester, p.dx, p.dy));
  }
  await g.up();
  await tester.pump();
}

Future<int> firstX(Harness h) async {
  final read = await h.storage.read(notePath);
  final doc = (loadDocument(read.bytes) as LoadedDocument).document;
  final stroke = doc.pages[0].content!.layers.last.ink.single as Stroke;
  return stroke.points.first.x;
}

void main() {
  testWidgets('the toolbar keeps its shape with the select tool', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    final before = tester.getSize(find.byKey(const Key('tool-pen')));
    final swatches = find.byKey(
      Key('swatch-${penPalette[1].argb.toRadixString(16)}'),
    );
    final at = tester.getCenter(swatches);
    await pickTool(tester, 'select');
    expect(tester.getSize(find.byKey(const Key('tool-pen'))), before);
    expect(tester.getCenter(swatches), at);
  });

  testWidgets('a lasso selects ink and a drag inside moves it', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(tester);
    await settleSave(tester);
    final before = await firstX(h);

    await pickTool(tester, 'select');
    expect(find.byKey(const Key('selection-bar')), findsNothing);
    await lasso(tester);
    expect(find.text('1 element selected'), findsOneWidget);

    // The stroke goes from (200, 200) to (500, 300); move from inside.
    await drag(
      tester,
      from: const Offset(350, 250),
      to: const Offset(450, 250),
    );
    await settleSave(tester);
    expect(await firstX(h), greaterThan(before));
    // The selection stays, on the moved ink.
    expect(find.text('1 element selected'), findsOneWidget);

    // One undo takes the whole drag back.
    await tester.tap(
      find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Undo'),
    );
    await settleSave(tester);
    expect(await firstX(h), before);
    expect(find.text('1 element selected'), findsNothing);
  });

  testWidgets('the selection is deleted with its button', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(tester);
    await pickTool(tester, 'select');
    await lasso(tester);
    await tester.tap(find.byKey(const Key('selection-delete')));
    await tester.pump();
    await settleSave(tester);
    expect(await h.inkInStorage(), 0);
    expect(find.text('1 element selected'), findsNothing);
  });

  testWidgets('a tap selects the ink under it, a tap beside clears', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(tester);
    await pickTool(tester, 'select');
    Future<void> tap(Offset at) async {
      final g = await tester.startGesture(
        onPage(tester, at.dx, at.dy),
        kind: PointerDeviceKind.stylus,
      );
      await g.up();
      await tester.pump();
    }

    await tap(const Offset(350, 250));
    expect(find.text('1 element selected'), findsOneWidget);
    await tap(const Offset(650, 600));
    expect(find.text('1 element selected'), findsNothing);
  });

  testWidgets('leaving the select tool ends the selection', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(tester);
    await pickTool(tester, 'select');
    await lasso(tester);
    expect(find.byKey(const Key('selection-bar')), findsOneWidget);
    await pickTool(tester, 'pen');
    expect(find.text('1 element selected'), findsNothing);
  });
}
