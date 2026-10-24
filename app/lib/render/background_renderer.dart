// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui';

import 'package:inkflux_core/inkflux_core.dart';

import 'ink_renderer.dart' show toColor;

/// Draws the page surface and its pattern in page coordinates (spec Section
/// 6.3.2).
///
/// [pixelInCoord] is the size of one physical display pixel in coord units,
/// for the rules that are stated in physical pixels.
void paintBackground(
  Canvas canvas,
  PageBackground bg,
  int width,
  int height,
  double pixelInCoord,
) {
  final page = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
  // SPEC-AMBIGUITY: the backdrop under a translucent surface is the host's
  // choice (Section 6.3.2) but the highlighter multiplies with "everything
  // beneath" it (Section 7.7.5). White is used, so multiply is defined.
  canvas.drawRect(page, Paint()..color = const Color(0xFFFFFFFF));
  canvas.drawRect(page, Paint()..color = toColor(bg.surfaceColor));

  final fg = bg.patternColor;
  final spacing = bg.spacing;
  if (bg.kind == BackgroundKind.blank || fg == null || spacing == null) return;
  // A pattern denser than a physical pixel cannot be resolved; skipping it
  // also keeps the number of lines bounded.
  if (spacing < pixelInCoord) return;

  // SPEC-AMBIGUITY: Section 6.3.2 excludes lines at Y less than top_margin
  // and names no end. A line at exactly top_margin is drawn, and so is one at
  // exactly the page width or height (the loops below use <=).
  final top = bg.topMargin.toDouble();
  final w = width.toDouble();
  final h = height.toDouble();
  final step = spacing.toDouble();

  switch (bg.kind) {
    case BackgroundKind.ruled || BackgroundKind.grid:
      final lineWidth = (bg.lineWidth ?? 0) > 0
          ? bg.lineWidth!.toDouble()
          : pixelInCoord;
      final path = Path();
      for (var k = 1; k * spacing <= height; k++) {
        final y = k * step;
        if (y < top) continue;
        path
          ..moveTo(0, y)
          ..lineTo(w, y);
      }
      if (bg.kind == BackgroundKind.grid) {
        for (var k = 1; k * spacing <= width; k++) {
          final x = k * step;
          path
            ..moveTo(x, top)
            ..lineTo(x, h);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = lineWidth < pixelInCoord ? pixelInCoord : lineWidth
          ..color = toColor(fg, opacity: 0.2),
      );
    case BackgroundKind.dotted:
      final diameter = step * 0.2 < pixelInCoord ? pixelInCoord : step * 0.2;
      final points = <Offset>[];
      for (var j = 1; j * spacing <= height; j++) {
        final y = j * step;
        if (y < top) continue;
        for (var k = 1; k * spacing <= width; k++) {
          points.add(Offset(k * step, y));
        }
      }
      canvas.drawPoints(
        PointMode.points,
        points,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = diameter
          ..isAntiAlias = true
          ..color = toColor(fg, opacity: 0.25),
      );
    case BackgroundKind.blank:
      break;
  }
}
