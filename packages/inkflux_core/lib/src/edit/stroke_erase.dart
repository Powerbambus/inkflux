// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Erasing part of a stroke (spec Section 7.6.1).
library;

import 'dart:math' as math;

import '../elements.dart';

/// What remains of [stroke] after the disc around ([x], [y]) with [reach]
/// (coord units, measured on the path of the stroke) is erased.
///
/// Returns null if the disc does not touch the path, so the stroke stays as
/// it is. Returns an empty list if nothing remains. Otherwise the remaining
/// parts are new strokes in drawing order: the first keeps the id of
/// [stroke], the others get one from [newId]. All keep color, tool, width and
/// flags. Where the path was cut, the new end lies on the border of the disc
/// (position, pressure, time and tilt interpolated), and a fountain pen
/// stroke gets no taper at a cut end. Timestamps start at 0 in every part.
List<Stroke>? eraseFromStroke(
  Stroke stroke,
  double x,
  double y,
  double reach,
  int Function() newId,
) {
  final pts = stroke.points;
  final r2 = reach * reach;
  bool inside(StrokePoint p) {
    final dx = p.x - x;
    final dy = p.y - y;
    return dx * dx + dy * dy <= r2;
  }

  if (pts.length == 1) return inside(pts[0]) ? const [] : null;

  final isIn = [for (final p in pts) inside(p)];
  final parts = <_Part>[];
  var cur = <StrokePoint>[];
  var startCut = false;
  var touched = false;

  void close({required bool endCut}) {
    if (cur.isNotEmpty) parts.add(_Part(cur, startCut, endCut));
    cur = [];
  }

  for (var i = 0; i < pts.length; i++) {
    if (isIn[i]) {
      touched = true;
    } else {
      cur.add(pts[i]);
    }
    if (i == pts.length - 1) break;

    final a = pts[i];
    final b = pts[i + 1];
    final dx = (b.x - a.x).toDouble();
    final dy = (b.y - a.y).toDouble();
    final fx = a.x - x;
    final fy = a.y - y;
    final qa = dx * dx + dy * dy;
    final qb = fx * dx + fy * dy;
    final qc = fx * fx + fy * fy - r2;
    // The part of the segment inside the disc, as parameters of the segment.
    double? t0;
    double? t1;
    if (qa > 0) {
      final disc = qb * qb - qa * qc;
      if (disc > 0) {
        final root = math.sqrt(disc);
        final lo = math.max(0.0, (-qb - root) / qa);
        final hi = math.min(1.0, (-qb + root) / qa);
        if (lo < hi) {
          t0 = lo;
          t1 = hi;
        }
      }
    }
    if (t0 == null || t1 == null) continue;
    touched = true;
    if (!isIn[i] && !isIn[i + 1]) {
      // Passes through the disc between two kept samples.
      cur.add(_lerp(a, b, t0));
      close(endCut: true);
      cur = [_lerp(a, b, t1)];
      startCut = true;
    } else if (!isIn[i]) {
      cur.add(_lerp(a, b, t0));
      close(endCut: true);
    } else if (!isIn[i + 1]) {
      cur = [_lerp(a, b, t1)];
      startCut = true;
    }
  }
  close(endCut: false);
  if (!touched) return null;

  final out = <Stroke>[];
  for (final part in parts) {
    if (_hasNoLength(part.points)) continue;
    final base = part.points.first.timestamp ?? 0;
    final fountain = stroke.tool == PenTool.fountain;
    out.add(
      Stroke(
        id: out.isEmpty ? stroke.id : newId(),
        tool: stroke.tool,
        sourceToolType: stroke.sourceToolType,
        color: stroke.color,
        baseWidth: stroke.baseWidth,
        createdAt: stroke.createdAt,
        points: [
          for (final p in part.points)
            if (stroke.hasTimestamps && p.timestamp != null)
              _withTime(p, p.timestamp! - base)
            else
              p,
        ],
        noPressure: stroke.noPressure,
        noTaperStart: stroke.noTaperStart || (part.startCut && fountain),
        noTaperEnd: stroke.noTaperEnd || (part.endCut && fountain),
        hasTimestamps: stroke.hasTimestamps,
      ),
    );
  }
  return out;
}

final class _Part {
  _Part(this.points, this.startCut, this.endCut);

  final List<StrokePoint> points;
  final bool startCut;
  final bool endCut;
}

bool _hasNoLength(List<StrokePoint> p) =>
    p.length > 1 && p.every((e) => e.x == p.first.x && e.y == p.first.y);

StrokePoint _withTime(StrokePoint p, int t) => StrokePoint(
  x: p.x,
  y: p.y,
  pressure: p.pressure,
  timestamp: t,
  tiltX: p.tiltX,
  tiltY: p.tiltY,
  azimuth: p.azimuth,
);

int _mix(int a, int b, double t) => (a + (b - a) * t).round();

int? _mixOpt(int? a, int? b, double t) =>
    a == null || b == null ? null : _mix(a, b, t);

StrokePoint _lerp(StrokePoint a, StrokePoint b, double t) => StrokePoint(
  x: _mix(a.x, b.x, t),
  y: _mix(a.y, b.y, t),
  pressure: _mix(a.pressure, b.pressure, t).clamp(0, 255),
  timestamp: _mixOpt(a.timestamp, b.timestamp, t),
  tiltX: _mixOpt(a.tiltX, b.tiltX, t),
  tiltY: _mixOpt(a.tiltY, b.tiltY, t),
  // The azimuth is an angle; the nearer end is used instead of a mean across
  // the wrap-around.
  azimuth: t < 0.5 ? a.azimuth : b.azimuth,
);
