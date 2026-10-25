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

Stroke line(int id, int x, int y) => Stroke(
  id: id,
  tool: PenTool.ballpoint,
  sourceToolType: 0,
  color: InkColor.black,
  baseWidth: 40,
  points: [
    for (var i = 0; i < 5; i++)
      StrokePoint(x: x + i * 100, y: y, pressure: 255, timestamp: i * 10),
  ],
);

List<Ink> inkOf(NoteEditor e) => [for (final l in e.pages[0].layers) ...l.ink];

List<(double, double)> box(double l, double t, double r, double b) => [
  (l, t),
  (r, t),
  (r, b),
  (l, b),
];

void main() {
  test('a lasso holds the ink that is mostly inside', () {
    final e = open();
    final a = line(1, 1000, 1000);
    final b = line(2, 5000, 5000);
    e.addInk(0, a);
    e.addInk(0, b);
    expect(e.inkInPolygon(0, box(500, 500, 2000, 1500)), [a]);
    expect(e.inkInPolygon(0, box(0, 0, 9000, 9000)), [a, b]);
    // Half of a stroke inside counts, less does not.
    expect(e.inkInPolygon(0, box(5000, 4000, 5250, 6000)), [b]);
    expect(e.inkInPolygon(0, box(5000, 4000, 5150, 6000)), isEmpty);
    expect(e.inkInPolygon(0, [(0, 0), (10, 10)]), isEmpty);
  });

  test('moving is one step that undo and redo take back and forth', () {
    final e = open();
    final a = line(1, 1000, 1000);
    e.addInk(0, a);
    final moved = e.moveInk(0, [a], 300, -200);
    final m = moved.single as Stroke;
    expect(m.id, a.id);
    expect(m.points.first.x, 1300);
    expect(m.points.first.y, 800);
    expect(m.points.first.timestamp, 0);
    expect(inkOf(e).single, same(m));
    e.undo();
    expect(inkOf(e).single, same(a));
    e.redo();
    expect(inkOf(e).single, same(m));
  });

  test('moving the same ink again in a group merges into one command', () {
    final e = open();
    final a = line(1, 1000, 1000);
    final b = line(2, 3000, 3000);
    e.addInk(0, a);
    e.addInk(0, b);
    e.beginGroup('Move');
    var sel = e.moveInk(0, [a, b], 10, 0);
    sel = e.moveInk(0, sel, 10, 5);
    sel = e.moveInk(0, sel, -3, 5);
    e.endGroup();
    expect([for (final i in sel) (i as Stroke).points.first.x], [1017, 3017]);
    expect([for (final i in sel) (i as Stroke).points.first.y], [1010, 3010]);
    e.undo();
    expect(
      [for (final i in inkOf(e)) (i as Stroke).points.first.x],
      [1000, 3000],
    );
    e.undo(); // the second addInk
    expect(inkOf(e), hasLength(1));
  });

  test('a move reports the old and the new area, also when merged', () {
    final e = open();
    final a = line(1, 1000, 1000);
    e.addInk(0, a);
    final seen = <InkBounds>[];
    final sub = e.changes.listen((c) => seen.add(c.region));
    e.beginGroup('Move');
    var sel = e.moveInk(0, [a], 5000, 0);
    seen.clear();
    sel = e.moveInk(0, sel, 1000, 0);
    e.endGroup();
    final all = seen.reduce((x, y) => x.union(y));
    // The place of the previous step and the new one.
    expect(all.contains(6000, 1000), isTrue);
    expect(all.contains(7000, 1000), isTrue);
    sub.cancel();
  });

  test('shapes move with their geometry', () {
    ShapeElement shape(ShapeGeometry g) => ShapeElement(
      id: 9,
      tool: PenTool.ballpoint,
      sourceToolType: 0,
      color: InkColor.black,
      baseWidth: 40,
      geometry: g,
    );
    final line = shape(const LineGeometry(x1: 0, y1: 0, x2: 10, y2: 20))
        .translated(5, 6);
    expect((line as ShapeElement).geometry, isA<LineGeometry>());
    final l = line.geometry as LineGeometry;
    expect([l.x1, l.y1, l.x2, l.y2], [5, 6, 15, 26]);
    final t = shape(
      const TriangleGeometry(x1: 0, y1: 0, x2: 1, y2: 1, x3: 2, y3: 0),
    ).translated(1, 1);
    expect((t as ShapeElement).geometry, isA<TriangleGeometry>());
    final r = shape(
      const RectangleGeometry(cx: 10, cy: 10, width: 4, height: 6, rotation: 5),
    ).translated(-10, 10);
    final rg = (r as ShapeElement).geometry as RectangleGeometry;
    expect([rg.cx, rg.cy, rg.width, rg.height, rg.rotation], [0, 20, 4, 6, 5]);
    final el = shape(
      const EllipseGeometry(cx: 1, cy: 2, rx: 3, ry: 4, rotation: 0),
    ).translated(1, 1);
    expect(((el as ShapeElement).geometry as EllipseGeometry).cy, 3);
  });

  test('a moved stroke is saved at its new place', () {
    final e = open();
    final a = line(1, 1000, 1000);
    e.addInk(0, a);
    e.moveInk(0, [a], 700, 0);
    final plan = e.prepareSave(now: DateTime.utc(2026))!;
    final doc = (loadDocument(plan.bytes) as LoadedDocument).document;
    final ink = doc.pages[0].content!.layers.last.ink.single as Stroke;
    expect(ink.points.first.x, 1700);
  });
}
