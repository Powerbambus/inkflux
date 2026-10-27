// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Pen angles (tilt and azimuth) of a sample, and turning ink around a point.
/// Lengths are in coord units (1/100 mm), angles of rotation and azimuth in
/// hundredths of a degree, tilt in whole degrees.
library;

import 'dart:math' as math;

import '../elements.dart';
import 'shape_edit.dart' show normalizeRotation;

/// The angles of a pen as the format stores them.
typedef PenAngles = ({int tiltX, int tiltY, int azimuth});

/// The format's angles for a pen that leans by [tilt] radians from the
/// vertical (0 to pi/2) in the direction [orientation] radians, measured
/// clockwise from the top of the page (the values `PointerEvent.tilt` and
/// `PointerEvent.orientation` of Flutter).
///
/// SPEC-AMBIGUITY (F47): the spec says the azimuth is where "the pen tip
/// points" and that a positive `tilt_x` means the pen "tilts toward the
/// right". Both are read as the same direction, the one the pen leans to, so
/// the tilt is the lean vector projected on the page axes:
/// `tilt_x = atan(tan(tilt) * sin(azimuth))`,
/// `tilt_y = atan(-tan(tilt) * cos(azimuth))`.
PenAngles penAngles(double tilt, double orientation) {
  final t = tilt.clamp(0.0, math.pi / 2 - 1e-6);
  final k = math.tan(t);
  final x = k * math.sin(orientation);
  final y = -k * math.cos(orientation);
  final az = (orientation * 180 / math.pi * 100).round();
  return (
    tiltX: (math.atan(x) * 180 / math.pi).round().clamp(-90, 90),
    tiltY: (math.atan(y) * 180 / math.pi).round().clamp(-90, 90),
    azimuth: normalizeRotation(az),
  );
}

/// [p] turned clockwise by [angle] (hundredths of a degree) around
/// ([cx], [cy]). The position is rounded to coord units; the lean of the pen
/// turns with the page, so the azimuth grows by [angle] and the tilt is
/// turned as a vector.
StrokePoint rotatePoint(StrokePoint p, int angle, double cx, double cy) {
  final (x, y) = _turn(p.x.toDouble(), p.y.toDouble(), cx, cy, angle);
  var tiltX = p.tiltX;
  var tiltY = p.tiltY;
  if (tiltX != null && tiltY != null) {
    final a = angle / 100 * math.pi / 180;
    final c = math.cos(a), s = math.sin(a);
    final lx = math.tan(tiltX * math.pi / 180);
    final ly = math.tan(tiltY * math.pi / 180);
    tiltX = (math.atan(lx * c - ly * s) * 180 / math.pi).round();
    tiltY = (math.atan(lx * s + ly * c) * 180 / math.pi).round();
  }
  final az = p.azimuth;
  return StrokePoint(
    x: x.round(),
    y: y.round(),
    pressure: p.pressure,
    timestamp: p.timestamp,
    tiltX: tiltX,
    tiltY: tiltY,
    azimuth: az == null ? null : normalizeRotation(az + angle),
  );
}

(double, double) _turn(double x, double y, double cx, double cy, int angle) {
  final a = angle / 100 * math.pi / 180;
  final c = math.cos(a), s = math.sin(a);
  final dx = x - cx, dy = y - cy;
  return (cx + dx * c - dy * s, cy + dx * s + dy * c);
}

/// Turning ink.
extension InkRotate on Ink {
  /// A copy turned clockwise by [angle] (hundredths of a degree, any sign)
  /// around ([cx], [cy]); everything else is kept. A rectangle and an ellipse
  /// keep their size and get the new `rotation` (Section 7.9.6); a line and a
  /// triangle get new points.
  Ink rotated(int angle, double cx, double cy) {
    final self = this;
    switch (self) {
      case Stroke():
        return Stroke(
          id: self.id,
          tool: self.tool,
          sourceToolType: self.sourceToolType,
          color: self.color,
          baseWidth: self.baseWidth,
          createdAt: self.createdAt,
          points: [for (final p in self.points) rotatePoint(p, angle, cx, cy)],
          noPressure: self.noPressure,
          noTaperStart: self.noTaperStart,
          noTaperEnd: self.noTaperEnd,
          hasTimestamps: self.hasTimestamps,
        );
      case ShapeElement():
        return ShapeElement(
          id: self.id,
          tool: self.tool,
          sourceToolType: self.sourceToolType,
          color: self.color,
          baseWidth: self.baseWidth,
          createdAt: self.createdAt,
          geometry: _rotateGeometry(self.geometry, angle, cx, cy),
        );
    }
  }
}

ShapeGeometry _rotateGeometry(
  ShapeGeometry g,
  int angle,
  double cx,
  double cy,
) {
  (int, int) pt(int x, int y) {
    final (rx, ry) = _turn(x.toDouble(), y.toDouble(), cx, cy, angle);
    return (rx.round(), ry.round());
  }

  switch (g) {
    case EllipseGeometry():
      final (x, y) = pt(g.cx, g.cy);
      return EllipseGeometry(
        cx: x,
        cy: y,
        rx: g.rx,
        ry: g.ry,
        rotation: normalizeRotation(g.rotation + angle),
      );
    case RectangleGeometry():
      final (x, y) = pt(g.cx, g.cy);
      return RectangleGeometry(
        cx: x,
        cy: y,
        width: g.width,
        height: g.height,
        rotation: normalizeRotation(g.rotation + angle),
      );
    case LineGeometry():
      final (x1, y1) = pt(g.x1, g.y1);
      final (x2, y2) = pt(g.x2, g.y2);
      return LineGeometry(x1: x1, y1: y1, x2: x2, y2: y2);
    case TriangleGeometry():
      final (x1, y1) = pt(g.x1, g.y1);
      final (x2, y2) = pt(g.x2, g.y2);
      final (x3, y3) = pt(g.x3, g.y3);
      return TriangleGeometry(x1: x1, y1: y1, x2: x2, y2: y2, x3: x3, y3: y3);
  }
}
