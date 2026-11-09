// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Turns a hand-drawn stroke into the nearest standard shape of the format:
/// line, ellipse, rectangle or triangle. Lengths are in coord units
/// (1/100 mm).
library;

import 'dart:math' as math;

import '../elements.dart';
import 'shape_edit.dart';

/// A stroke shorter than this (5 mm, in page units of 0.01 mm) is never
/// turned into a shape.
const shapeMinStrokeLength = 350.0;

/// How far from the ideal shape a stroke may be, as a part of the diagonal of
/// its box, on average.
const _maxResidual = 0.045;

/// An open stroke is a line if it stays this close to its chord, as a part of
/// the chord's length.
const _lineDeviation = 0.07;

/// A stroke is closed if its ends are closer than this part of its length.
const _closedGap = 0.2;

/// Angles this close (degrees) to a multiple of 90 are made exact.
const _snapDegrees = 4.0;

/// The shape that [points] most likely was meant to be, or null if the stroke
/// does not look like one.
ShapeGeometry? recognizeShape(List<StrokePoint> points) {
  final pts = _resample([
    for (final p in points) (p.x.toDouble(), p.y.toDouble()),
  ]);
  if (pts.length < 8) return null;
  var length = 0.0;
  for (var i = 1; i < pts.length; i++) {
    length += _dist(pts[i - 1], pts[i]);
  }
  if (length < shapeMinStrokeLength) return null;

  final first = pts.first;
  final last = pts.last;
  final gap = _dist(first, last);
  if (gap > _closedGap * length) return _line(pts, first, last);

  var l = double.infinity, t = double.infinity;
  var r = -double.infinity, b = -double.infinity;
  for (final p in pts) {
    l = math.min(l, p.$1);
    t = math.min(t, p.$2);
    r = math.max(r, p.$1);
    b = math.max(b, p.$2);
  }
  final diagonal = math.sqrt((r - l) * (r - l) + (b - t) * (b - t));
  if (diagonal < shapeMinStrokeLength / 2) return null;

  final candidates = <(double, ShapeGeometry)>[
    ?_fitEllipse(pts, diagonal),
    ?_fitRectangle(pts, diagonal),
    ?_fitTriangle(pts, diagonal),
  ];
  (double, ShapeGeometry)? best;
  for (final c in candidates) {
    if (best == null || c.$1 < best.$1) best = c;
  }
  if (best == null || best.$1 > _maxResidual) return null;
  return best.$2;
}

/// The points of the stroke at even steps along it, so that a slow part does
/// not weigh more than a fast one.
List<(double, double)> _resample(List<(double, double)> raw) {
  if (raw.length < 2) return raw;
  var length = 0.0;
  for (var i = 1; i < raw.length; i++) {
    length += _dist(raw[i - 1], raw[i]);
  }
  if (length == 0) return const [];
  const count = 96;
  final step = length / count;
  final out = <(double, double)>[raw.first];
  var carried = 0.0;
  for (var i = 1; i < raw.length; i++) {
    var a = raw[i - 1];
    final b = raw[i];
    var segment = _dist(a, b);
    while (carried + segment >= step && segment > 0) {
      final f = (step - carried) / segment;
      a = (a.$1 + (b.$1 - a.$1) * f, a.$2 + (b.$2 - a.$2) * f);
      out.add(a);
      segment = _dist(a, b);
      carried = 0;
    }
    carried += segment;
  }
  if (_dist(out.last, raw.last) > step / 2) out.add(raw.last);
  return out;
}

ShapeGeometry? _line(
  List<(double, double)> pts,
  (double, double) a,
  (double, double) b,
) {
  final chord = _dist(a, b);
  if (chord < shapeMinStrokeLength) return null;
  var worst = 0.0;
  for (final p in pts) {
    worst = math.max(worst, _segmentDistance(p, a, b));
  }
  if (worst > _lineDeviation * chord) return null;
  var x1 = a.$1, y1 = a.$2, x2 = b.$1, y2 = b.$2;
  final angle = math.atan2(y2 - y1, x2 - x1) * 180 / math.pi;
  final off = _offAxis(angle);
  if (off != null) {
    // Exactly horizontal or vertical: both ends share the mean coordinate.
    if (off.horizontal) {
      y1 = y2 = (y1 + y2) / 2;
    } else {
      x1 = x2 = (x1 + x2) / 2;
    }
  }
  return LineGeometry(
    x1: x1.round(),
    y1: y1.round(),
    x2: x2.round(),
    y2: y2.round(),
  );
}

/// Whether [degrees] (any angle) is within the snap range of an axis, and
/// which axis.
({bool horizontal})? _offAxis(double degrees) {
  final a = ((degrees % 180) + 180) % 180;
  if (a < _snapDegrees || a > 180 - _snapDegrees) return (horizontal: true);
  if ((a - 90).abs() < _snapDegrees) return (horizontal: false);
  return null;
}

(double, ShapeGeometry)? _fitEllipse(
  List<(double, double)> pts,
  double diagonal,
) {
  var mx = 0.0, my = 0.0;
  for (final p in pts) {
    mx += p.$1;
    my += p.$2;
  }
  mx /= pts.length;
  my /= pts.length;
  var sxx = 0.0, syy = 0.0, sxy = 0.0;
  for (final p in pts) {
    final dx = p.$1 - mx, dy = p.$2 - my;
    sxx += dx * dx;
    syy += dy * dy;
    sxy += dx * dy;
  }
  // The long axis of the points.
  final theta = 0.5 * math.atan2(2 * sxy, sxx - syy);
  final c = math.cos(theta), s = math.sin(theta);
  var minU = double.infinity, maxU = -double.infinity;
  var minV = double.infinity, maxV = -double.infinity;
  for (final p in pts) {
    final dx = p.$1 - mx, dy = p.$2 - my;
    final u = dx * c + dy * s;
    final v = -dx * s + dy * c;
    minU = math.min(minU, u);
    maxU = math.max(maxU, u);
    minV = math.min(minV, v);
    maxV = math.max(maxV, v);
  }
  var rx = (maxU - minU) / 2;
  var ry = (maxV - minV) / 2;
  if (rx < 1 || ry < 1) return null;
  final cu = (maxU + minU) / 2, cv = (maxV + minV) / 2;
  final cx = mx + cu * c - cv * s;
  final cy = my + cu * s + cv * c;
  var degrees = theta * 180 / math.pi;

  var error = 0.0;
  for (final p in pts) {
    final dx = p.$1 - cx, dy = p.$2 - cy;
    final u = dx * c + dy * s;
    final v = -dx * s + dy * c;
    final k = math.sqrt((u / rx) * (u / rx) + (v / ry) * (v / ry));
    // A rough distance to the curve: how far off the unit ellipse, scaled by
    // the smaller radius.
    error += (k - 1).abs() * math.min(rx, ry);
  }
  final residual = error / pts.length / diagonal;

  if ((rx - ry).abs() < 0.12 * math.max(rx, ry)) {
    // A circle.
    rx = ry = (rx + ry) / 2;
    degrees = 0;
  } else if (_offAxis(degrees) != null) {
    // Nearly upright or flat: exactly so.
    final horizontal = _offAxis(degrees)!.horizontal;
    degrees = 0;
    if (!horizontal) {
      final t = rx;
      rx = ry;
      ry = t;
    }
  }
  return (
    residual,
    EllipseGeometry(
      cx: cx.round(),
      cy: cy.round(),
      rx: math.max(1, rx.round()),
      ry: math.max(1, ry.round()),
      rotation: normalizeRotation((degrees * 100).round()),
    ),
  );
}

(double, ShapeGeometry)? _fitRectangle(
  List<(double, double)> pts,
  double diagonal,
) {
  // The turn of the box that holds the points in the smallest area.
  var bestArea = double.infinity;
  var bestDegrees = 0.0;
  for (var d = 0.0; d < 90; d += 1) {
    final a = d * math.pi / 180;
    final c = math.cos(a), s = math.sin(a);
    var minU = double.infinity, maxU = -double.infinity;
    var minV = double.infinity, maxV = -double.infinity;
    for (final p in pts) {
      final u = p.$1 * c + p.$2 * s;
      final v = -p.$1 * s + p.$2 * c;
      minU = math.min(minU, u);
      maxU = math.max(maxU, u);
      minV = math.min(minV, v);
      maxV = math.max(maxV, v);
    }
    final area = (maxU - minU) * (maxV - minV);
    if (area < bestArea) {
      bestArea = area;
      bestDegrees = d;
    }
  }
  var degrees = bestDegrees;
  if (degrees < _snapDegrees || degrees > 90 - _snapDegrees) degrees = 0;
  final a = degrees * math.pi / 180;
  final c = math.cos(a), s = math.sin(a);
  var minU = double.infinity, maxU = -double.infinity;
  var minV = double.infinity, maxV = -double.infinity;
  for (final p in pts) {
    final u = p.$1 * c + p.$2 * s;
    final v = -p.$1 * s + p.$2 * c;
    minU = math.min(minU, u);
    maxU = math.max(maxU, u);
    minV = math.min(minV, v);
    maxV = math.max(maxV, v);
  }
  var w = maxU - minU;
  var h = maxV - minV;
  if (w < 1 || h < 1) return null;
  final cu = (maxU + minU) / 2, cv = (maxV + minV) / 2;
  final cx = cu * c - cv * s;
  final cy = cu * s + cv * c;

  var error = 0.0;
  for (final p in pts) {
    final u = p.$1 * c + p.$2 * s - cu;
    final v = -p.$1 * s + p.$2 * c - cv;
    // The distance to the outline of the box.
    final dx = w / 2 - u.abs();
    final dy = h / 2 - v.abs();
    error += (dx.abs() < dy.abs() ? dx : dy).abs();
  }
  final residual = error / pts.length / diagonal;

  if ((w - h).abs() < 0.1 * math.max(w, h)) {
    // A square.
    w = h = (w + h) / 2;
  }
  return (
    residual,
    RectangleGeometry(
      cx: cx.round(),
      cy: cy.round(),
      width: math.max(1, w.round()),
      height: math.max(1, h.round()),
      rotation: normalizeRotation((degrees * 100).round()),
    ),
  );
}

(double, ShapeGeometry)? _fitTriangle(
  List<(double, double)> pts,
  double diagonal,
) {
  var mx = 0.0, my = 0.0;
  for (final p in pts) {
    mx += p.$1;
    my += p.$2;
  }
  final centroid = (mx / pts.length, my / pts.length);
  final a = _farthest(pts, (p) => _dist(p, centroid));
  final b = _farthest(pts, (p) => _dist(p, a));
  final c = _farthest(pts, (p) => _segmentDistance(p, a, b));
  // A sliver is a line, not a triangle.
  final area =
      ((b.$1 - a.$1) * (c.$2 - a.$2) - (c.$1 - a.$1) * (b.$2 - a.$2)).abs() / 2;
  if (area < 0.02 * diagonal * diagonal) return null;

  var error = 0.0;
  for (final p in pts) {
    error += math.min(
      _segmentDistance(p, a, b),
      math.min(_segmentDistance(p, b, c), _segmentDistance(p, c, a)),
    );
  }
  final residual = error / pts.length / diagonal;
  return (
    residual,
    TriangleGeometry(
      x1: a.$1.round(),
      y1: a.$2.round(),
      x2: b.$1.round(),
      y2: b.$2.round(),
      x3: c.$1.round(),
      y3: c.$2.round(),
    ),
  );
}

(double, double) _farthest(
  List<(double, double)> pts,
  double Function((double, double)) distance,
) {
  var best = pts.first;
  var bestD = -1.0;
  for (final p in pts) {
    final d = distance(p);
    if (d > bestD) {
      bestD = d;
      best = p;
    }
  }
  return best;
}

double _dist((double, double) a, (double, double) b) {
  final dx = a.$1 - b.$1, dy = a.$2 - b.$2;
  return math.sqrt(dx * dx + dy * dy);
}

double _segmentDistance(
  (double, double) p,
  (double, double) a,
  (double, double) b,
) {
  final dx = b.$1 - a.$1, dy = b.$2 - a.$2;
  final len2 = dx * dx + dy * dy;
  if (len2 == 0) return _dist(p, a);
  final t = (((p.$1 - a.$1) * dx + (p.$2 - a.$2) * dy) / len2).clamp(0.0, 1.0);
  return _dist(p, (a.$1 + t * dx, a.$2 + t * dy));
}
