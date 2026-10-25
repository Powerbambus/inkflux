// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

/// The design tokens of the app (from the design boards), as a theme
/// extension: widgets read `Theme.of(context).extension<InkTokens>()` instead
/// of colours of their own.
@immutable
class InkTokens extends ThemeExtension<InkTokens> {
  const InkTokens({
    required this.background,
    required this.surface,
    required this.surfaceAlt,
    required this.border,
    required this.borderStrong,
    required this.text,
    required this.textSecondary,
    required this.muted,
    required this.subtle,
    required this.accent,
    required this.onAccent,
    required this.success,
    required this.danger,
    required this.dangerBackground,
    required this.dangerForeground,
    required this.backdrop,
    required this.paper,
    required this.paperDots,
    required this.paperGrid,
    required this.paperRuled,
    required this.paperInk,
    required this.badge,
    required this.shadow,
  });

  /// The accent of the design (light: #3548E8, dark: #5A68F5).
  static const lightAccent = Color(0xFF3548E8);
  static const darkAccent = Color(0xFF5A68F5);

  static const light = InkTokens(
    background: Color(0xFFF4F5F7),
    surface: Color(0xFFFFFFFF),
    surfaceAlt: Color(0xFFF0F1F5),
    border: Color(0xFFE2E4EB),
    borderStrong: Color(0xFFC5C9D6),
    text: Color(0xFF14182B),
    textSecondary: Color(0xFF3A4058),
    muted: Color(0xFF5B6178),
    subtle: Color(0xFF8A90A6),
    accent: lightAccent,
    onAccent: Color(0xFFFFFFFF),
    success: Color(0xFF1F9D6B),
    danger: Color(0xFFE5484D),
    dangerBackground: Color(0xFFFDE8E8),
    dangerForeground: Color(0xFF8A1C1C),
    backdrop: Color(0xFFD5D8E2),
    paper: Color(0xFFFFFFFF),
    paperDots: Color(0xFFC5C9D6),
    paperGrid: Color(0xFFE6E8EF),
    paperRuled: Color(0xFFDDE0EA),
    paperInk: Color(0xFF14182B),
    badge: Color(0xFF14182B),
    shadow: Color(0x0F14182B),
  );

  static const dark = InkTokens(
    background: Color(0xFF0E111C),
    surface: Color(0xFF171B29),
    surfaceAlt: Color(0xFF232839),
    border: Color(0xFF2B3045),
    borderStrong: Color(0xFF3A4160),
    text: Color(0xFFECEEF6),
    textSecondary: Color(0xFFC3C8DA),
    muted: Color(0xFF9AA1BA),
    subtle: Color(0xFF6B7290),
    accent: darkAccent,
    onAccent: Color(0xFFFFFFFF),
    success: Color(0xFF1F9D6B),
    danger: Color(0xFFE5484D),
    dangerBackground: Color(0xFF3A1D22),
    dangerForeground: Color(0xFFFFB4B4),
    backdrop: Color(0xFF0A0C14),
    paper: Color(0xFF1E2336),
    paperDots: Color(0xFF3A4160),
    paperGrid: Color(0xFF2A3048),
    paperRuled: Color(0xFF2A3048),
    paperInk: Color(0xFFE6E8F2),
    badge: Color(0xFF2F3550),
    shadow: Color(0x0F000000),
  );

  final Color background;
  final Color surface;

  /// Segmented controls and subtle fills.
  final Color surfaceAlt;
  final Color border;
  final Color borderStrong;
  final Color text;
  final Color textSecondary;
  final Color muted;
  final Color subtle;
  final Color accent;
  final Color onAccent;
  final Color success;
  final Color danger;
  final Color dangerBackground;
  final Color dangerForeground;

  /// The dimmed area behind a dialog.
  final Color backdrop;

  /// The paper of a preview and its pattern colours.
  final Color paper;
  final Color paperDots;
  final Color paperGrid;
  final Color paperRuled;
  final Color paperInk;
  final Color badge;
  final Color shadow;

  /// The accent at [amount] (0 to 1) over [base]; the design's
  /// `color-mix(in srgb, accent 12%, surface)`.
  Color tint(double amount, [Color? base]) =>
      Color.lerp(base ?? surface, accent, amount)!;

  InkTokens withAccent(Color accent) => InkTokens(
    background: background,
    surface: surface,
    surfaceAlt: surfaceAlt,
    border: border,
    borderStrong: borderStrong,
    text: text,
    textSecondary: textSecondary,
    muted: muted,
    subtle: subtle,
    accent: accent,
    onAccent: onAccent,
    success: success,
    danger: danger,
    dangerBackground: dangerBackground,
    dangerForeground: dangerForeground,
    backdrop: backdrop,
    paper: paper,
    paperDots: paperDots,
    paperGrid: paperGrid,
    paperRuled: paperRuled,
    paperInk: paperInk,
    badge: badge,
    shadow: shadow,
  );

  @override
  InkTokens copyWith({Color? accent}) => withAccent(accent ?? this.accent);

  @override
  InkTokens lerp(InkTokens? other, double t) => t < 0.5 ? this : other ?? this;
}

extension InkTokensOf on BuildContext {
  InkTokens get ink => Theme.of(this).extension<InkTokens>()!;
}
