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

List<Ink> inkOf(NoteEditor e) => [for (final l in e.pages[0].layers) ...l.ink];

Stroke leaning(int id) => Stroke(
  id: id,
  tool: PenTool.ballpoint,
  sourceToolType: 0,
  color: InkColor.black,
  baseWidth: 40,
  points: const [
    StrokePoint(
      x: 1000,
      y: 1000,
      pressure: 200,
      timestamp: 0,
      tiltX: 0,
      tiltY: -30,
      azimuth: 0,
    ),
    StrokePoint(
      x: 2000,
      y: 1000,
      pressure: 200,
      timestamp: 10,
      tiltX: 0,
      tiltY: -30,
      azimuth: 0,
    ),
  ],
);

void main() {
  group('penAngles', () {
    test('an upright pen has no lean', () {
      final a = penAngles(0.0001, 1);
      expect((a.tiltX, a.tiltY), (0, 0));
    });

    test('leaning to the top of the page is a negative tilt_y', () {
      final a = penAngles(0.5, 0);
      expect(a.tiltX, 0);
      expect(a.tiltY, -29);
      expect(a.azimuth, 0);
    });

    test('leaning to the right is a positive tilt_x, azimuth 90 degrees', () {
      final a = penAngles(0.5, 3.141592653589793 / 2);
      expect(a.tiltX, 29);
      expect(a.tiltY, 0);
      expect(a.azimuth, 9000);
    });

    test('a negative orientation wraps into the range of the format', () {
      final a = penAngles(0.5, -3.141592653589793 / 2);
      expect(a.azimuth, 27000);
      expect(a.tiltX, -29);
    });
  });

  group('rotated', () {
    test('a stroke turns, with azimuth and tilt', () {
      final r = leaning(1).rotated(9000, 1500, 1000) as Stroke;
      expect(r.points[0].x, 1500);
      expect(r.points[0].y, 500);
      expect(r.points[1].x, 1500);
      expect(r.points[1].y, 1500);
      // Leaning to the top, turned a quarter clockwise: leaning to the right.
      expect(r.points[0].azimuth, 9000);
      expect(r.points[0].tiltX, 30);
      expect(r.points[0].tiltY, 0);
      expect(r.points[0].pressure, 200);
      expect(r.points[1].timestamp, 10);
    });

    test('the azimuth wraps around', () {
      final r = leaning(1).rotated(-9000, 0, 0) as Stroke;
      expect(r.points[0].azimuth, 27000);
    });

    test('a stroke without pen angles keeps none', () {
      final s = Stroke(
        id: 1,
        tool: PenTool.pencil,
        sourceToolType: 2,
        color: InkColor.black,
        baseWidth: 40,
        points: const [StrokePoint(x: 10, y: 20, pressure: 255)],
      );
      final p = (s.rotated(4500, 0, 0) as Stroke).points.single;
      expect((p.tiltX, p.tiltY, p.azimuth), (null, null, null));
    });

    test('a rectangle keeps its size and gets the rotation', () {
      final r = ShapeElement(
        id: 1,
        tool: PenTool.ballpoint,
        sourceToolType: 0,
        color: InkColor.black,
        baseWidth: 40,
        geometry: const RectangleGeometry(
          cx: 2000,
          cy: 1000,
          width: 800,
          height: 400,
          rotation: 35000,
        ),
      );
      final g =
          (r.rotated(2000, 1000, 1000) as ShapeElement).geometry
              as RectangleGeometry;
      expect((g.width, g.height), (800, 400));
      expect(g.rotation, 1000);
      expect(g.cx, 1000 + (1000 * 0.9396926).round() - 0);
    });

    test('a line gets new end points', () {
      final l = ShapeElement(
        id: 1,
        tool: PenTool.ballpoint,
        sourceToolType: 0,
        color: InkColor.black,
        baseWidth: 40,
        geometry: const LineGeometry(x1: 0, y1: 0, x2: 1000, y2: 0),
      );
      final g =
          (l.rotated(9000, 0, 0) as ShapeElement).geometry as LineGeometry;
      expect((g.x2, g.y2), (0, 1000));
    });
  });

  group('rotateInk', () {
    test('turns, merges a drag into one step and undoes', () {
      final e = open();
      e.addInk(0, leaning(e.pages[0].nextInkId()));
      var sel = inkOf(e);
      final start = sel;
      e.beginGroup('Rotate');
      sel = e.rotateInk(0, sel, 1000, 1500, 1000, from: start);
      sel = e.rotateInk(0, sel, 4500, 1500, 1000, from: start);
      e.endGroup();
      final turned = inkOf(e).single as Stroke;
      expect(turned.points.first.azimuth, 4500);
      e.undo();
      final back = inkOf(e).single as Stroke;
      expect(back.points.first.x, 1000);
      expect(back.points.first.azimuth, 0);
    });
  });
}
