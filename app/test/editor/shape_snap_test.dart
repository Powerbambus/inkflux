// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Ink;
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux_core/inkflux_core.dart';

import 'editor_screen_test.dart';
import 'pages_test.dart' show settleSave;

/// Moves the pen along the closed rectangle (l, t) to (r, b) in steps.
Future<void> traceRectangle(
  WidgetTester tester,
  TestGesture g, {
  double l = 200,
  double t = 300,
  double r = 500,
  double b = 500,
}) async {
  Future<void> side(double x1, double y1, double x2, double y2) async {
    for (var i = 1; i <= 10; i++) {
      await g.moveTo(
        onPage(tester, x1 + (x2 - x1) * i / 10, y1 + (y2 - y1) * i / 10),
      );
    }
  }

  await side(l, t, r, t);
  await side(r, t, r, b);
  await side(r, b, l, b);
  await side(l, b, l, t);
}

Future<List<Ink>> savedInk(Harness h) async {
  final read = await h.storage.read(notePath);
  final doc = (loadDocument(read.bytes) as LoadedDocument).document;
  return [for (final l in doc.pages[0].content!.layers) ...l.ink];
}

Future<TestGesture> startRectangle(
  WidgetTester tester, {
  double top = 300,
}) async {
  final g = await tester.startGesture(
    onPage(tester, 200, top),
    kind: PointerDeviceKind.stylus,
  );
  await traceRectangle(tester, g, t: top, b: top + 200);
  return g;
}

void main() {
  testWidgets('holding the pen at the end of a stroke makes a shape', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    final g = await startRectangle(tester);
    // A short rest is enough.
    await tester.pump(const Duration(milliseconds: 400));
    await g.up();
    await tester.pump();
    await settleSave(tester);
    final ink = await savedInk(h);
    expect(ink, hasLength(1));
    expect(ink.single, isA<ShapeElement>());
    // As wide as the pen (no pressure here: the full width).
    expect(ink.single.baseWidth, 40);
    expect((ink.single as ShapeElement).geometry, isA<RectangleGeometry>());
  });

  testWidgets('a stroke that is not held stays a stroke', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    final g = await startRectangle(tester);
    await tester.pump(const Duration(milliseconds: 200));
    await g.up();
    await tester.pump();
    await settleSave(tester);
    expect((await savedInk(h)).single, isA<Stroke>());
  });

  testWidgets('a held stroke that is no shape stays a stroke', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    final g = await tester.startGesture(
      onPage(tester, 200, 300),
      kind: PointerDeviceKind.stylus,
    );
    var up = true;
    for (var i = 0; i < 30; i++) {
      up = !up;
      await g.moveTo(onPage(tester, 200 + (i * 37) % 160, up ? 300 : 360));
    }
    await tester.pump(const Duration(milliseconds: 700));
    await g.up();
    await tester.pump();
    await settleSave(tester);
    expect((await savedInk(h)).single, isA<Stroke>());
  });

  testWidgets('moving on after the snap resizes the shape', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    // The first one is left as it is.
    final plain = await startRectangle(tester, top: 800);
    await tester.pump(const Duration(milliseconds: 700));
    await plain.up();
    // The second one is pulled out at its top left corner, where the pen is.
    final g = await startRectangle(tester);
    await tester.pump(const Duration(milliseconds: 700));
    await g.moveTo(onPage(tester, 100, 200));
    await g.up();
    await tester.pump();
    await settleSave(tester);
    final ink = await savedInk(h);
    expect(ink, hasLength(2));
    final small = (ink[0] as ShapeElement).geometry as RectangleGeometry;
    final big = (ink[1] as ShapeElement).geometry as RectangleGeometry;
    expect(big.width, greaterThan(small.width));
    expect(big.height, greaterThan(small.height));
  });

  testWidgets('the shape is one undo step', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    final g = await startRectangle(tester);
    await tester.pump(const Duration(milliseconds: 700));
    await g.up();
    await tester.pump();
    await tester.tap(find.byTooltip('Undo'));
    await settleSave(tester);
    expect(await savedInk(h), isEmpty);
  });

  testWidgets('the switch turns snapping off', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await pickTool(tester, 'pen'); // selected: opens the settings
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('shape-snap-switch')));
    await tester.pump();
    await tester.tapAt(const Offset(500, 100)); // close the sheet
    await tester.pumpAndSettle();
    final g = await startRectangle(tester);
    await tester.pump(const Duration(milliseconds: 700));
    await g.up();
    await tester.pump();
    await settleSave(tester);
    expect((await savedInk(h)).single, isA<Stroke>());
  });

  testWidgets('a selected shape is resized with its handles', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    final g = await startRectangle(tester);
    await tester.pump(const Duration(milliseconds: 700));
    await g.up();
    await tester.pump();
    await settleSave(tester);
    final before =
        ((await savedInk(h)).single as ShapeElement).geometry
            as RectangleGeometry;

    await pickTool(tester, 'select');
    final tap = await tester.startGesture(
      onPage(tester, 200, 300),
      kind: PointerDeviceKind.stylus,
    );
    await tap.up();
    await tester.pump();
    expect(find.text('1 element selected'), findsOneWidget);

    // The bottom right handle is at (500, 500).
    final handle = await tester.startGesture(
      onPage(tester, 500, 500),
      kind: PointerDeviceKind.stylus,
    );
    await handle.moveTo(onPage(tester, 600, 560));
    await handle.up();
    await tester.pump();
    await settleSave(tester);
    final after =
        ((await savedInk(h)).single as ShapeElement).geometry
            as RectangleGeometry;
    expect(after.width, greaterThan(before.width));
    expect(after.height, greaterThan(before.height));

    // One undo takes the whole resize back.
    await tester.tap(find.byTooltip('Undo'));
    await settleSave(tester);
    final undone =
        ((await savedInk(h)).single as ShapeElement).geometry
            as RectangleGeometry;
    expect(undone.width, before.width);
  });
}
