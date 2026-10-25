// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:inkflux_core/inkflux_core.dart';

/// What the pen does when it touches the page.
enum EditorTool { ballpoint, fountain, pencil, highlighter, eraser }

extension EditorToolPen on EditorTool {
  /// The ink tool for a drawing tool; null for the eraser.
  PenTool? get pen => switch (this) {
    EditorTool.ballpoint => PenTool.ballpoint,
    EditorTool.fountain => PenTool.fountain,
    EditorTool.pencil => PenTool.pencil,
    EditorTool.highlighter => PenTool.highlighter,
    EditorTool.eraser => null,
  };
}

/// Colours offered for the pens.
const penPalette = <InkColor>[
  InkColor(20, 24, 43, 255),
  InkColor(53, 72, 232, 255),
  InkColor(229, 72, 77, 255),
  InkColor(31, 157, 107, 255),
  InkColor(245, 158, 11, 255),
  InkColor(139, 92, 246, 255),
];

/// Opacity of a new highlighter stroke: Section 7.7.5 recommends `0x66`
/// (40%) for a writer without a preference. It is the alpha of the colour.
const highlighterAlpha = 0x66;

/// Colours offered for the highlighter.
const highlighterPalette = <InkColor>[
  InkColor(255, 235, 59, highlighterAlpha),
  InkColor(124, 252, 0, highlighterAlpha),
  InkColor(255, 128, 171, highlighterAlpha),
  InkColor(100, 210, 255, highlighterAlpha),
];

/// Widths in coord units (1/100 mm) that the width control offers.
const penWidthRange = (min: 20, max: 200);
const highlighterWidthRange = (min: 200, max: 800);

/// The tool, and colour and width of each pen. Not saved in the note.
class ToolState extends ChangeNotifier {
  EditorTool _tool = EditorTool.ballpoint;
  final _colors = <EditorTool, InkColor>{
    EditorTool.ballpoint: penPalette[0],
    EditorTool.fountain: penPalette[1],
    EditorTool.pencil: penPalette[0],
    EditorTool.highlighter: highlighterPalette[0],
  };
  final _widths = <EditorTool, int>{
    EditorTool.ballpoint: 40,
    EditorTool.fountain: 70,
    EditorTool.pencil: 50,
    EditorTool.highlighter: 450,
  };
  bool _fingerDraws = false;

  EditorTool get tool => _tool;
  set tool(EditorTool value) {
    if (value == _tool) return;
    _tool = value;
    notifyListeners();
  }

  /// Touch with a finger draws (otherwise it pans and zooms; the pen draws).
  bool get fingerDraws => _fingerDraws;
  set fingerDraws(bool value) {
    if (value == _fingerDraws) return;
    _fingerDraws = value;
    notifyListeners();
  }

  /// Colour of [tool]; the eraser has none.
  InkColor? colorOf(EditorTool tool) => _colors[tool];
  int? widthOf(EditorTool tool) => _widths[tool];

  void setColor(EditorTool tool, InkColor color) {
    if (!_colors.containsKey(tool)) return;
    _colors[tool] = color;
    notifyListeners();
  }

  void setWidth(EditorTool tool, int width) {
    if (!_widths.containsKey(tool)) return;
    _widths[tool] = width;
    notifyListeners();
  }
}
