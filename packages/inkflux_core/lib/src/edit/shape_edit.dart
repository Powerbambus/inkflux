// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Handles of a shape and what dragging one does. Used to resize a shape that
/// was just snapped to and to edit a selected shape. Lengths are in coord
/// units (1/100 mm).
library;

import 'dart:math' as math;

import '../elements.dart';

/// The smallest size, in coord units, a dragged shape keeps (2 mm).
const minShapeSize = 200;

/// Where the handles of [g] are, in page positions.
///
/// A line has two (its end points), a triangle three (its vertices). An
/// ellipse and a rectangle have the eight handles of their box, turned with
/// the shape, in this order: top left, top, top right, right, bottom right,
/// bottom, bottom left, left.
List<(double, double)> shapeHandles(ShapeGeometry g) {
  switch (g) {
    case LineGeometry():
      return [
        (g.x1.toDouble(), g.y1.toDouble()),
        (g.x2.toDouble(), g.y2.toDouble()),
      ];
    case TriangleGeometry():
      return [
        (g.x1.toDouble(), g.y1.toDouble()),
        (g.x2.toDouble(), g.y2.toDouble()),
        (g.x3.toDouble(), g.y3.toDouble()),
      ];
    case EllipseGeometry():
      return _boxHandles(
        g.cx,
        g.cy,
        g.rx.toDouble(),
        g.ry.toDouble(),
        g.rotation,
      );
    case RectangleGeometry():
      return _boxHandles(g.cx, g.cy, g.width / 2, g.height / 2, g.rotation);
  }
}

const _signs = [
  (-1, -1),
  (0, -1),
  (1, -1),
  (1, 0),
  (1, 1),
  (0, 1),
  (-1, 1),
  (-1, 0),
];

List<(double, double)> _boxHandles(
  int cx,
  int cy,
  double hw,
  double hh,
  int rotation,
) {
  final (c, s) = _cosSin(rotation);
  return [
    for (final (sx, sy) in _signs)
      (cx + sx * hw * c - sy * hh * s, cy + sx * hw * s + sy * hh * c),
  ];
}

(double, double) _cosSin(int rotation) {
  final a = rotation / 100 * math.pi / 180;
  return (math.cos(a), math.sin(a));
}

/// The index of the handle of [g] nearest to ([x], [y]).
int nearestShapeHandle(ShapeGeometry g, double x, double y) {
  final handles = shapeHandles(g);
  var best = 0;
  var bestD = double.infinity;
  for (var i = 0; i < handles.length; i++) {
    final dx = handles[i].$1 - x;
    final dy = handles[i].$2 - y;
    final d = dx * dx + dy * dy;
    if (d < bestD) {
      bestD = d;
      best = i;
    }
  }
  return best;
}

/// [g] with handle [index] pulled to ([x], [y]).
///
/// The end point or vertex of a line or triangle follows the position. For an
/// ellipse and a rectangle the side or corner opposite to the handle stays
/// where it is. With [keepAspect] a corner keeps the proportions (a circle
/// stays a circle); it has no effect on other handles.
ShapeGeometry dragShapeHandle(
  ShapeGeometry g,
  int index,
  double x,
  double y, {
  bool keepAspect = false,
}) {
  final px = x.round();
  final py = y.round();
  switch (g) {
    case LineGeometry():
      return index == 0
          ? LineGeometry(x1: px, y1: py, x2: g.x2, y2: g.y2)
          : LineGeometry(x1: g.x1, y1: g.y1, x2: px, y2: py);
    case TriangleGeometry():
      return TriangleGeometry(
        x1: index == 0 ? px : g.x1,
        y1: index == 0 ? py : g.y1,
        x2: index == 1 ? px : g.x2,
        y2: index == 1 ? py : g.y2,
        x3: index == 2 ? px : g.x3,
        y3: index == 2 ? py : g.y3,
      );
    case EllipseGeometry():
      final box = _dragBox(
        g.cx,
        g.cy,
        2.0 * g.rx,
        2.0 * g.ry,
        g.rotation,
        index,
        x,
        y,
        keepAspect,
      );
      return EllipseGeometry(
        cx: box.cx,
        cy: box.cy,
        rx: math.max(1, (box.width / 2).round()),
        ry: math.max(1, (box.height / 2).round()),
        rotation: g.rotation,
      );
    case RectangleGeometry():
      final box = _dragBox(
        g.cx,
        g.cy,
        g.width.toDouble(),
        g.height.toDouble(),
        g.rotation,
        index,
        x,
        y,
        keepAspect,
      );
      return RectangleGeometry(
        cx: box.cx,
        cy: box.cy,
        width: math.max(1, box.width.round()),
        height: math.max(1, box.height.round()),
        rotation: g.rotation,
      );
  }
}

({int cx, int cy, double width, double height}) _dragBox(
  int cx,
  int cy,
  double w0,
  double h0,
  int rotation,
  int index,
  double x,
  double y,
  bool keepAspect,
) {
  final (sx, sy) = _signs[index];
  final (c, s) = _cosSin(rotation);
  // The pointer in the frame of the shape.
  final dx = x - cx;
  final dy = y - cy;
  final qx = dx * c + dy * s;
  final qy = -dx * s + dy * c;
  // The side or corner that stays.
  final ax = -sx * w0 / 2;
  final ay = -sy * h0 / 2;
  var w = w0;
  var h = h0;
  if (sx != 0) w = math.max(minShapeSize.toDouble(), sx * (qx - ax));
  if (sy != 0) h = math.max(minShapeSize.toDouble(), sy * (qy - ay));
  if (keepAspect && sx != 0 && sy != 0) {
    final f = (w / w0 + h / h0) / 2;
    final floor = math.max(minShapeSize / w0, minShapeSize / h0);
    final k = math.max(f, floor);
    w = w0 * k;
    h = h0 * k;
  }
  final lcx = sx == 0 ? 0.0 : ax + sx * w / 2;
  final lcy = sy == 0 ? 0.0 : ay + sy * h / 2;
  return (
    cx: (cx + lcx * c - lcy * s).round(),
    cy: (cy + lcx * s + lcy * c).round(),
    width: w,
    height: h,
  );
}

/// [rotation] (hundredths of a degree) brought into the range 0 to 35999 that
/// the format allows.
int normalizeRotation(int rotation) => ((rotation % 36000) + 36000) % 36000;
