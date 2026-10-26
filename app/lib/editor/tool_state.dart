// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:inkflux_core/inkflux_core.dart';

/// What the pen does when it touches the page.
enum EditorTool {
  ballpoint,
  fountain,
  pencil,
  highlighter,
  eraser,
  select,
  text,
  laser,
}

/// The brushes behind the pen button of the toolbar.
const brushes = [EditorTool.ballpoint, EditorTool.fountain, EditorTool.pencil];

extension EditorToolPen on EditorTool {
  /// True for the ballpoint, the fountain pen and the pencil.
  bool get isBrush => brushes.contains(this);

  /// The ink tool for a drawing tool; null for the eraser.
  PenTool? get pen => switch (this) {
    EditorTool.ballpoint => PenTool.ballpoint,
    EditorTool.fountain => PenTool.fountain,
    EditorTool.pencil => PenTool.pencil,
    EditorTool.highlighter => PenTool.highlighter,
    EditorTool.eraser ||
    EditorTool.select ||
    EditorTool.text ||
    EditorTool.laser => null,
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

/// Font sizes of the text tool in coord units (Section 8.4.3: 353 is about
/// 10 pt, 423 about 12 pt, 706 about 20 pt).
const textSizeRange = (min: 200, max: 2000);

/// The size of the laser pointer dot, in logical pixels on the screen.
const laserSizeRange = (min: 4, max: 30);

/// Widths in coord units (1/100 mm) that the width control offers.
const penWidthRange = (min: 20, max: 200);
const highlighterWidthRange = (min: 200, max: 800);

/// Whether the eraser removes whole strokes or part of a stroke.
enum EraserMode { wholeStroke, partialStroke }

/// The tool, and colour and width of each pen. Not saved in the note; see
/// `ToolStatePersistence` for how it is kept between runs.
class ToolState extends ChangeNotifier {
  EditorTool _tool = EditorTool.ballpoint;
  final _colors = <EditorTool, InkColor>{
    EditorTool.ballpoint: penPalette[0],
    EditorTool.fountain: penPalette[1],
    EditorTool.pencil: penPalette[0],
    EditorTool.highlighter: highlighterPalette[0],
    EditorTool.text: penPalette[0],
    EditorTool.laser: InkColor(229, 72, 77, 255),
  };
  final _widths = <EditorTool, int>{
    EditorTool.ballpoint: 40,
    EditorTool.fountain: 70,
    EditorTool.pencil: 50,
    EditorTool.highlighter: 450,
    EditorTool.text: 423,
    EditorTool.laser: 9,
  };
  EraserMode _eraserMode = EraserMode.wholeStroke;
  bool _fingerDraws = false;
  bool _shapeSnap = true;
  bool _textBold = false;
  bool _textItalic = false;
  GenericFamily _textFamily = GenericFamily.sansSerif;

  EditorTool get tool => _tool;
  set tool(EditorTool value) {
    if (value == _tool) return;
    _tool = value;
    if (value.isBrush) _lastBrush = value;
    if (_colors.containsKey(value)) _styleTool = value;
    notifyListeners();
  }

  EditorTool _styleTool = EditorTool.ballpoint;

  /// The tool whose colour and width the toolbar shows: the selected one, or
  /// for the eraser and the selection the last one that draws, so that the
  /// toolbar keeps its shape.
  EditorTool get styleTool => _styleTool;

  /// Whether the selected tool has a colour and a width to change.
  bool get styleActive => _colors.containsKey(_tool);

  EditorTool _lastBrush = EditorTool.ballpoint;

  /// The brush the pen button selects: the one used last.
  EditorTool get lastBrush => _lastBrush;

  /// What the eraser removes. Chosen in the toolbar while the eraser is
  /// selected.
  EraserMode get eraserMode => _eraserMode;
  set eraserMode(EraserMode value) {
    if (value == _eraserMode) return;
    _eraserMode = value;
    notifyListeners();
  }

  /// Touch with a finger draws (otherwise it pans and zooms; the pen draws).
  bool get fingerDraws => _fingerDraws;
  set fingerDraws(bool value) {
    if (value == _fingerDraws) return;
    _fingerDraws = value;
    notifyListeners();
  }

  /// Holding the pen still at the end of a stroke turns it into the nearest
  /// standard shape.
  bool get shapeSnap => _shapeSnap;
  set shapeSnap(bool value) {
    if (value == _shapeSnap) return;
    _shapeSnap = value;
    notifyListeners();
  }

  /// The style of new text boxes besides colour and size.
  bool get textBold => _textBold;
  set textBold(bool v) {
    if (v == _textBold) return;
    _textBold = v;
    notifyListeners();
  }

  bool get textItalic => _textItalic;
  set textItalic(bool v) {
    if (v == _textItalic) return;
    _textItalic = v;
    notifyListeners();
  }

  GenericFamily get textFamily => _textFamily;
  set textFamily(GenericFamily v) {
    if (v == _textFamily) return;
    _textFamily = v;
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

  /// The state as JSON, for [restore].
  Map<String, Object?> toJson() => {
    'version': 1,
    'tool': _tool.name,
    'last_brush': _lastBrush.name,
    'style_tool': _styleTool.name,
    'finger_draws': _fingerDraws,
    'eraser_mode': _eraserMode.name,
    'shape_snap': _shapeSnap,
    'text_bold': _textBold,
    'text_italic': _textItalic,
    'text_family': _textFamily.cssName,
    'colors': {for (final e in _colors.entries) e.key.name: e.value.argb},
    'widths': {for (final e in _widths.entries) e.key.name: e.value},
  };

  /// Takes the values of [json] (from [toJson]). Lenient: whatever is
  /// missing or of the wrong type keeps its value, and widths are held to
  /// the range of the tool, so a damaged file never breaks the editor.
  void restore(Object? json) {
    if (json is! Map) return;
    EditorTool? named(Object? name, {bool brushOnly = false}) {
      for (final t in EditorTool.values) {
        if (t.name == name && (!brushOnly || t.isBrush)) return t;
      }
      return null;
    }

    final colors = json['colors'];
    if (colors is Map) {
      for (final tool in _colors.keys.toList()) {
        final v = colors[tool.name];
        if (v is int && v >= 0 && v <= 0xFFFFFFFF) {
          _colors[tool] = InkColor(
            (v >> 16) & 0xFF,
            (v >> 8) & 0xFF,
            v & 0xFF,
            tool == EditorTool.highlighter
                ? highlighterAlpha
                : (v >> 24) & 0xFF,
          );
        }
      }
    }
    final widths = json['widths'];
    if (widths is Map) {
      for (final tool in _widths.keys.toList()) {
        final v = widths[tool.name];
        if (v is int) {
          final range = switch (tool) {
            EditorTool.highlighter => highlighterWidthRange,
            EditorTool.text => textSizeRange,
            EditorTool.laser => laserSizeRange,
            _ => penWidthRange,
          };
          _widths[tool] = v.clamp(range.min, range.max);
        }
      }
    }
    if (json['text_bold'] is bool) _textBold = json['text_bold'] as bool;
    if (json['text_italic'] is bool) _textItalic = json['text_italic'] as bool;
    if (json['text_family'] is String) {
      _textFamily = GenericFamily.parse(json['text_family'] as String);
    }
    if (json['finger_draws'] is bool) {
      _fingerDraws = json['finger_draws'] as bool;
    }
    for (final m in EraserMode.values) {
      if (m.name == json['eraser_mode']) _eraserMode = m;
    }
    if (json['shape_snap'] is bool) _shapeSnap = json['shape_snap'] as bool;
    _lastBrush = named(json['last_brush'], brushOnly: true) ?? _lastBrush;
    final tool = named(json['tool']);
    if (tool != null) {
      _tool = tool;
      if (tool.isBrush) _lastBrush = tool;
    }
    // The last tool that draws, for the colours the toolbar shows while the
    // eraser or the selection is chosen.
    final styled = named(json['style_tool']);
    if (styled != null && _colors.containsKey(styled)) _styleTool = styled;
    if (_colors.containsKey(_tool)) _styleTool = _tool;
    notifyListeners();
  }
}
