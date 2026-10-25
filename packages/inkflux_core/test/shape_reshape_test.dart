// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:inkflux_core/inkflux_core.dart';
import 'package:test/test.dart';

import 'corpus.dart';

NoteEditor open() {
  final bytes = corpusBytes('synthetic-minimal.onf');
  final doc = (loadDocument(
    bytes,
    confirmedNewerMajor: true,
  ) as LoadedDocument).document;
  return NoteEditor(doc, bytes);
}

ShapeElement rectangle(int id) => ShapeElement(
  id: id,
  tool: PenTool.ballpoint,
  sourceToolType: 0,
  color: InkColor.black,
  baseWidth: 40,
  geometry: const RectangleGeometry(
    cx: 5000,
    cy: 5000,
    width: 2000,
    height: 1000,
    rotation: 0,
  ),
);

List<Ink> inkOf(NoteEditor e) => [for (final l in e.pages[0].layers) ...l.ink];

void main() {
  test('reshaping is one step that keeps everything but the geometry', () {
    final e = open();
    final r = rectangle(1);
    e.addInk(0, r);
    final changed = e.reshapeInk(
      0,
      r,
      const RectangleGeometry(
        cx: 6000,
        cy: 5000,
        width: 4000,
        height: 1000,
        rotation: 0,
      ),
    )!;
    expect(changed.id, r.id);
    expect(changed.baseWidth, r.baseWidth);
    expect((changed.geometry as RectangleGeometry).width, 4000);
    expect(inkOf(e).single, same(changed));
    e.undo();
    expect(inkOf(e).single, same(r));
    e.redo();
    expect(inkOf(e).single, same(changed));
  });

  test('a drag of reshapes in a group is one step', () {
    final e = open();
    final r = rectangle(1);
    e.addInk(0, r);
    e.beginGroup('Reshape');
    var s = r;
    for (var w = 2100; w <= 2500; w += 100) {
      s = e.reshapeInk(
        0,
        s,
        RectangleGeometry(
          cx: 5000,
          cy: 5000,
          width: w,
          height: 1000,
          rotation: 0,
        ),
      )!;
    }
    e.endGroup();
    expect((s.geometry as RectangleGeometry).width, 2500);
    e.undo();
    expect(inkOf(e).single, same(r));
    e.undo();
    expect(inkOf(e), isEmpty);
  });

  test('ink that is not on the page cannot be reshaped', () {
    final e = open();
    expect(
      e.reshapeInk(
        0,
        rectangle(9),
        const RectangleGeometry(cx: 1, cy: 1, width: 1, height: 1, rotation: 0),
      ),
      isNull,
    );
  });

  test('changing colour and width is one step, also for a slider drag', () {
    final e = open();
    final a = rectangle(1);
    final b = rectangle(2);
    e.addInk(0, a);
    e.addInk(0, b);
    final red = InkColor(200, 0, 0, 255);
    var sel = e.changeInk(
      0,
      [a, b],
      (i) => i.withStyle(color: red),
      label: 'Style',
    );
    expect(sel.map((i) => i.color), [red, red]);
    e.beginGroup('Style');
    for (var w = 50; w <= 90; w += 10) {
      sel = e.changeInk(
        0,
        sel,
        (i) => i.withStyle(baseWidth: w),
        label: 'Style',
      );
    }
    e.endGroup();
    expect(inkOf(e).map((i) => i.baseWidth), [90, 90]);
    expect(inkOf(e).map((i) => i.id), [1, 2]);
    e.undo();
    expect(inkOf(e).map((i) => i.baseWidth), [40, 40]);
    expect(inkOf(e).map((i) => i.color), [red, red]);
    e.undo();
    expect(inkOf(e).first, same(a));
    expect(inkOf(e).last, same(b));
  });

  test('a stroke keeps its points when its style changes', () {
    final s = Stroke(
      id: 3,
      tool: PenTool.pencil,
      sourceToolType: 0,
      color: InkColor.black,
      baseWidth: 40,
      points: [
        for (var i = 0; i < 3; i++)
          StrokePoint(x: i * 10, y: 0, pressure: 100, timestamp: i),
      ],
    );
    final t = s.withStyle(baseWidth: 80) as Stroke;
    expect(t.baseWidth, 80);
    expect(t.points, s.points);
    expect(t.tool, PenTool.pencil);
  });
}
