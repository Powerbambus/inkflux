// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:inkflux_core/inkflux_core.dart';
import 'package:test/test.dart';

/// A hand: the points of [path] with a little deterministic wobble.
List<StrokePoint> hand(List<(double, double)> path, {double wobble = 25}) {
  final rng = math.Random(7);
  return [
    for (var i = 0; i < path.length; i++)
      StrokePoint(
        x: (path[i].$1 + (rng.nextDouble() - 0.5) * 2 * wobble).round(),
        y: (path[i].$2 + (rng.nextDouble() - 0.5) * 2 * wobble).round(),
        pressure: 255,
        timestamp: i * 8,
      ),
  ];
}

/// Points along the closed polygon [corners], [per] points per side.
List<(double, double)> polygon(List<(double, double)> corners, {int per = 30}) {
  final out = <(double, double)>[];
  for (var i = 0; i < corners.length; i++) {
    final a = corners[i];
    final b = corners[(i + 1) % corners.length];
    for (var k = 0; k < per; k++) {
      final f = k / per;
      out.add((a.$1 + (b.$1 - a.$1) * f, a.$2 + (b.$2 - a.$2) * f));
    }
  }
  out.add(corners.first);
  return out;
}

List<(double, double)> ellipse(
  double cx,
  double cy,
  double rx,
  double ry, {
  double turn = 0,
  int n = 90,
}) {
  final c = math.cos(turn), s = math.sin(turn);
  return [
    for (var i = 0; i <= n; i++)
      (
        cx +
            rx * math.cos(2 * math.pi * i / n) * c -
            ry * math.sin(2 * math.pi * i / n) * s,
        cy +
            rx * math.cos(2 * math.pi * i / n) * s +
            ry * math.sin(2 * math.pi * i / n) * c,
      ),
  ];
}

void main() {
  group('recognizeShape', () {
    test('a wobbly line becomes a line', () {
      final path = [
        for (var i = 0; i <= 40; i++) (3000.0 + i * 100, 5000.0 + i * 30),
      ];
      final g = recognizeShape(hand(path));
      expect(g, isA<LineGeometry>());
      final l = g! as LineGeometry;
      expect((l.x1 - 3000).abs(), lessThan(60));
      expect((l.x2 - 7000).abs(), lessThan(60));
    });

    test('a short line is a line from the minimum length on', () {
      List<StrokePoint> straight(double length) => hand([
        for (var i = 0; i <= 20; i++) (3000 + length * i / 20, 4000),
      ], wobble: 0);
      expect(recognizeShape(straight(shapeMinStrokeLength + 50)), isNotNull);
      expect(recognizeShape(straight(shapeMinStrokeLength - 50)), isNull);
    });

    test('a nearly horizontal line becomes exactly horizontal', () {
      final path = [
        for (var i = 0; i <= 40; i++) (3000.0 + i * 100, 5000.0 + i),
      ];
      final l = recognizeShape(hand(path, wobble: 5))! as LineGeometry;
      expect(l.y1, l.y2);
    });

    test('a circle becomes a circle', () {
      final g = recognizeShape(hand(ellipse(8000, 9000, 2500, 2500)));
      expect(g, isA<EllipseGeometry>());
      final e = g! as EllipseGeometry;
      expect(e.rx, e.ry);
      expect((e.cx - 8000).abs(), lessThan(100));
      expect((e.rx - 2500).abs(), lessThan(150));
    });

    test('a flat ellipse keeps its axes', () {
      final e =
          recognizeShape(hand(ellipse(8000, 9000, 4000, 1800)))!
              as EllipseGeometry;
      expect(e.rotation, 0);
      expect((e.rx - 4000).abs(), lessThan(200));
      expect((e.ry - 1800).abs(), lessThan(200));
    });

    test('a tilted ellipse keeps its turn', () {
      final e =
          recognizeShape(hand(ellipse(8000, 9000, 4000, 1500, turn: 0.6)))!
              as EllipseGeometry;
      expect((e.rotation / 100 - 34.4).abs(), lessThan(4));
    });

    test('a rectangle becomes a rectangle', () {
      final g = recognizeShape(
        hand(polygon([(3000, 4000), (9000, 4000), (9000, 7000), (3000, 7000)])),
      );
      expect(g, isA<RectangleGeometry>());
      final r = g! as RectangleGeometry;
      expect(r.rotation, 0);
      expect((r.width - 6000).abs(), lessThan(150));
      expect((r.height - 3000).abs(), lessThan(150));
      expect((r.cx - 6000).abs(), lessThan(100));
    });

    test('a square becomes a square', () {
      final r =
          recognizeShape(
                hand(
                  polygon([
                    (3000, 4000),
                    (6000, 4000),
                    (6000, 7050),
                    (3000, 7000),
                  ]),
                ),
              )!
              as RectangleGeometry;
      expect(r.width, r.height);
    });

    test('a turned rectangle keeps its turn', () {
      final a = 20 * math.pi / 180;
      (double, double) at(double u, double v) => (
        8000 + u * math.cos(a) - v * math.sin(a),
        9000 + u * math.sin(a) + v * math.cos(a),
      );
      final g = recognizeShape(
        hand(
          polygon([
            at(-3000, -1500),
            at(3000, -1500),
            at(3000, 1500),
            at(-3000, 1500),
          ]),
        ),
      );
      expect(g, isA<RectangleGeometry>());
      final r = g! as RectangleGeometry;
      expect((r.rotation / 100 - 20).abs(), lessThan(3));
    });

    test('a triangle becomes a triangle', () {
      final g = recognizeShape(
        hand(polygon([(5000, 3000), (9000, 9000), (2000, 9000)])),
      );
      expect(g, isA<TriangleGeometry>());
      final t = g! as TriangleGeometry;
      final vertices = {
        (t.x1 / 100).round(),
        (t.x2 / 100).round(),
        (t.x3 / 100).round(),
      };
      expect(vertices.length, 3);
    });

    test('a scribble is not a shape', () {
      final rng = math.Random(3);
      final path = [
        for (var i = 0; i < 80; i++)
          (4000.0 + rng.nextDouble() * 3000, 4000.0 + rng.nextDouble() * 3000),
      ];
      expect(recognizeShape(hand(path)), isNull);
    });

    test('a tiny dot is not a shape', () {
      final path = [for (var i = 0; i < 20; i++) (5000.0 + i, 5000.0)];
      expect(recognizeShape(hand(path, wobble: 0)), isNull);
    });

    test('a fast straight stroke with few samples is a line', () {
      expect(
        recognizeShape(hand([(0, 0), (3000, 0), (6000, 0)], wobble: 0)),
        isA<LineGeometry>(),
      );
    });

    test('a single point is not a shape', () {
      expect(recognizeShape(hand([(100, 100)])), isNull);
    });
  });

  group('dragShapeHandle', () {
    test('a line end follows the pen', () {
      const g = LineGeometry(x1: 0, y1: 0, x2: 1000, y2: 0);
      final d = dragShapeHandle(g, 1, 2000, 500) as LineGeometry;
      expect((d.x1, d.y1, d.x2, d.y2), (0, 0, 2000, 500));
    });

    test('a triangle vertex follows the pen', () {
      const g = TriangleGeometry(
        x1: 0,
        y1: 0,
        x2: 1000,
        y2: 0,
        x3: 0,
        y3: 1000,
      );
      final d = dragShapeHandle(g, 2, 100, 3000) as TriangleGeometry;
      expect((d.x3, d.y3), (100, 3000));
      expect((d.x1, d.x2), (0, 1000));
    });

    test('a corner of a rectangle keeps the opposite corner', () {
      const g = RectangleGeometry(
        cx: 5000,
        cy: 5000,
        width: 2000,
        height: 1000,
        rotation: 0,
      );
      // Bottom right (index 4) to (8000, 7000); top left stays at (4000, 4500).
      final d = dragShapeHandle(g, 4, 8000, 7000) as RectangleGeometry;
      expect(d.width, 4000);
      expect(d.height, 2500);
      expect(d.cx, 6000);
      expect(d.cy, 5750);
    });

    test('a side only changes one extent', () {
      const g = RectangleGeometry(
        cx: 5000,
        cy: 5000,
        width: 2000,
        height: 1000,
        rotation: 0,
      );
      final d = dragShapeHandle(g, 3, 7000, 9999) as RectangleGeometry;
      expect(d.height, 1000);
      expect(d.cy, 5000);
      expect(d.width, 3000);
      expect(d.cx, 5500);
    });

    test('dragging a turned rectangle works in its own frame', () {
      const g = RectangleGeometry(
        cx: 0,
        cy: 0,
        width: 2000,
        height: 1000,
        rotation: 9000,
      );
      // Turned 90 degrees clockwise, the right side points down the page.
      final handles = shapeHandles(g);
      expect(handles[3].$1.abs(), lessThan(1e-6));
      expect(handles[3].$2, closeTo(1000, 1e-6));
      final d = dragShapeHandle(g, 3, 0, 2000) as RectangleGeometry;
      expect(d.width, 3000);
      expect(d.rotation, 9000);
    });

    test('keeping the aspect keeps a circle round', () {
      const g = EllipseGeometry(cx: 0, cy: 0, rx: 1000, ry: 1000, rotation: 0);
      final d = dragShapeHandle(
        g,
        4,
        3000,
        2000,
        keepAspect: true,
      ) as EllipseGeometry;
      expect(d.rx, d.ry);
    });

    test('a shape never gets smaller than 2 mm', () {
      const g = EllipseGeometry(cx: 0, cy: 0, rx: 1000, ry: 1000, rotation: 0);
      final d = dragShapeHandle(g, 4, -5000, -5000) as EllipseGeometry;
      expect(d.rx, greaterThanOrEqualTo(100));
      expect(d.ry, greaterThanOrEqualTo(100));
    });

    test('nearestShapeHandle finds the handle', () {
      const g = TriangleGeometry(
        x1: 0,
        y1: 0,
        x2: 1000,
        y2: 0,
        x3: 0,
        y3: 1000,
      );
      expect(nearestShapeHandle(g, 900, 50), 1);
    });
  });
}
