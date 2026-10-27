// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// An icon of the design: stroked paths in a 24 by 24 box, given as SVG path
/// data, so that the app uses the drawings of the design boards.
class InkIconData {
  const InkIconData(this.paths, {this.filled = false});

  final List<String> paths;

  /// Fill the shapes instead of stroking them (the dots of a menu).
  final bool filled;
}

/// A rounded rectangle as path data.
String _rr(double x, double y, double w, double h, double r) =>
    'M${x + r} ${y}H${x + w - r}a$r $r 0 0 1 $r ${r}V${y + h - r}'
    'a$r $r 0 0 1 -$r ${r}H${x + r}a$r $r 0 0 1 -$r -${r}V${y + r}'
    'a$r $r 0 0 1 $r -${r}z';

String _circle(double cx, double cy, double r) =>
    'M${cx - r} ${cy}a$r $r 0 1 0 ${2 * r} 0a$r $r 0 1 0 -${2 * r} 0z';

/// The icons of the editor and the page overview.
abstract final class InkIcons {
  static const back = InkIconData(['M15 5l-7 7 7 7']);
  static const chevronLeft = InkIconData(['M15 5l-7 7 7 7']);
  static const chevronRight = InkIconData(['M9 5l7 7-7 7']);
  static const undo = InkIconData(['M9 7L4 12l5 5', 'M4 12h10a6 6 0 010 8h-2']);
  static const redo = InkIconData(['M15 7l5 5-5 5', 'M20 12H10a6 6 0 000 8h2']);
  static final pages = InkIconData([_rr(5, 3.5, 14, 17, 2), 'M9 8h6M9 12h6']);
  static const more = InkIconData([
    'M5 12m-1.5 0a1.5 1.5 0 103 0a1.5 1.5 0 10-3 0',
    'M12 12m-1.5 0a1.5 1.5 0 103 0a1.5 1.5 0 10-3 0',
    'M19 12m-1.5 0a1.5 1.5 0 103 0a1.5 1.5 0 10-3 0',
  ], filled: true);
  static const chevronUp = InkIconData(['M5 15l7-7 7 7']);
  static const chevronDown = InkIconData(['M5 9l7 7 7-7']);
  static const layers = InkIconData([
    'M12 3l9 5-9 5-9-5 9-5z',
    'M3 12l9 5 9-5',
    'M3 16l9 5 9-5',
  ]);
  static const plus = InkIconData(['M12 5v14M5 12h14']);
  static const check = InkIconData(['M5 12.5l4.5 4.5L19 7']);
  static const close = InkIconData(['M6 6l12 12M18 6L6 18']);

  // The pens. The ballpoint is the pen of the design; the fountain pen shows
  // a nib, the pencil a hexagonal body with a sharpened end.
  static const ballpoint = InkIconData([
    'M4 20l1-4L16.5 4.5a2.1 2.1 0 013 3L8 19l-4 1z',
    'M14 7l3 3',
  ]);
  static final fountain = InkIconData([
    'M12 3l5.5 8L12 21 6.5 11 12 3z',
    'M12 13v8',
    _circle(12, 10, 1.3),
  ]);
  static const pencil = InkIconData([
    'M5 19l1.2-4.2L16 5a2 2 0 012.8 0l.2.2a2 2 0 010 2.8L9.2 17.8 5 19z',
    'M14 7l3 3',
    'M6.2 14.8l3 3',
  ]);
  static const highlighter = InkIconData([
    'M14.5 3.5l6 6L11 19l-6-6 9.5-9.5z',
    'M4 21h6',
  ]);
  static const eraser = InkIconData([
    'M8.5 20H20',
    'M5.5 15.5L14 7a2 2 0 012.8 0l2.2 2.2a2 2 0 010 2.8L11 20H8l-2.5-2.5a2 2 0 010-2z',
  ]);

  static final duplicate = InkIconData([
    _rr(8, 8, 12, 12, 2),
    'M16 8V6a2 2 0 00-2-2H6a2 2 0 00-2 2v8a2 2 0 002 2h2',
  ]);
  static final duplicateSelection = InkIconData([
    _rr(4, 4, 11, 11, 2),
    _rr(9, 9, 11, 11, 2),
  ]);
  static const cut = InkIconData([
    'M9 6a3 3 0 11-6 0 3 3 0 016 0',
    'M9 18a3 3 0 11-6 0 3 3 0 016 0',
    'M8.5 7.5L20 19',
    'M8.5 16.5L20 5',
  ]);
  static final paste = InkIconData([_rr(5, 4, 14, 17, 2), _rr(9, 2, 6, 4, 1)]);
  static const trash = InkIconData([
    'M4 7h16',
    'M10 11v6M14 11v6',
    'M6 7l1 12a2 2 0 002 2h6a2 2 0 002-2l1-12',
    'M9 7V4h6v3',
  ]);
  static const moveTo = InkIconData(['M4 12h11', 'M11 7l5 5-5 5', 'M20 5v14']);
  static final select = InkIconData([
    _rr(4, 4, 16, 16, 3),
    'M8.5 12.5l2.5 2.5 4.5-5.5',
  ]);

  /// The select tool: a dashed selection box and a pointer.
  static const selectInk = InkIconData([
    'M4 8V6a2 2 0 012-2h2',
    'M12 4h2a2 2 0 012 2v2',
    'M4 12v2a2 2 0 002 2h2',
    'M12 12l8 3.2-3.6 1.4-1.4 3.6z',
  ]);
  static const text = InkIconData(['M5 7V5h14v2', 'M12 5v14', 'M9 19h6']);

  /// A hand: finger input.
  static const touch = InkIconData([
    'M9 11.5V5.5a1.5 1.5 0 013 0V10.5',
    'M12 10V4.5a1.5 1.5 0 013 0V11',
    'M15 11V6.5a1.5 1.5 0 013 0V15a6 6 0 01-6 6h-.8a6 6 0 01-4.9-2.5L4 14.5a1.5 1.5 0 012.3-1.9L9 15.5v-4',
  ]);

  /// The laser pointer: a dot with rays.
  static const laser = InkIconData([
    'M12 9a3 3 0 100 6 3 3 0 100-6',
    'M12 3v3M12 18v3M3 12h3M18 12h3',
    'M5.6 5.6l2.1 2.1M16.3 16.3l2.1 2.1M18.4 5.6l-2.1 2.1M7.7 16.3l-2.1 2.1',
  ]);
  static const fullscreen = InkIconData([
    'M4 9V5a1 1 0 011-1h4',
    'M15 4h4a1 1 0 011 1v4',
    'M20 15v4a1 1 0 01-1 1h-4',
    'M9 20H5a1 1 0 01-1-1v-4',
  ]);
  static const exitFullscreen = InkIconData([
    'M9 4v4a1 1 0 01-1 1H4',
    'M20 9h-4a1 1 0 01-1-1V4',
    'M15 20v-4a1 1 0 011-1h4',
    'M4 15h4a1 1 0 011 1v4',
  ]);
  static final image = InkIconData([
    _rr(3.5, 5, 17, 14, 2),
    'M3.5 16l5-5 4 4 3-3 5 5',
    'M8 9.5a1 1 0 102 0 1 1 0 10-2 0',
  ]);
  static const crop = InkIconData([
    'M7 3v12a2 2 0 002 2h12',
    'M3 7h12a2 2 0 012 2v12',
  ]);
  static final toFront = InkIconData([
    _rr(8, 8, 12, 12, 2),
    'M4 15V6a2 2 0 012-2h9',
  ]);
  static final toBack = InkIconData([
    _rr(4, 4, 12, 12, 2),
    'M9 20h9a2 2 0 002-2V9',
  ]);
  static const rotateLeft = InkIconData(['M4 12a8 8 0 108-8', 'M4 5v5h5']);
  static const rotateRight = InkIconData(['M20 12a8 8 0 11-8-8', 'M20 5v5h-5']);
  static const resetCrop = InkIconData(['M4 12a8 8 0 108-8', 'M4 5v5h5']);
  static final brokenPage = InkIconData([
    _rr(5, 3.5, 14, 17, 2),
    'M9 9l6 6M15 9l-6 6',
  ]);
}

/// Draws an [InkIconData] at [size] logical pixels in [color].
class InkIcon extends StatelessWidget {
  const InkIcon(
    this.icon, {
    super.key,
    this.size = 22,
    this.color,
    this.strokeWidth = 1.8,
  });

  final InkIconData icon;
  final double size;
  final Color? color;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? const Color(0xFF000000);
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _IconPainter(icon, c, strokeWidth)),
      ),
    );
  }
}

class _IconPainter extends CustomPainter {
  _IconPainter(this.icon, this.color, this.strokeWidth);

  final InkIconData icon;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final paint = Paint()
      ..color = color
      ..style = icon.filled ? PaintingStyle.fill : PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    for (final d in icon.paths) {
      canvas.drawPath(parseSvgPath(d), paint);
    }
  }

  @override
  bool shouldRepaint(_IconPainter old) =>
      old.icon != icon || old.color != color || old.strokeWidth != strokeWidth;
}

/// Parses SVG path data (M L H V C S Q A Z, absolute and relative).
///
/// Only what the icons use is supported; other commands throw a
/// [FormatException], which a test of every icon catches.
Path parseSvgPath(String d) {
  final s = _Scanner(d);
  final path = Path();
  var x = 0.0, y = 0.0; // current point
  var sx = 0.0, sy = 0.0; // start of the sub-path
  double? cx, cy; // last cubic control point, for S
  String? cmd;
  while (true) {
    s.skipSeparators();
    if (s.done) break;
    if (s.atCommand) cmd = s.takeCommand();
    if (cmd == null) {
      throw FormatException('path data starts without a command', d);
    }
    final rel = cmd.toLowerCase() == cmd;
    final c = cmd.toLowerCase();
    double px(double v) => rel ? x + v : v;
    double py(double v) => rel ? y + v : v;
    switch (c) {
      case 'm':
        final nx = px(s.number()), ny = py(s.number());
        path.moveTo(nx, ny);
        x = sx = nx;
        y = sy = ny;
        // Further pairs after a moveto are linetos.
        cmd = rel ? 'l' : 'L';
        cx = cy = null;
      case 'l':
        x = px(s.number());
        y = py(s.number());
        path.lineTo(x, y);
        cx = cy = null;
      case 'h':
        x = rel ? x + s.number() : s.number();
        path.lineTo(x, y);
        cx = cy = null;
      case 'v':
        y = rel ? y + s.number() : s.number();
        path.lineTo(x, y);
        cx = cy = null;
      case 'c':
        final x1 = px(s.number()), y1 = py(s.number());
        final x2 = px(s.number()), y2 = py(s.number());
        final nx = px(s.number()), ny = py(s.number());
        path.cubicTo(x1, y1, x2, y2, nx, ny);
        cx = x2;
        cy = y2;
        x = nx;
        y = ny;
      case 's':
        final x1 = cx == null ? x : 2 * x - cx;
        final y1 = cy == null ? y : 2 * y - cy;
        final x2 = px(s.number()), y2 = py(s.number());
        final nx = px(s.number()), ny = py(s.number());
        path.cubicTo(x1, y1, x2, y2, nx, ny);
        cx = x2;
        cy = y2;
        x = nx;
        y = ny;
      case 'q':
        final x1 = px(s.number()), y1 = py(s.number());
        final nx = px(s.number()), ny = py(s.number());
        path.quadraticBezierTo(x1, y1, nx, ny);
        x = nx;
        y = ny;
        cx = cy = null;
      case 'a':
        final rx = s.number(), ry = s.number();
        final rot = s.number();
        final large = s.flag(), sweep = s.flag();
        final nx = px(s.number()), ny = py(s.number());
        if (rx == 0 || ry == 0) {
          path.lineTo(nx, ny);
        } else {
          path.arcToPoint(
            Offset(nx, ny),
            radius: Radius.elliptical(rx.abs(), ry.abs()),
            rotation: rot * math.pi / 180,
            largeArc: large,
            clockwise: sweep,
          );
        }
        x = nx;
        y = ny;
        cx = cy = null;
      case 'z':
        path.close();
        x = sx;
        y = sy;
        cx = cy = null;
        cmd = null;
      default:
        throw FormatException('unsupported path command "$cmd"', d);
    }
  }
  return path;
}

class _Scanner {
  _Scanner(this.d);

  final String d;
  int i = 0;

  static final _number = RegExp(r'[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?');

  bool get done => i >= d.length;

  void skipSeparators() {
    while (i < d.length && (d[i] == ' ' || d[i] == ',' || d[i] == '\n')) {
      i++;
    }
  }

  bool get atCommand => RegExp('[A-Za-z]').hasMatch(d[i]);

  String takeCommand() => d[i++];

  double number() {
    skipSeparators();
    final m = _number.matchAsPrefix(d, i);
    if (m == null) throw FormatException('number expected at $i', d);
    i = m.end;
    return double.parse(m.group(0)!);
  }

  /// An arc flag: one digit, possibly written without a separator.
  bool flag() {
    skipSeparators();
    final c = d[i++];
    if (c != '0' && c != '1') throw FormatException('flag expected at $i', d);
    return c == '1';
  }
}
