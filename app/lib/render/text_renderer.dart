// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:inkflux_core/inkflux_core.dart';

import 'font_resolver.dart';
import 'ink_renderer.dart' show toColor;

// Line height is 120% of the largest font size in the line (Section 8.6.1).
// SPEC-AMBIGUITY: the spec does not say where the glyphs sit inside that line
// box (how the 20% extra leading is split above and below). It is split
// evenly. Font sizes in coord units are used as logical pixels of the page
// coordinate space instead of converting to points (Section 8.4.3), which
// gives the same physical size. Bold is weight 700 of the resolved family;
// whether a missing bold face is synthesised is up to the engine.
const _lineHeight = 1.2;

ui.TextStyle _style({
  required FontRequest font,
  required int size,
  required InkColor color,
  required bool bold,
  required bool italic,
  bool underline = false,
  bool strikethrough = false,
}) {
  final decorations = [
    if (underline) ui.TextDecoration.underline,
    if (strikethrough) ui.TextDecoration.lineThrough,
  ];
  return ui.TextStyle(
    color: toColor(color),
    fontSize: size.toDouble(),
    fontFamily: font.family,
    fontFamilyFallback: fallbackFamilies(font),
    fontWeight: bold ? ui.FontWeight.w700 : ui.FontWeight.w400,
    fontStyle: italic ? ui.FontStyle.italic : ui.FontStyle.normal,
    height: _lineHeight,
    leadingDistribution: ui.TextLeadingDistribution.even,
    decoration: decorations.isEmpty
        ? ui.TextDecoration.none
        : ui.TextDecoration.combine(decorations),
    // Underline and strike-through use the colour of the span (Section 8.3.1).
    decorationColor: toColor(color),
  );
}

/// Lays out [t] in a box of its width. Sizes are in coord units, so the
/// paragraph scales with the page.
ui.Paragraph layoutText(TextElement t) {
  final builder = ui.ParagraphBuilder(
    ui.ParagraphStyle(
      textDirection: ui.TextDirection.ltr,
      textAlign: ui.TextAlign.left,
      fontSize: t.fontSize.toDouble(),
      fontFamily: t.font.family,
      height: _lineHeight,
      textHeightBehavior: const ui.TextHeightBehavior(),
    ),
  );

  final runes = t.content.runes.toList();
  final cuts = <int>{0, runes.length};
  for (final s in t.spans) {
    cuts
      ..add(s.start.clamp(0, runes.length))
      ..add(s.end.clamp(0, runes.length));
  }
  final sorted = cuts.toList()..sort();
  for (var i = 0; i < sorted.length - 1; i++) {
    final a = sorted[i];
    final b = sorted[i + 1];
    TextStyleOverride? o;
    for (final s in t.spans) {
      if (s.start <= a && b <= s.end) {
        o = s.style;
        break;
      }
    }
    builder.pushStyle(
      _style(
        font: o?.font ?? t.font,
        size: o?.fontSize ?? t.fontSize,
        color: o?.color ?? t.color,
        bold: o?.bold ?? t.bold,
        italic: o?.italic ?? t.italic,
        underline: o?.underline ?? false,
        strikethrough: o?.strikethrough ?? false,
      ),
    );
    builder.addText(String.fromCharCodes(runes.sublist(a, b)));
    builder.pop();
  }

  // SPEC-AMBIGUITY: Section 8.6.3 requires UAX #14 line breaking and breaks
  // between grapheme clusters for words wider than the box. The engine's
  // paragraph layout is used and not verified against the rule for every
  // script; an overlong word is broken by the engine.
  return builder.build()
    ..layout(ui.ParagraphConstraints(width: t.width.toDouble()));
}

/// Draws [t], clipped to its box (Section 8.6.5).
void paintText(ui.Canvas canvas, TextElement t) {
  final paragraph = layoutText(t);
  canvas
    ..save()
    ..clipRect(
      ui.Rect.fromLTWH(
        t.x.toDouble(),
        t.y.toDouble(),
        t.width.toDouble(),
        t.height.toDouble(),
      ),
    )
    ..drawParagraph(paragraph, ui.Offset(t.x.toDouble(), t.y.toDouble()))
    ..restore();
  paragraph.dispose();
}
