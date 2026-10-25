// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Bounds and hit testing of ink, for redrawing only what changed and for the
/// eraser. Lengths are in coord units (1/100 mm).
library;

import 'dart:math' as math;

import '../elements.dart';

/// An axis-aligned rectangle.
final class InkBounds {
  const InkBounds(this.left, this.top, this.right, this.bottom);

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;

  bool intersects(InkBounds o) =>
      left <= o.right && o.left <= right && top <= o.bottom && o.top <= bottom;

  InkBounds inflate(double by) =>
      InkBounds(left - by, top - by, right + by, bottom + by);

  InkBounds union(InkBounds o) => InkBounds(
    math.min(left, o.left),
    math.min(top, o.top),
    math.max(right, o.right),
    math.max(bottom, o.bottom),
  );

  bool contains(double x, double y) =>
      x >= left && x <= right && y >= top && y <= bottom;

  @override
  bool operator ==(Object other) =>
      other is InkBounds &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() => 'InkBounds($left, $top, $right, $bottom)';
}

final _bounds = Expando<InkBounds>('ink bounds');

/// Geometry of an [Ink] element.
extension InkGeometry on Ink {
  /// The smallest rectangle that holds everything drawn, with the widest
  /// line the tool can draw. Cached per element.
  InkBounds get bounds => _bounds[this] ??= _computeBounds();

  InkBounds _computeBounds() {
    final half = baseWidth / 2;
    final self = this;
    switch (self) {
      case Stroke():
        var l = double.infinity, t = double.infinity;
        var r = -double.infinity, b = -double.infinity;
        for (final p in self.points) {
          l = math.min(l, p.x.toDouble());
          t = math.min(t, p.y.toDouble());
          r = math.max(r, p.x.toDouble());
          b = math.max(b, p.y.toDouble());
        }
        if (l.isInfinite) return const InkBounds(0, 0, 0, 0);
        return InkBounds(l, t, r, b).inflate(half);
      case ShapeElement():
        return _shapeOutline(self.geometry).bounds.inflate(half);
    }
  }

  /// Whether the point ([x], [y]) is within [radius] of what is drawn,
  /// counting the width of the line.
  bool hitTest(double x, double y, double radius) {
    if (!bounds.inflate(radius).contains(x, y)) return false;
    final reach = radius + baseWidth / 2;
    final self = this;
    switch (self) {
      case Stroke():
        final pts = self.points;
        if (pts.length == 1) {
          return _dist(x, y, pts[0].x.toDouble(), pts[0].y.toDouble()) <= reach;
        }
        for (var i = 0; i < pts.length - 1; i++) {
          if (_segmentDistance(
                x,
                y,
                pts[i].x.toDouble(),
                pts[i].y.toDouble(),
                pts[i + 1].x.toDouble(),
                pts[i + 1].y.toDouble(),
              ) <=
              reach) {
            return true;
          }
        }
        return false;
      case ShapeElement():
        final o = _shapeOutline(self.geometry);
        for (var i = 0; i < o.points.length - 1; i += 1) {
          final a = o.points[i];
          final b = o.points[i + 1];
          if (_segmentDistance(x, y, a.$1, a.$2, b.$1, b.$2) <= reach) {
            return true;
          }
        }
        return false;
    }
  }
}

/// Colour and width of ink.
extension InkStyle on Ink {
  /// A copy with another [color] and/or [baseWidth]; everything else is kept.
  Ink withStyle({InkColor? color, int? baseWidth}) {
    final self = this;
    switch (self) {
      case Stroke():
        return Stroke(
          id: self.id,
          tool: self.tool,
          sourceToolType: self.sourceToolType,
          color: color ?? self.color,
          baseWidth: baseWidth ?? self.baseWidth,
          createdAt: self.createdAt,
          points: self.points,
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
          color: color ?? self.color,
          baseWidth: baseWidth ?? self.baseWidth,
          createdAt: self.createdAt,
          geometry: self.geometry,
        );
    }
  }
}

/// Where an asset is placed.
extension AssetGeometry on AssetElement {
  InkBounds get bounds => InkBounds(
    x.toDouble(),
    y.toDouble(),
    (x + width).toDouble(),
    (y + height).toDouble(),
  );
}

/// Where a text box is.
extension TextGeometry on TextElement {
  InkBounds get bounds => InkBounds(
    x.toDouble(),
    y.toDouble(),
    (x + width).toDouble(),
    (y + height).toDouble(),
  );
}

/// Moving and selecting ink.
extension InkMove on Ink {
  /// A copy moved by ([dx], [dy]) coord units; everything else is kept.
  Ink translated(int dx, int dy) {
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
          points: [
            for (final p in self.points)
              StrokePoint(
                x: p.x + dx,
                y: p.y + dy,
                pressure: p.pressure,
                timestamp: p.timestamp,
                tiltX: p.tiltX,
                tiltY: p.tiltY,
                azimuth: p.azimuth,
              ),
          ],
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
          geometry: _moveGeometry(self.geometry, dx, dy),
        );
    }
  }

  /// Points along what is drawn, for deciding whether a lasso holds it.
  Iterable<(double, double)> get samplePoints {
    final self = this;
    switch (self) {
      case Stroke():
        return [for (final p in self.points) (p.x.toDouble(), p.y.toDouble())];
      case ShapeElement():
        return _shapeOutline(self.geometry).points;
    }
  }
}

ShapeGeometry _moveGeometry(ShapeGeometry g, int dx, int dy) {
  switch (g) {
    case EllipseGeometry():
      return EllipseGeometry(
        cx: g.cx + dx,
        cy: g.cy + dy,
        rx: g.rx,
        ry: g.ry,
        rotation: g.rotation,
      );
    case RectangleGeometry():
      return RectangleGeometry(
        cx: g.cx + dx,
        cy: g.cy + dy,
        width: g.width,
        height: g.height,
        rotation: g.rotation,
      );
    case LineGeometry():
      return LineGeometry(
        x1: g.x1 + dx,
        y1: g.y1 + dy,
        x2: g.x2 + dx,
        y2: g.y2 + dy,
      );
    case TriangleGeometry():
      return TriangleGeometry(
        x1: g.x1 + dx,
        y1: g.y1 + dy,
        x2: g.x2 + dx,
        y2: g.y2 + dy,
        x3: g.x3 + dx,
        y3: g.y3 + dy,
      );
  }
}

/// Whether ([x], [y]) is inside the closed [polygon] (even-odd rule).
bool polygonContains(List<(double, double)> polygon, double x, double y) {
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final (xi, yi) = polygon[i];
    final (xj, yj) = polygon[j];
    if ((yi > y) != (yj > y) && x < (xj - xi) * (y - yi) / (yj - yi) + xi) {
      inside = !inside;
    }
  }
  return inside;
}

/// The smallest rectangle that holds all of [ink]; null for none.
InkBounds? boundsOfAll(Iterable<Ink> ink) {
  InkBounds? all;
  for (final i in ink) {
    all = all == null ? i.bounds : all.union(i.bounds);
  }
  return all;
}

double _dist(double x1, double y1, double x2, double y2) =>
    math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2));

double _segmentDistance(
  double px,
  double py,
  double ax,
  double ay,
  double bx,
  double by,
) {
  final dx = bx - ax;
  final dy = by - ay;
  final len2 = dx * dx + dy * dy;
  if (len2 == 0) return _dist(px, py, ax, ay);
  final t = (((px - ax) * dx + (py - ay) * dy) / len2).clamp(0.0, 1.0);
  return _dist(px, py, ax + t * dx, ay + t * dy);
}

/// The outline of a shape as a polyline, and its bounds.
class _Outline {
  _Outline(this.points) {
    var l = double.infinity, t = double.infinity;
    var r = -double.infinity, b = -double.infinity;
    for (final p in points) {
      l = math.min(l, p.$1);
      t = math.min(t, p.$2);
      r = math.max(r, p.$1);
      b = math.max(b, p.$2);
    }
    bounds = InkBounds(l, t, r, b);
  }

  final List<(double, double)> points;
  late final InkBounds bounds;
}

_Outline _shapeOutline(ShapeGeometry g) {
  (double, double) rotate(double x, double y, double cx, double cy, int rot) {
    final a = rot / 100 * math.pi / 180;
    final c = math.cos(a), s = math.sin(a);
    return (cx + x * c - y * s, cy + x * s + y * c);
  }

  switch (g) {
    case EllipseGeometry():
      const n = 48;
      return _Outline([
        for (var i = 0; i <= n; i++)
          rotate(
            g.rx * math.cos(2 * math.pi * i / n),
            g.ry * math.sin(2 * math.pi * i / n),
            g.cx.toDouble(),
            g.cy.toDouble(),
            g.rotation,
          ),
      ]);
    case RectangleGeometry():
      final w = g.width / 2, h = g.height / 2;
      final c = [(-w, -h), (w, -h), (w, h), (-w, h), (-w, -h)];
      return _Outline([
        for (final p in c)
          rotate(p.$1, p.$2, g.cx.toDouble(), g.cy.toDouble(), g.rotation),
      ]);
    case LineGeometry():
      return _Outline([
        (g.x1.toDouble(), g.y1.toDouble()),
        (g.x2.toDouble(), g.y2.toDouble()),
      ]);
    case TriangleGeometry():
      return _Outline([
        (g.x1.toDouble(), g.y1.toDouble()),
        (g.x2.toDouble(), g.y2.toDouble()),
        (g.x3.toDouble(), g.y3.toDouble()),
        (g.x1.toDouble(), g.y1.toDouble()),
      ]);
  }
}
