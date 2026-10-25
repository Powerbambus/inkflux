// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;
import 'dart:ui';

import 'package:inkflux_core/inkflux_core.dart';

/// Draws ink in page coordinates (1/100 mm), spec Sections 7.7 to 7.9.

Color toColor(InkColor c, {double opacity = 1}) => Color.fromARGB(
  (c.alpha * opacity).round().clamp(0, 255),
  c.red,
  c.green,
  c.blue,
);

/// Draws [ink] onto [canvas].
void paintInk(Canvas canvas, Ink ink) {
  switch (ink) {
    case Stroke():
      _paintStroke(canvas, ink);
    case ShapeElement():
      _paintShape(canvas, ink);
  }
}

// Minimum width factor at pressure 0 (Sections 7.7.2 and 7.7.3).
const _ballpointMin = 0.4;
const _fountainMin = 0.1;
// Minimum opacity factor of the pencil at pressure 0 (Section 7.7.4).
const _pencilMinOpacity = 0.2;

int _pressure(Stroke s, StrokePoint p) => s.noPressure ? 255 : p.pressure;

/// A closed ellipse as four cubic curves.
///
/// Used instead of `drawCircle`, `drawOval`, `addOval` or `arcTo` (conics):
/// with the Impeller OpenGL ES backend on Linux, a circle or an oval drawn
/// that way showed up as a filled box, both filled and stroked. Cubic curves
/// are drawn correctly.
Path ellipsePath(Offset center, double rx, double ry) {
  const k = 0.5522847498307936; // 4/3 * (sqrt(2) - 1)
  final cx = center.dx;
  final cy = center.dy;
  return Path()
    ..moveTo(cx + rx, cy)
    ..cubicTo(cx + rx, cy + k * ry, cx + k * rx, cy + ry, cx, cy + ry)
    ..cubicTo(cx - k * rx, cy + ry, cx - rx, cy + k * ry, cx - rx, cy)
    ..cubicTo(cx - rx, cy - k * ry, cx - k * rx, cy - ry, cx, cy - ry)
    ..cubicTo(cx + k * rx, cy - ry, cx + rx, cy - k * ry, cx + rx, cy)
    ..close();
}

/// A filled circle.
void _dot(
  Canvas canvas,
  Offset center,
  double radius,
  Color color, {
  bool multiply = false,
}) {
  canvas.drawPath(
    ellipsePath(center, radius, radius),
    _fillPaint(color, multiply: multiply),
  );
}

Paint _fillPaint(Color color, {bool multiply = false}) => Paint()
  ..style = PaintingStyle.fill
  ..isAntiAlias = true
  ..color = color
  ..blendMode = multiply ? BlendMode.multiply : BlendMode.srcOver;

Paint _strokePaint(
  Color color,
  double width, {
  bool multiply = false,
  StrokeCap cap = StrokeCap.round,
}) => Paint()
  ..style = PaintingStyle.stroke
  ..isAntiAlias = true
  ..strokeWidth = width
  ..strokeCap = cap
  ..strokeJoin = StrokeJoin.round
  ..color = color
  ..blendMode = multiply ? BlendMode.multiply : BlendMode.srcOver;

void _paintStroke(Canvas canvas, Stroke s) {
  final pts = s.points;
  if (pts.isEmpty) return;
  final base = s.baseWidth.toDouble();

  if (pts.length == 1) {
    // Section 7.8: a filled circle with the diameter base_width for every
    // tool; colour and opacity follow the tool rules.
    final p = pts.first;
    final opacity = dotOpacity(s);
    _dot(
      canvas,
      Offset(p.x.toDouble(), p.y.toDouble()),
      base / 2,
      toColor(s.color, opacity: opacity),
      multiply: s.tool == PenTool.highlighter,
    );
    return;
  }

  switch (s.tool) {
    case PenTool.highlighter:
      // One path, one draw call: overlapping parts of the stroke are not
      // blended twice (Section 7.7).
      canvas.drawPath(
        _polyline(pts),
        _strokePaint(toColor(s.color), base, multiply: true),
      );
    case PenTool.pencil:
      _paintPencil(canvas, s);
    case PenTool.ballpoint || PenTool.fountain:
      _paintVariableWidth(canvas, s);
  }
}

/// Opacity of the filled circle that a one-sample stroke is drawn as
/// (Section 7.8).
double dotOpacity(Stroke s) => s.tool == PenTool.pencil
    ? _pencilMinOpacity +
          (1 - _pencilMinOpacity) * _pressure(s, s.points.first) / 255
    : 1.0;

Path _polyline(List<StrokePoint> pts) {
  final path = Path()..moveTo(pts.first.x.toDouble(), pts.first.y.toDouble());
  for (final p in pts.skip(1)) {
    path.lineTo(p.x.toDouble(), p.y.toDouble());
  }
  return path;
}

/// Opacity of each segment of a pencil stroke: the mean pressure of its two
/// samples, rounded to 1/32 (see the ambiguity note below).
List<double> pencilLevels(Stroke s) {
  final pts = s.points;
  double opacityOf(num pressure) =>
      _pencilMinOpacity + (1 - _pencilMinOpacity) * pressure / 255;
  double level(double o) => (o * 32).round() / 32;
  return [
    for (var i = 0; i < pts.length - 1; i++)
      level(opacityOf((_pressure(s, pts[i]) + _pressure(s, pts[i + 1])) / 2)),
  ];
}

// SPEC-AMBIGUITY: Section 7.7 leaves the path between samples open and does
// not say how the pencil composites where its segments meet. Straight
// segments are used. The opacity of a segment follows the mean pressure of
// its two samples, rounded to 1/32; consecutive segments of equal opacity are
// drawn as one path (so a self-crossing run is composited once), and runs
// meet with butt ends. Only the two ends of the stroke are round.
void _paintPencil(Canvas canvas, Stroke s) {
  final pts = s.points;
  final base = s.baseWidth.toDouble();
  final levels = pencilLevels(s);
  var start = 0;
  for (var i = 1; i <= levels.length; i++) {
    if (i < levels.length && levels[i] == levels[start]) continue;
    // Segments start..i-1 share one opacity: samples start..i.
    canvas.drawPath(
      _polyline(pts.sublist(start, i + 1)),
      _strokePaint(
        toColor(s.color, opacity: levels[start]),
        base,
        cap: StrokeCap.butt,
      ),
    );
    start = i;
  }
  for (final (i, p) in [(0, pts.first), (levels.length - 1, pts.last)]) {
    _dot(
      canvas,
      Offset(p.x.toDouble(), p.y.toDouble()),
      base / 2,
      toColor(s.color, opacity: levels[i]),
    );
  }
}

// SPEC-AMBIGUITY: Section 7.5.4 says a NO_PRESSURE stroke is drawn "at a fixed
// width determined by base_width"; Section 7.7.3 gives the fountain pen a
// width range of 10% to 100% and a taper. Reading used: pressure counts as
// 255 (full width), and the fountain pen taper still applies.
/// Widths of the samples of a ballpoint or fountain pen stroke (coord units).
List<double> sampleWidths(Stroke s) {
  final pts = s.points;
  final base = s.baseWidth.toDouble();
  final min = s.tool == PenTool.fountain ? _fountainMin : _ballpointMin;
  final n = pts.length;
  // Section 7.7.3.1: K = floor(0.05 N); no taper if K is 0.
  final k = s.tool == PenTool.fountain ? (0.05 * n).floor() : 0;
  return [
    for (var i = 0; i < n; i++)
      base *
          (min + (1 - min) * _pressure(s, pts[i]) / 255) *
          _taper(i, n, k, s.noTaperStart, s.noTaperEnd),
  ];
}

double _taper(int i, int n, int k, bool noStart, bool noEnd) {
  if (k == 0) return 1;
  if (i < k && !noStart) return i / k;
  if (i > n - 1 - k && !noEnd) return (n - 1 - i) / k;
  return 1;
}

void _paintVariableWidth(Canvas canvas, Stroke s) {
  final pts = s.points;
  final widths = sampleWidths(s);
  final color = toColor(s.color);

  if (widths.every((w) => (w - widths.first).abs() < 1e-9)) {
    canvas.drawPath(_polyline(pts), _strokePaint(color, widths.first));
    return;
  }

  // The union of a circle per sample and the hull between neighbours, as one
  // path with the non-zero rule (every part has the same winding), drawn in
  // one call so that overlaps are not composited twice.
  final path = Path()..fillType = PathFillType.nonZero;
  for (var i = 0; i < pts.length; i++) {
    final r = widths[i] / 2;
    if (r <= 0) continue;
    path.addOval(
      Rect.fromCircle(
        center: Offset(pts[i].x.toDouble(), pts[i].y.toDouble()),
        radius: r,
      ),
    );
  }
  for (var i = 0; i < pts.length - 1; i++) {
    _addHull(
      path,
      Offset(pts[i].x.toDouble(), pts[i].y.toDouble()),
      widths[i] / 2,
      Offset(pts[i + 1].x.toDouble(), pts[i + 1].y.toDouble()),
      widths[i + 1] / 2,
    );
  }
  canvas.drawPath(path, _fillPaint(color));
}

/// The quad between the external tangents of two circles, in clockwise order
/// on screen. Null if one circle contains the other (the circles alone cover
/// the hull).
List<Offset>? hullQuad(Offset c1, double r1, Offset c2, double r2) {
  final d = (c2 - c1).distance;
  if (d <= (r1 - r2).abs() + 1e-9 || d == 0) return null;
  final u = (c2 - c1) / d;
  final v = Offset(-u.dy, u.dx);
  final k = (r1 - r2) / d;
  final h = math.sqrt(1 - k * k);
  final m1 = u * k + v * h;
  final m2 = u * k - v * h;
  var quad = [c1 + m1 * r1, c2 + m1 * r2, c2 + m2 * r2, c1 + m2 * r1];
  var area = 0.0;
  for (var i = 0; i < 4; i++) {
    final a = quad[i];
    final b = quad[(i + 1) % 4];
    area += a.dx * b.dy - b.dx * a.dy;
  }
  // addOval is clockwise on screen (positive area with y pointing down).
  if (area < 0) quad = quad.reversed.toList();
  return quad;
}

/// Adds the hull between two circles to [path] (see [hullQuad]).
void _addHull(Path path, Offset c1, double r1, Offset c2, double r2) {
  final quad = hullQuad(c1, r1, c2, r2);
  if (quad == null) return;
  path
    ..moveTo(quad[0].dx, quad[0].dy)
    ..lineTo(quad[1].dx, quad[1].dy)
    ..lineTo(quad[2].dx, quad[2].dy)
    ..lineTo(quad[3].dx, quad[3].dy)
    ..close();
}

// Shapes (Section 7.9.5): pressure counts as 255, so every tool draws at its
// maximum width and opacity; the fountain pen has no taper.
void _paintShape(Canvas canvas, ShapeElement s) {
  final multiply = s.tool == PenTool.highlighter;
  final color = toColor(s.color);
  final width = s.baseWidth.toDouble();
  final paint = _strokePaint(color, width, multiply: multiply);

  switch (s.geometry) {
    case EllipseGeometry(
      :final cx,
      :final cy,
      :final rx,
      :final ry,
      :final rotation,
    ):
      canvas.save();
      canvas.translate(cx.toDouble(), cy.toDouble());
      canvas.rotate(rotation / 100 * math.pi / 180);
      canvas.drawPath(
        ellipsePath(Offset.zero, rx.toDouble(), ry.toDouble()),
        paint,
      );
      canvas.restore();
    case RectangleGeometry(
      :final cx,
      :final cy,
      width: final w,
      height: final h,
      :final rotation,
    ):
      canvas.save();
      canvas.translate(cx.toDouble(), cy.toDouble());
      canvas.rotate(rotation / 100 * math.pi / 180);
      canvas.drawRect(
        Rect.fromCenter(
          center: Offset.zero,
          width: w.toDouble(),
          height: h.toDouble(),
        ),
        paint,
      );
      canvas.restore();
    case LineGeometry(:final x1, :final y1, :final x2, :final y2):
      if (x1 == x2 && y1 == y2) {
        // Section 7.9.5: identical end points give a filled circle.
        _dot(
          canvas,
          Offset(x1.toDouble(), y1.toDouble()),
          width / 2,
          color,
          multiply: multiply,
        );
      } else {
        canvas.drawLine(
          Offset(x1.toDouble(), y1.toDouble()),
          Offset(x2.toDouble(), y2.toDouble()),
          paint,
        );
      }
    case TriangleGeometry(
      :final x1,
      :final y1,
      :final x2,
      :final y2,
      :final x3,
      :final y3,
    ):
      canvas.drawPath(
        Path()
          ..moveTo(x1.toDouble(), y1.toDouble())
          ..lineTo(x2.toDouble(), y2.toDouble())
          ..lineTo(x3.toDouble(), y3.toDouble())
          ..close(),
        paint,
      );
  }
}
