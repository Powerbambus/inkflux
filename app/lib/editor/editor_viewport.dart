// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Ink;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../fling.dart';
import '../render/asset_renderer.dart';
import '../render/ink_renderer.dart';
import '../render/units.dart';
import '../theme/ink_tokens.dart';
import 'tile_cache.dart';
import '../settings/app_settings.dart';
import '../settings/settings_scope.dart';
import '../theme/page_inversion.dart';
import 'tool_state.dart';

const _gap = 24.0;
const _margin = 16.0;

// SPEC-AMBIGUITY: see DocumentViewport; the same A4 placeholder is used for
// a page whose size is unknown.
const _placeholderWidth = 21000;
const _placeholderHeight = 29700;

/// How long the pen has to rest at the end of a stroke to turn it into a
/// shape, and how far (logical pixels) it may wander meanwhile.
const _holdDelay = Duration(milliseconds: 150);
const _holdSlop = 6.0;

/// The rotation locks onto multiples of this many degrees (0, 45, 90, ...)
/// when it is closer than the tolerance.
const _rotateSnapStep = 45.0;
const _rotateSnapTolerance = 4.0;

/// Radius of the eraser in logical pixels on screen.
const _eraserRadiusPx = 10.0;

/// Pages below each other, with drawing, erasing, pan and zoom.
///
/// Input rules (from the input spike, `docs/input-spike.md`):
///
/// - A stylus and the mouse draw. A finger pans and zooms, unless
///   [ToolState.fingerDraws] is set. With the text tool a finger always works
///   on the page; the select tool (lasso) needs finger mode, but a finger on
///   an active selection moves it in either mode. A second finger turns it
///   into a pinch that moves and zooms the page.
/// - The inverted end of a stylus, and a stylus with a side button pressed,
///   erase. The S Pen reports its one button as the primary stylus button
///   (spike, section 4); other pens use the secondary one.
/// - Holding the pen still for a moment at the end of a stroke turns it into
///   the nearest standard shape (line, ellipse, rectangle, triangle) when
///   [ToolState.shapeSnap] is set; moving on resizes the shape, lifting the
///   pen adds it.
/// - The select tool draws a lasso around ink to select it; dragging inside
///   the selection moves it (one step in the history), a tap selects the
///   ink under it.
/// - A cancelled pointer discards the stroke it was drawing.
/// - A page that cannot be edited is not drawn on; [onReadOnlyPage] is called.
class EditorViewport extends StatefulWidget {
  const EditorViewport({
    super.key,
    required this.editor,
    required this.tiles,
    required this.tools,
    required this.unreadableTitle,
    required this.unreadableDetail,
    required this.onCurrentPage,
    required this.onReadOnlyPage,
    this.initialZoom,
    this.initialOffset,
    this.onViewChanged,
    this.selectionInfo,
    this.onTextTap,
    this.onTextBox,
  });

  final NoteEditor editor;
  final PageTileCache tiles;
  final ToolState tools;
  final String Function(int pageNumber) unreadableTitle;
  final String Function(String section, String reason) unreadableDetail;

  /// Called with the 1-based number of the page in the middle of the view.
  final ValueChanged<int> onCurrentPage;

  /// A pen touched a page that cannot be edited.
  final void Function(int pageIndex, ReadOnlyReason reason) onReadOnlyPage;

  /// The view to start with instead of fitting the page (a tab that is shown
  /// again), and a report of every change of the view.
  final double? initialZoom;
  final Offset? initialOffset;
  final void Function(double zoom, Offset offset)? onViewChanged;

  /// Told what is selected (the select tool).
  final ValueNotifier<SelectionInfo>? selectionInfo;

  /// The text tool was tapped on page [pageIndex] at a place in coord units.
  final void Function(int pageIndex, Offset at)? onTextTap;

  /// The text tool dragged a box on page [pageIndex], in coord units.
  final void Function(int pageIndex, Rect box)? onTextBox;

  @override
  State<EditorViewport> createState() => EditorViewportState();
}

/// What the select tool has selected, for the bar that offers actions.
class SelectionInfo {
  const SelectionInfo({
    this.count = 0,
    this.image = false,
    this.cropping = false,
    this.cropped = false,
    this.text = false,
    this.ink = false,
    this.color,
    this.width,
    this.highlighterOnly = false,
  });

  /// The selection holds ink, whose colour and width can be changed.
  final bool ink;

  /// The colour and the width of the selected ink, if they are all the same.
  final InkColor? color;
  final int? width;

  /// All selected ink is highlighter (its own colours and widths).
  final bool highlighterOnly;

  /// Exactly one text box (and nothing else) is selected: it can be resized
  /// and edited.
  final bool text;

  /// How many ink elements, images and text boxes are selected.
  final int count;

  /// Exactly one image (and nothing else) is selected: it can be resized,
  /// cropped and put in front or behind.
  final bool image;

  /// The handles crop the selected image instead of resizing it.
  final bool cropping;

  /// The selected image shows only part of the picture.
  final bool cropped;

  @override
  bool operator ==(Object other) =>
      other is SelectionInfo &&
      other.count == count &&
      other.image == image &&
      other.cropping == cropping &&
      other.cropped == cropped &&
      other.text == text &&
      other.ink == ink &&
      other.color == color &&
      other.width == width &&
      other.highlighterOnly == highlighterOnly;

  @override
  int get hashCode => Object.hash(
    count,
    image,
    cropping,
    cropped,
    text,
    ink,
    color,
    width,
    highlighterOnly,
  );
}

/// The eight handles of a selected image.
enum _Handle {
  topLeft,
  top,
  topRight,
  right,
  bottomRight,
  bottom,
  bottomLeft,
  left,
}

extension on _Handle {
  /// -1 for the left side, 1 for the right side, 0 for neither.
  int get sx => switch (this) {
    _Handle.topLeft || _Handle.left || _Handle.bottomLeft => -1,
    _Handle.topRight || _Handle.right || _Handle.bottomRight => 1,
    _ => 0,
  };

  int get sy => switch (this) {
    _Handle.topLeft || _Handle.top || _Handle.topRight => -1,
    _Handle.bottomLeft || _Handle.bottom || _Handle.bottomRight => 1,
    _ => 0,
  };
}

/// What the painter shows of the selection.
class _SelectionView {
  const _SelectionView({
    required this.page,
    required this.bounds,
    required this.handles,
    required this.shapeHandles,
    required this.rotateHandle,
    required this.rotationDegrees,
    required this.dropPage,
    required this.dropBounds,
    required this.cropping,
    required this.lassoPage,
    required this.lasso,
    required this.textDrag,
  });

  /// The lasso is the corner-to-corner drag of a new text box.
  final bool textDrag;

  final int page;
  final InkBounds? bounds;

  /// The rectangle whose handles are shown: a single selected image.
  final InkBounds? handles;

  /// The handles of a single selected shape, in page positions.
  final List<(double, double)>? shapeHandles;

  /// The page a dragged selection would land on, and the frame it would fill.
  final int dropPage;
  final InkBounds? dropBounds;

  /// The handle that turns selected ink, in page positions.
  final Offset? rotateHandle;

  /// How far the selection is turned while the handle is dragged, in degrees
  /// clockwise; null when it is not being turned.
  final double? rotationDegrees;
  final bool cropping;
  final int lassoPage;
  final List<Offset>? lasso;
}

/// One place the laser pointer was at, on the screen.
class _LaserPoint {
  const _LaserPoint(this.at, this.time);

  final Offset at;
  final Duration time;
}

/// What the painter shows of the laser pointer.
class _LaserView {
  const _LaserView({
    required this.trail,
    required this.now,
    required this.last,
    required this.down,
    required this.active,
    required this.at,
    required this.color,
    required this.radius,
  });

  /// The pointer has been used lately: the dot is shown at [at].
  final bool active;
  final Offset at;
  final List<_LaserPoint> trail;
  final Duration now;

  /// When the pointer last moved.
  final Duration last;
  final bool down;
  final Color color;
  final double radius;
}

/// How long the tail of the laser pointer lasts, how long the dot stays
/// after the pointer stopped, and how long it takes to fade out.
const _laserTrailLife = Duration(milliseconds: 700);
const _laserHold = Duration(milliseconds: 600);
const _laserFade = Duration(milliseconds: 500);

/// The smallest size of an image on the page, in coord units (2 mm).
const _minImageSize = 200.0;

class _PageBox {
  _PageBox(this.top, this.width, this.height);

  /// In logical pixels at zoom 1, relative to the document origin.
  final double top;
  final double width;
  final double height;
}

class _Live {
  _Live(this.pageIndex, this.startMicros);

  final int pageIndex;
  final int startMicros;
  final points = <StrokePoint>[];
  bool noPressure = false;

  /// Where the eraser was last, in screen coordinates.
  Offset? lastErased;

  /// Set once the stroke has snapped to a shape: the shape as it is now, as
  /// it was when it snapped, the handle the pen drags, and how far the pen
  /// was from that handle.
  ShapeGeometry? shape;
  ShapeGeometry? base;

  /// The width of the shape: how wide the stroke was drawn on average.
  int width = 0;
  int handle = 0;
  Offset grab = Offset.zero;
  bool keepAspect = false;
}

/// Asks the painter to draw again.
class _Repaint extends ChangeNotifier {
  void bump() => notifyListeners();
}

class _View {
  const _View(this.zoom, this.offset);

  final double zoom;
  final Offset offset;
}

class EditorViewportState extends State<EditorViewport>
    with TickerProviderStateMixin {
  late List<_PageBox> _boxes;
  late double _contentWidth;
  late double _contentHeight;
  final _view = ValueNotifier<_View>(const _View(1, Offset.zero));
  final _live = _Repaint();
  Size _size = Size.zero;
  bool _fitted = false;
  int _reportedPage = 0;

  // Touches that navigate.
  final _touches = <int, Offset>{};
  late final Fling _fling = Fling(vsync: this, apply: _flingBy);

  /// A finger in pen mode that went down beside the active selection: if it
  /// lifts without having moved and without a second finger, it was a tap and
  /// the selection is dropped. Otherwise it was a scroll or a pinch.
  int? _tapPointer;
  Offset _tapStart = Offset.zero;
  double _pinchStartDistance = 0;
  double _pinchStartZoom = 1;
  Offset _pinchStartWorld = Offset.zero;

  // The laser pointer: its tail on the screen, and the pointer that holds it.
  final _trail = <_LaserPoint>[];
  int? _laserPointer;
  PointerDeviceKind _laserKind = PointerDeviceKind.stylus;
  Offset _laserPos = Offset.zero;
  Duration _laserNow = Duration.zero;
  Duration _laserLast = Duration.zero;
  Ticker? _laserTicker;

  // The pointer that draws or erases.
  int? _penPointer;
  PointerDeviceKind _penKind = PointerDeviceKind.stylus;
  Offset _penLast = Offset.zero;
  _Live? _stroke;
  bool _erasing = false;

  // Holding the pen still turns the stroke into a shape.
  Timer? _holdTimer;
  Offset _holdAnchor = Offset.zero;

  // The select tool: the selected ink, the lasso, and a move in progress.
  int _selectionPage = -1;
  List<Ink> _selection = const [];
  List<AssetElement> _selAssets = const [];
  List<TextElement> _selTexts = const [];
  var _textDrag = false;
  bool _cropping = false;
  _Handle? _handle;
  Object? _handleStart;
  List<Offset>? _lasso;
  int _lassoPage = -1;
  Offset _lassoStartScreen = Offset.zero;
  bool _moving = false;

  /// The rotate handle of the selected ink is being dragged: the ink as it
  /// was, the point it turns around and the direction of the pointer from
  /// that point at the start.
  bool _rotating = false;
  List<Ink> _rotStart = const [];
  double _rotDegrees = 0;

  /// The grid angle the rotation is locked onto, if it is.
  double? _rotSnapKey;
  Offset _rotCenter = Offset.zero;
  double _rotFrom = 0;
  Offset _moveStart = Offset.zero;
  Offset _shapeGrab = Offset.zero;
  bool _restyling = false;
  InkBounds? _moveBounds;

  /// A moved selection is dragged over another page: the page, and where the
  /// selection would land there (page positions). Letting go moves it there.
  int _dropPage = -1;
  InkBounds? _dropBounds;
  int _movedX = 0;
  int _movedY = 0;

  // A middle-button drag pans.
  int? _panPointer;

  /// The current stroke while it is drawn, for tests.
  int get livePointCount => _stroke?.points.length ?? 0;

  /// The places of the tail of the laser pointer, for tests.
  int get laserTrailLength => _trail.length;

  /// Whether the laser pointer is shown (or still fading), for tests.
  bool get laserShown => _laserTicker?.isActive ?? false;

  /// Current zoom, for tests.
  double get zoom => _view.value.zoom;

  late final StreamSubscription<void> _structureSubscription;
  late final StreamSubscription<EditChange> _changeSubscription;

  @override
  void initState() {
    super.initState();
    _layoutPages();
    _structureSubscription = widget.editor.structure.listen((_) => _relayout());
    _changeSubscription = widget.editor.changes.listen(_onEdit);
    widget.tools.addListener(_onTool);
    _view.addListener(_reportView);
  }

  void _reportView() {
    final v = _view.value;
    widget.onViewChanged?.call(v.zoom, v.offset);
  }

  void _onTool() {
    if (widget.tools.tool != EditorTool.select && _hasSelection) {
      clearSelection();
    }
    if (widget.tools.tool != EditorTool.laser) _stopLaser();
  }

  // --- laser pointer ---------------------------------------------------------

  void _laserAt(Offset screen) {
    final ticker = _laserTicker ??= createTicker(_laserTick);
    if (!ticker.isActive) {
      // A new run of the ticker counts from zero; nothing of the old one is
      // left.
      _trail.clear();
      _laserNow = Duration.zero;
      ticker.start();
    }
    _laserLast = _laserNow;
    _laserPos = screen;
    _trail.add(_LaserPoint(screen, _laserNow));
    if (_trail.length > 240) _trail.removeAt(0);
    _live.bump();
  }

  void _laserTick(Duration elapsed) {
    _laserNow = elapsed;
    _trail.removeWhere((p) => elapsed - p.time > _laserTrailLife);
    if (_laserPointer == null &&
        _trail.isEmpty &&
        elapsed - _laserLast > _laserHold + _laserFade) {
      _laserTicker?.stop();
    }
    _live.bump();
  }

  void _stopLaser() {
    _laserPointer = null;
    _trail.clear();
    _laserTicker?.stop();
    _live.bump();
  }

  void _onHover(PointerHoverEvent e) {
    // A mouse or a pen over the page shows the pointer without a touch.
    if (widget.tools.tool != EditorTool.laser) return;
    if (e.kind == PointerDeviceKind.touch) return;
    if (_laserPointer == null) _laserAt(e.localPosition);
  }

  bool get _hasSelection =>
      _selection.isNotEmpty || _selAssets.isNotEmpty || _selTexts.isNotEmpty;

  /// An edit that the selection did not make (undo, a stroke): ink and
  /// images that are not on the page any more cannot stay selected.
  void _onEdit(EditChange change) {
    if (_moving ||
        _rotating ||
        _restyling ||
        _handle != null ||
        !_hasSelection) {
      return;
    }
    if (change.pageIndex != _selectionPage) return;
    final page = widget.editor.pages[_selectionPage];
    final ink = Set<Ink>.identity()..addAll(page.allInk);
    final assets = Set<AssetElement>.identity()
      ..addAll([for (final l in page.layers) ...l.assets]);
    final stillInk = [
      for (final i in _selection)
        if (ink.contains(i)) i,
    ];
    final stillAssets = [
      for (final a in _selAssets)
        if (assets.contains(a)) a,
    ];
    final texts = Set<TextElement>.identity()
      ..addAll([for (final l in page.layers) ...l.texts]);
    final stillTexts = [
      for (final t in _selTexts)
        if (texts.contains(t)) t,
    ];
    if (stillInk.length != _selection.length ||
        stillAssets.length != _selAssets.length ||
        stillTexts.length != _selTexts.length) {
      _setSelection(_selectionPage, stillInk, stillAssets, stillTexts);
    }
  }

  bool get _singleText =>
      _selection.isEmpty && _selAssets.isEmpty && _selTexts.length == 1;

  /// Only ink is selected: it can be turned (a picture and a text box
  /// cannot, Sections 8 and 9).
  bool get _inkOnly =>
      _selection.isNotEmpty && _selAssets.isEmpty && _selTexts.isEmpty;

  bool get _singleShape =>
      _selection.length == 1 &&
      _selection.first is ShapeElement &&
      _selAssets.isEmpty &&
      _selTexts.isEmpty;

  bool get _singleImage =>
      _selection.isEmpty &&
      _selTexts.isEmpty &&
      _selAssets.length == 1 &&
      _selAssets.first.kind == AssetKind.image &&
      _selAssets.first.status is AssetUsable;

  void _setSelection(
    int page,
    List<Ink> ink, [
    List<AssetElement> assets = const [],
    List<TextElement> texts = const [],
  ]) {
    final empty = ink.isEmpty && assets.isEmpty && texts.isEmpty;
    _selectionPage = empty ? -1 : page;
    _selection = ink;
    _selAssets = assets;
    _selTexts = texts;
    _publish();
    _live.bump();
  }

  void _publish() {
    if (!_singleImage) _cropping = false;
    widget.selectionInfo?.value = SelectionInfo(
      count: _selection.length + _selAssets.length + _selTexts.length,
      text: _singleText,
      image: _singleImage,
      cropping: _cropping,
      cropped: _singleImage && _selAssets.first.crop != null,
      ink: _selection.isNotEmpty,
      color:
          _selection.isNotEmpty &&
              _selection.every((i) => i.color == _selection.first.color)
          ? _selection.first.color
          : null,
      width:
          _selection.isNotEmpty &&
              _selection.every((i) => i.baseWidth == _selection.first.baseWidth)
          ? _selection.first.baseWidth
          : null,
      highlighterOnly:
          _selection.isNotEmpty &&
          _selection.every((i) => i.tool == PenTool.highlighter),
    );
  }

  /// Gives the selected ink the colour [color] and/or the width [width]. A
  /// highlighter keeps its transparency and its own range of widths. A slider
  /// brackets its drag with [beginStyleDrag] and [endStyleDrag], which makes
  /// it one step of the history.
  void restyleSelection({InkColor? color, int? width}) {
    if (_selection.isEmpty) return;
    _restyling = true;
    _selection = widget.editor.changeInk(_selectionPage, _selection, (ink) {
      final highlighter = ink.tool == PenTool.highlighter;
      final range = highlighter ? highlighterWidthRange : penWidthRange;
      return ink.withStyle(
        color: color == null
            ? null
            : InkColor(
                color.red,
                color.green,
                color.blue,
                highlighter ? ink.color.alpha : color.alpha,
              ),
        baseWidth: width?.clamp(range.min, range.max),
      );
    }, label: 'Style');
    _restyling = false;
    _publish();
    _live.bump();
  }

  void beginStyleDrag() => widget.editor.beginGroup('Style');

  void endStyleDrag() => widget.editor.endGroup();

  /// Ends the selection.
  void clearSelection() => _setSelection(-1, const []);

  /// Selects [asset] of [pageIndex] (a picture that was just placed).
  void selectAsset(int pageIndex, AssetElement asset) =>
      _setSelection(pageIndex, const [], [asset]);

  /// Selects [text] of [pageIndex].
  void selectText(int pageIndex, TextElement text) =>
      _setSelection(pageIndex, const [], const [], [text]);

  /// The single selected text box, if that is all that is selected.
  TextElement? get selectedText => _singleText ? _selTexts.first : null;

  /// The page of the selection.
  int get selectionPage => _selectionPage;

  /// Deletes the selected ink and images as one step.
  void deleteSelection() {
    if (!_hasSelection) return;
    widget.editor.beginGroup('Delete');
    if (_selection.isNotEmpty) {
      widget.editor.eraseInk(_selectionPage, _selection);
    }
    if (_selAssets.isNotEmpty) {
      widget.editor.removeAssets(_selectionPage, _selAssets);
    }
    if (_selTexts.isNotEmpty) {
      widget.editor.removeTexts(_selectionPage, _selTexts);
    }
    widget.editor.endGroup();
    clearSelection();
  }

  /// Where the rotate handle of the selected ink is, in page positions: above
  /// the middle of the top edge of the selection.
  Offset? get _rotateHandle {
    if (_selectionPage < 0 || !_inkOnly) return null;
    final b = boundsOfAll(_selection)!;
    return Offset(
      (b.left + b.right) / 2,
      b.top - 36 / (_view.value.zoom * logicalPxPerCoord),
    );
  }

  /// What is selected, copied; null if nothing is selected.
  SelectionClip? copySelection() => !_hasSelection
      ? null
      : widget.editor.copyClip(
          _selectionPage,
          ink: _selection,
          assets: _selAssets,
          texts: _selTexts,
        );

  /// Copies the selection and deletes it.
  SelectionClip? cutSelection() {
    final clip = copySelection();
    if (clip != null) deleteSelection();
    return clip;
  }

  /// Puts a copy of [clip] on page [page], moved by ([dx], [dy]), and selects
  /// it. The page must be editable.
  void pasteClip(SelectionClip clip, int page, {int dx = 0, int dy = 0}) {
    final pasted = widget.editor.pasteClip(page, clip, dx: dx, dy: dy);
    _setSelection(page, pasted.ink, pasted.assets, pasted.texts);
  }

  /// Copies the selection next to itself on the same page and selects the
  /// copy.
  void duplicateSelection() {
    final clip = copySelection();
    if (clip == null) return;
    pasteClip(clip, _selectionPage, dx: 1000, dy: 1000);
  }

  /// Switches the handles of the selected image between resizing and
  /// cropping.
  void toggleCrop() {
    if (!_singleImage) return;
    _cropping = !_cropping;
    _publish();
    _live.bump();
  }

  /// Shows the whole picture of the selected image again, at the scale it
  /// had, kept on the page.
  void resetCrop() {
    if (!_singleImage) return;
    final a = _selAssets.first;
    final c = a.crop;
    final size = _pixelSize(a);
    if (c == null || size == null) return;
    final page = widget.editor.pages[_selectionPage];
    final scaleX = c.width / a.width;
    final scaleY = c.height / a.height;
    var w = size.width / scaleX;
    var h = size.height / scaleY;
    var x = a.x - c.x / scaleX;
    var y = a.y - c.y / scaleY;
    // Larger than the page: scale down, keeping the proportions.
    final fit = math.min(1.0, math.min(page.width / w, page.height / h));
    if (fit < 1) {
      x = a.x + (x - a.x) * fit;
      y = a.y + (y - a.y) * fit;
      w *= fit;
      h *= fit;
    }
    x = x.clamp(0, math.max(0, page.width - w)).toDouble();
    y = y.clamp(0, math.max(0, page.height - h)).toDouble();
    _selAssets = widget.editor.changeAssets(_selectionPage, [
      (
        a,
        a.copyWith(
          x: x.round(),
          y: y.round(),
          width: w.round(),
          height: h.round(),
          clearCrop: true,
        ),
      ),
    ], label: 'Reset crop');
    _publish();
    _live.bump();
  }

  /// Puts the selected image above the other images of its layer.
  void bringToFront() => _reorder(toFront: true);

  /// Puts the selected image below the other images of its layer.
  void sendToBack() => _reorder(toFront: false);

  void _reorder({required bool toFront}) {
    if (_selAssets.length != 1) return;
    widget.editor.reorderAsset(
      _selectionPage,
      _selAssets.first,
      toFront: toFront,
    );
  }

  /// Changes whenever the view (zoom, scroll) changes.
  Listenable get viewChanges => _view;

  /// Screen pixels per coord unit at the current zoom.
  double get screenScale => _view.value.zoom * logicalPxPerCoord;

  /// Where the point [at] (coord units) of page [pageIndex] is on screen,
  /// relative to the viewport.
  Offset pageToScreen(int pageIndex, Offset at) => _toScreen(pageIndex, at);

  /// The angle shown while the rotate button is dragged, else null.
  @visibleForTesting
  double? get rotationShown => _rotating ? _rotDegrees : null;

  /// Where the rotate button of the selection is on screen, relative to the
  /// viewport; null if the selection cannot be turned.
  @visibleForTesting
  Offset? get rotateHandleOnScreen {
    final at = _rotateHandle;
    return at == null ? null : _toScreen(_selectionPage, at);
  }

  /// The center of the view on page [pageIndex] in coord units, kept on the
  /// page: where a new picture goes.
  Offset viewCenterOnPage(int pageIndex) {
    final page = widget.editor.pages[pageIndex];
    final p = _toPage(pageIndex, _size.center(Offset.zero));
    return Offset(
      p.dx.clamp(0, page.width).toDouble(),
      p.dy.clamp(0, page.height).toDouble(),
    );
  }

  /// The page list changed: lay out again, keep the view where it is as far
  /// as the new size allows, and drop a stroke that was being drawn.
  void _relayout() {
    if (!mounted) return;
    _holdTimer?.cancel();
    _stroke = null;
    _penPointer = null;
    _erasing = false;
    _lasso = null;
    _textDrag = false;
    _moving = false;
    _rotating = false;
    _handle = null;
    clearSelection();
    setState(() {
      _layoutPages();
      _reportedPage = 0;
      if (_size.isEmpty) return;
      final v = _view.value;
      _set(v.zoom, v.offset);
    });
  }

  @override
  void dispose() {
    unawaited(_structureSubscription.cancel());
    unawaited(_changeSubscription.cancel());
    widget.tools.removeListener(_onTool);
    _view.removeListener(_reportView);
    _holdTimer?.cancel();
    _fling.dispose();
    _laserTicker?.dispose();
    _view.dispose();
    _live.dispose();
    super.dispose();
  }

  void _layoutPages() {
    var y = 0.0;
    var maxW = 0.0;
    _boxes = [];
    for (final page in widget.editor.pages) {
      final w = (page.content?.width ?? _placeholderWidth) * logicalPxPerCoord;
      final h =
          (page.content?.height ?? _placeholderHeight) * logicalPxPerCoord;
      _boxes.add(_PageBox(y, w, h));
      y += h + _gap;
      maxW = math.max(maxW, w);
    }
    _contentWidth = maxW;
    _contentHeight = math.max(0, y - _gap);
  }

  double get _fitZoom =>
      ((_size.width - 2 * _margin) / _contentWidth).clamp(0.05, _maxZoom);

  GestureSettings get _gestures => SettingsScope.read(context).gestures;

  double get _maxZoom => _gestures.zoomMax;

  double get _minZoom => _fitZoom * _gestures.zoomMin;

  _View _clamp(double zoom, Offset offset) {
    final z = zoom.clamp(_minZoom, _maxZoom);
    final cw = _contentWidth * z;
    final ch = _contentHeight * z;
    final dx = cw + 2 * _margin <= _size.width
        ? (_size.width - cw) / 2
        : offset.dx.clamp(_size.width - cw - _margin, _margin);
    final dy = ch + 2 * _margin <= _size.height
        ? _margin
        : offset.dy.clamp(_size.height - ch - _margin, _margin);
    return _View(z, Offset(dx, dy));
  }

  /// The page that was asked for with [showPage], until the user moves the
  /// view.
  int? _forcedPage;

  void _setByUser(double zoom, Offset offset) {
    _forcedPage = null;
    _set(zoom, offset);
  }

  /// Moves the view for the glide after a scroll; returns how far it moved.
  Offset _flingBy(Offset delta) {
    final v = _view.value;
    _setByUser(v.zoom, v.offset + delta);
    return _view.value.offset - v.offset;
  }

  void _set(double zoom, Offset offset) {
    _view.value = _clamp(zoom, offset);
    _reportPage();
  }

  void _reportPage() {
    final v = _view.value;
    final y = (_size.height / 2 - v.offset.dy) / v.zoom;
    var index = 0;
    for (var i = 0; i < _boxes.length; i++) {
      if (_boxes[i].top <= y + _gap / 2) index = i;
    }
    final topY = -v.offset.dy / v.zoom;
    final bottomY = (_size.height - v.offset.dy) / v.zoom;
    if (topY <= 0) index = 0;
    if (bottomY >= _contentHeight) index = _boxes.length - 1;
    final forced = _forcedPage;
    if (forced != null && forced < _boxes.length) index = forced;
    if (index + 1 != _reportedPage) {
      _reportedPage = index + 1;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onCurrentPage(_reportedPage);
      });
    }
  }

  void _onSize(Size size) {
    if (size == _size || size.isEmpty) return;
    _size = size;
    if (!_fitted) {
      _fitted = true;
      final zoom = widget.initialZoom;
      final offset = widget.initialOffset;
      if (zoom != null && offset != null) {
        _set(zoom, offset);
      } else {
        _set(_fitZoom, Offset.zero);
      }
    } else {
      _set(_view.value.zoom, _view.value.offset);
    }
  }

  void _zoomAround(Offset focal, double factor) {
    final v = _view.value;
    final world = (focal - v.offset) / v.zoom;
    final zoom = (v.zoom * factor).clamp(_minZoom, _maxZoom);
    _setByUser(zoom, focal - world * zoom);
  }

  /// The 1-based number of the page in the middle of the view.
  int get currentPage => math.max(1, _reportedPage);

  /// Scrolls so that [pageIndex] is at the top of the view.
  void showPage(int pageIndex) {
    final v = _view.value;
    _forcedPage = pageIndex;
    _set(v.zoom, Offset(v.offset.dx, _margin - _boxes[pageIndex].top * v.zoom));
  }

  // --- mapping -------------------------------------------------------------

  double get _worldWidth => _contentWidth;

  double _pageLeft(int i) => (_worldWidth - _boxes[i].width) / 2;

  /// The page under a screen position, or -1.
  int _pageAt(Offset screen) {
    final v = _view.value;
    final w = (screen - v.offset) / v.zoom;
    for (var i = 0; i < _boxes.length; i++) {
      final b = _boxes[i];
      final left = _pageLeft(i);
      if (w.dy >= b.top &&
          w.dy <= b.top + b.height &&
          w.dx >= left &&
          w.dx <= left + b.width) {
        return i;
      }
    }
    return -1;
  }

  /// A screen position in the coord units of page [i], unclamped.
  Offset _toPage(int i, Offset screen) {
    final v = _view.value;
    final w = (screen - v.offset) / v.zoom;
    return Offset(
      (w.dx - _pageLeft(i)) / logicalPxPerCoord,
      (w.dy - _boxes[i].top) / logicalPxPerCoord,
    );
  }

  // --- pointer input -------------------------------------------------------

  bool _draws(PointerEvent e) => switch (e.kind) {
    PointerDeviceKind.stylus || PointerDeviceKind.invertedStylus => true,
    PointerDeviceKind.mouse => e.buttons & kPrimaryMouseButton != 0,
    PointerDeviceKind.touch => _fingerActs || _touchOnSelection(e),
    _ => false,
  };

  /// In pen mode a finger does not select, but one that lands on the active
  /// selection (its body or a handle) still moves, resizes or rotates it.
  /// Everywhere else it scrolls and zooms, selection or not.
  bool _touchOnSelection(PointerEvent e) {
    if (widget.tools.tool != EditorTool.select || !_hasSelection) return false;
    final page = _pageAt(e.localPosition);
    if (page < 0 || page != _selectionPage) return false;
    final rotateAt = _rotateHandle;
    if (rotateAt != null &&
        (_toScreen(page, rotateAt) - e.localPosition).distance < 28) {
      return true;
    }
    if (_handleAt(page, e.localPosition) != null) return true;
    final bounds = _selectionBounds();
    if (bounds == null) return false;
    final at = _toPage(page, e.localPosition);
    final slop = 12 / (_view.value.zoom * logicalPxPerCoord);
    return bounds.inflate(slop).contains(at.dx, at.dy);
  }

  /// A single finger works on the page: with the text and laser tools, and
  /// with the pens and the select tool if the user chose finger mode (two
  /// fingers move and zoom).
  bool get _fingerActs =>
      widget.tools.fingerDraws ||
      widget.tools.tool == EditorTool.text ||
      widget.tools.tool == EditorTool.laser;

  bool _isEraser(PointerEvent e) =>
      widget.tools.tool == EditorTool.eraser ||
      e.kind == PointerDeviceKind.invertedStylus ||
      (e.kind == PointerDeviceKind.stylus &&
          e.buttons & (kPrimaryStylusButton | kSecondaryStylusButton) != 0);

  void _onDown(PointerDownEvent e) {
    _fling
      ..stop()
      ..reset();
    if (e.kind == PointerDeviceKind.mouse &&
        e.buttons & kMiddleMouseButton != 0) {
      _panPointer = e.pointer;
      return;
    }
    if (widget.tools.tool == EditorTool.laser) {
      if (_draws(e)) {
        if (_laserPointer != null) {
          // A second finger turns the pointer into a pinch.
          if (_laserKind == PointerDeviceKind.touch &&
              e.kind == PointerDeviceKind.touch) {
            _touches[_laserPointer!] = _laserPos;
            _touches[e.pointer] = e.localPosition;
            _laserPointer = null;
            _restartTouchGesture();
          }
          return;
        }
        _laserPointer = e.pointer;
        _laserKind = e.kind;
        _laserAt(e.localPosition);
        return;
      }
    }
    final fingerOffPage =
        e.kind == PointerDeviceKind.touch &&
        !widget.tools.fingerDraws &&
        _pageAt(e.localPosition) < 0;
    if (_draws(e) && !fingerOffPage) {
      if (_penPointer != null) {
        // A second finger turns what the first one did into a pinch.
        if (_penKind == PointerDeviceKind.touch &&
            e.kind == PointerDeviceKind.touch) {
          _pinchInsteadOfPen(e);
        }
        return;
      }
      _beginPen(e);
    } else if (e.kind == PointerDeviceKind.touch) {
      _touches[e.pointer] = e.localPosition;
      if (_touches.length == 1 &&
          widget.tools.tool == EditorTool.select &&
          _hasSelection) {
        _tapPointer = e.pointer;
        _tapStart = e.localPosition;
      } else {
        _tapPointer = null;
      }
      _restartTouchGesture();
    }
  }

  /// The finger that was drawing, selecting or moving stops, and with the
  /// new one it moves and zooms the page.
  void _pinchInsteadOfPen(PointerDownEvent second) {
    final first = _penPointer!;
    final last = _penLast;
    if (_selecting) {
      _endSelect(cancelled: true);
    } else if (_erasing) {
      widget.editor.endGroup();
    }
    _endPen();
    _touches[first] = last;
    _touches[second.pointer] = second.localPosition;
    _restartTouchGesture();
  }

  void _beginPen(PointerDownEvent e) {
    final page = _pageAt(e.localPosition);
    if (page < 0) return;
    final editorPage = widget.editor.pages[page];
    if (!editorPage.isEditable) {
      widget.onReadOnlyPage(page, editorPage.readOnlyReason!);
      return;
    }
    _penPointer = e.pointer;
    _penKind = e.kind;
    _penLast = e.localPosition;
    // A finger that was panning stops when the pen goes down.
    _touches.clear();
    if (widget.tools.tool == EditorTool.text && !_isEraser(e)) {
      _stroke = _Live(page, 0);
      _lassoStartScreen = e.localPosition;
      _lassoPage = page;
      _lasso = [e.localPosition];
      _textDrag = true;
      _live.bump();
    } else if (widget.tools.tool == EditorTool.select && !_isEraser(e)) {
      // `_stroke` only says that a pen is down; the lasso is its own state.
      _stroke = _Live(page, 0);
      _beginSelect(page, e.localPosition);
    } else if (_isEraser(e)) {
      _erasing = true;
      widget.editor.beginGroup('Erase');
      final live = _Live(page, 0);
      _stroke = live;
      _eraseAt(live, e.localPosition);
    } else {
      final live = _Live(page, e.timeStamp.inMicroseconds)
        ..noPressure =
            e.kind == PointerDeviceKind.mouse || e.pressureMax <= e.pressureMin;
      _stroke = live;
      _addPoint(live, e);
      _holdAnchor = e.localPosition;
      _restartHold();
      _live.bump();
    }
  }

  // --- shape snapping --------------------------------------------------------

  bool get _canSnap => widget.tools.shapeSnap && widget.tools.tool.pen != null;

  void _restartHold() {
    _holdTimer?.cancel();
    if (_canSnap) _holdTimer = Timer(_holdDelay, _snapNow);
  }

  /// The stroke has rested: if it looks like a shape, it becomes one.
  void _snapNow() {
    final live = _stroke;
    if (live == null || live.shape != null || _penPointer == null) return;
    if (!_canSnap) return;
    final g = recognizeShape(live.points);
    if (g == null) return;
    final p = _pagePoint(live.pageIndex, _penLast);
    final index = nearestShapeHandle(g, p.dx, p.dy);
    final at = shapeHandles(g)[index];
    live
      ..shape = g
      ..base = g
      ..width = _drawnWidth(live)
      ..handle = index
      ..grab = Offset(at.$1 - p.dx, at.$2 - p.dy)
      ..keepAspect = _isRegular(g);
    HapticFeedback.selectionClick();
    _live.bump();
  }

  /// The width the stroke was drawn with on average (pressure and taper
  /// included), so that the shape looks as wide as the stroke did. A shape
  /// has no pressure and is always drawn at its base width.
  int _drawnWidth(_Live live) {
    final tool = widget.tools.tool;
    final pen = tool.pen!;
    final base = widget.tools.widthOf(tool)!;
    if (pen != PenTool.ballpoint && pen != PenTool.fountain) return base;
    final widths = sampleWidths(
      Stroke(
        id: 0,
        tool: pen,
        sourceToolType: pen.index,
        color: widget.tools.colorOf(tool)!,
        baseWidth: base,
        points: live.points,
        noPressure: live.noPressure,
      ),
    );
    if (widths.isEmpty) return base;
    final mean = widths.reduce((a, b) => a + b) / widths.length;
    return mean.round().clamp(1, base);
  }

  /// A circle or a square keeps its proportions when a corner is dragged.
  bool _isRegular(ShapeGeometry g) => switch (g) {
    EllipseGeometry() => g.rx == g.ry,
    RectangleGeometry() => g.width == g.height,
    _ => false,
  };

  /// [screen] on page [i] in coord units, kept on the page.
  Offset _pagePoint(int i, Offset screen) {
    final page = widget.editor.pages[i];
    final p = _toPage(i, screen);
    return Offset(
      p.dx.clamp(0, page.width).toDouble(),
      p.dy.clamp(0, page.height).toDouble(),
    );
  }

  /// The pen moved on after the stroke snapped: the shape follows.
  void _dragSnap(_Live live, Offset screen) {
    final t = _pagePoint(live.pageIndex, screen) + live.grab;
    live.shape = dragShapeHandle(
      live.base!,
      live.handle,
      t.dx,
      t.dy,
      keepAspect: live.keepAspect,
    );
    _live.bump();
  }

  void _commitShape(_Live live) {
    final tool = widget.tools.tool;
    final pen = tool.pen;
    final shape = live.shape;
    if (pen == null || shape == null) return;
    final page = widget.editor.pages[live.pageIndex];
    widget.editor.addInk(
      live.pageIndex,
      ShapeElement(
        id: page.nextInkId(),
        tool: pen,
        sourceToolType: pen.index,
        color: widget.tools.colorOf(tool)!,
        baseWidth: live.width,
        createdAt: DateTime.now().millisecondsSinceEpoch,
        geometry: shape,
      ),
    );
  }

  // --- select tool ---------------------------------------------------------

  /// A page position on the screen.
  Offset _toScreen(int i, Offset page) {
    final v = _view.value;
    final world = Offset(
      _pageLeft(i) + page.dx * logicalPxPerCoord,
      _boxes[i].top + page.dy * logicalPxPerCoord,
    );
    return world * v.zoom + v.offset;
  }

  Offset _handlePoint(InkBounds b, _Handle h) => Offset(
    h.sx < 0 ? b.left : (h.sx > 0 ? b.right : (b.left + b.right) / 2),
    h.sy < 0 ? b.top : (h.sy > 0 ? b.bottom : (b.top + b.bottom) / 2),
  );

  /// The handle of the selected image under [screen], if any.
  _Handle? _handleAt(int page, Offset screen) {
    if (page != _selectionPage) return null;
    if (_singleShape) return _shapeHandleAt(page, screen);
    if (!(_singleImage || _singleText)) return null;
    final b = _singleText ? _selTexts.first.bounds : _selAssets.first.bounds;
    _Handle? best;
    // A handle sits on the edge of the box. Inside the box a touch must be
    // right on it, or a thin box (one line of text) could not be moved.
    final at = _toPage(page, screen);
    var bestDistance = b.contains(at.dx, at.dy) ? 10.0 : 22.0;
    for (final h in _Handle.values) {
      final d = (_toScreen(page, _handlePoint(b, h)) - screen).distance;
      if (d < bestDistance) {
        bestDistance = d;
        best = h;
      }
    }
    return best;
  }

  /// The handle of the selected shape under [screen], if any. The index of a
  /// shape's handle is carried as a [_Handle] (they have the same order, and
  /// a shape has at most eight).
  _Handle? _shapeHandleAt(int page, Offset screen) {
    final shape = _selection.first as ShapeElement;
    final at = _toPage(page, screen);
    // Inside the shape a touch must be right on a handle, or a small shape
    // could not be moved.
    var best = shape.bounds.contains(at.dx, at.dy) ? 12.0 : 22.0;
    _Handle? found;
    final points = shapeHandles(shape.geometry);
    for (var i = 0; i < points.length; i++) {
      final d = (_toScreen(page, Offset(points[i].$1, points[i].$2)) - screen)
          .distance;
      if (d < best) {
        best = d;
        found = _Handle.values[i];
      }
    }
    return found;
  }

  InkBounds? _selectionBounds() {
    final ink = boundsOfAll(_selection);
    InkBounds? all = ink;
    for (final a in _selAssets) {
      all = all == null ? a.bounds : all.union(a.bounds);
    }
    for (final t in _selTexts) {
      all = all == null ? t.bounds : all.union(t.bounds);
    }
    return all;
  }

  void _beginSelect(int page, Offset screen) {
    _lassoStartScreen = screen;
    final at = _toPage(page, screen);
    final rotateAt = page == _selectionPage ? _rotateHandle : null;
    if (rotateAt != null &&
        (_toScreen(page, rotateAt) - screen).distance < 28) {
      final b = boundsOfAll(_selection)!;
      _rotating = true;
      _rotStart = _selection;
      _rotDegrees = 0;
      _rotSnapKey = null;
      _rotCenter = Offset((b.left + b.right) / 2, (b.top + b.bottom) / 2);
      _rotFrom = (at - _rotCenter).direction;
      widget.editor.beginGroup('Rotate');
      _live.bump();
      return;
    }
    final handle = _handleAt(page, screen);
    if (handle != null) {
      // A handle of the selected image resizes or crops it.
      _handle = handle;
      if (_singleShape) {
        final shape = _selection.first as ShapeElement;
        final p = shapeHandles(shape.geometry)[handle.index];
        _handleStart = shape;
        _shapeGrab = Offset(p.$1, p.$2) - at;
      } else {
        _handleStart = _singleText ? _selTexts.first : _selAssets.first;
      }
      widget.editor.beginGroup(_cropping ? 'Crop' : 'Resize');
      _live.bump();
      return;
    }
    final bounds = page == _selectionPage ? _selectionBounds() : null;
    final slop = 12 / (_view.value.zoom * logicalPxPerCoord);
    if (bounds != null && bounds.inflate(slop).contains(at.dx, at.dy)) {
      // A drag inside the selection moves it.
      _moving = true;
      _moveStart = at;
      _moveBounds = bounds;
      _movedX = 0;
      _movedY = 0;
      widget.editor.beginGroup('Move');
    } else {
      _lassoPage = page;
      _lasso = [screen];
      clearSelection();
    }
    _live.bump();
  }

  void _moveSelect(Offset screen) {
    final handle = _handle;
    if (_rotating) {
      final at = _toPage(_selectionPage, screen);
      var degrees = (at - _rotCenter).direction - _rotFrom;
      degrees = degrees * 180 / math.pi;
      degrees = ((degrees + 180) % 360 + 360) % 360 - 180;
      if (HardwareKeyboard.instance.isShiftPressed) {
        // With Shift held the angle steps by 15 degrees.
        degrees = (degrees / 15).round() * 15.0;
      } else {
        // The angle locks onto the grid when it comes close, and is free
        // again as soon as it is moved further away than the tolerance. It
        // is the angle turned in this drag; the ink has no angle of its own.
        final grid = (degrees / _rotateSnapStep).round() * _rotateSnapStep;
        if ((degrees - grid).abs() <= _rotateSnapTolerance) {
          degrees = grid;
          final key = ((grid % 360) + 360) % 360;
          if (_rotSnapKey != key) {
            _rotSnapKey = key;
            HapticFeedback.selectionClick();
          }
        } else {
          _rotSnapKey = null;
        }
      }
      _rotDegrees = degrees;
      _selection = widget.editor.rotateInk(
        _selectionPage,
        _selection,
        normalizeRotation((degrees * 100).round()),
        _rotCenter.dx,
        _rotCenter.dy,
        from: _rotStart,
      );
      _live.bump();
    } else if (handle != null) {
      _dragHandle(handle, _toPage(_selectionPage, screen));
    } else if (_moving) {
      final over = _pageAt(screen);
      if (over >= 0 &&
          over != _selectionPage &&
          widget.editor.pages[over].isEditable) {
        // Over another page: the selection stays, a frame shows where it goes.
        final b = _selectionBounds()!;
        final grab = _moveStart - Offset(_moveBounds!.left, _moveBounds!.top);
        final top = _toPage(over, screen) - grab;
        _dropPage = over;
        _dropBounds = InkBounds(
          top.dx,
          top.dy,
          top.dx + b.width,
          top.dy + b.height,
        );
        _live.bump();
        return;
      }
      if (_dropPage >= 0) {
        _dropPage = -1;
        _dropBounds = null;
        _live.bump();
      }
      final page = widget.editor.pages[_selectionPage];
      final b = _moveBounds!;
      final at = _toPage(_selectionPage, screen) - _moveStart;
      // The selection stays on the page.
      final x = at.dx.round().clamp(
        math.min(0, (-b.left).ceil()),
        math.max(0, (page.width - b.right).floor()),
      ) as int;
      final y = at.dy.round().clamp(
        math.min(0, (-b.top).ceil()),
        math.max(0, (page.height - b.bottom).floor()),
      ) as int;
      if (x != _movedX || y != _movedY) {
        final dx = x - _movedX;
        final dy = y - _movedY;
        if (_selection.isNotEmpty) {
          _selection = widget.editor.moveInk(
            _selectionPage,
            _selection,
            dx,
            dy,
          );
        }
        if (_selAssets.isNotEmpty) {
          _selAssets = widget.editor.moveAssets(
            _selectionPage,
            _selAssets,
            dx,
            dy,
          );
        }
        if (_selTexts.isNotEmpty) {
          _selTexts = widget.editor.moveTexts(
            _selectionPage,
            _selTexts,
            dx,
            dy,
          );
        }
        _movedX = x;
        _movedY = y;
        _live.bump();
      }
    } else {
      _lasso?.add(screen);
      _live.bump();
    }
  }

  /// The size of the picture of [a] in pixels, from the file's header.
  ({int width, int height})? _pixelSize(AssetElement a) {
    final status = a.status;
    if (status is! AssetUsable) return null;
    final w = status.pixelWidth;
    final h = status.pixelHeight;
    return w == null || h == null ? null : (width: w, height: h);
  }

  void _dragHandle(_Handle handle, Offset at) {
    final page = widget.editor.pages[_selectionPage];
    if (_singleShape) {
      final start = _handleStart! as ShapeElement;
      final t =
          Offset(
            at.dx.clamp(0, page.width).toDouble(),
            at.dy.clamp(0, page.height).toDouble(),
          ) +
          _shapeGrab;
      final next = widget.editor.reshapeInk(
        _selectionPage,
        _selection.first as ShapeElement,
        dragShapeHandle(
          start.geometry,
          handle.index,
          t.dx,
          t.dy,
          keepAspect: _isRegular(start.geometry),
        ),
      );
      if (next != null) {
        _selection = [next];
        _live.bump();
      }
      return;
    }
    if (_singleText) {
      // A text box is stretched freely; the text wraps again.
      final start = _handleStart! as TextElement;
      final r = _resizeRect(
        start.x,
        start.y,
        start.width,
        start.height,
        handle,
        at,
        page,
        keepAspect: false,
      );
      final current = _selTexts.first;
      if (r.x == current.x &&
          r.y == current.y &&
          r.width == current.width &&
          r.height == current.height) {
        return;
      }
      _selTexts = widget.editor.changeTexts(_selectionPage, [
        (
          current,
          current.copyWith(x: r.x, y: r.y, width: r.width, height: r.height),
        ),
      ], label: 'Resize');
      _live.bump();
      return;
    }
    final start = _handleStart! as AssetElement;
    final changed = _cropping
        ? _cropped(start, handle, at, page)
        : _resized(start, handle, at, page);
    if (changed == null) return;
    final current = _selAssets.first;
    if (changed.x == current.x &&
        changed.y == current.y &&
        changed.width == current.width &&
        changed.height == current.height &&
        changed.crop == current.crop) {
      return;
    }
    _selAssets = widget.editor.changeAssets(_selectionPage, [
      (current, changed),
    ], label: _cropping ? 'Crop' : 'Resize');
    _live.bump();
  }

  /// [a] with the handle pulled to [at]: a corner scales it keeping the
  /// proportions, a side stretches it on that axis only (Section 9.4.3
  /// allows both). It stays on the page and does not get smaller than
  /// 2 mm.
  AssetElement? _resized(
    AssetElement a,
    _Handle h,
    Offset at,
    EditablePage page,
  ) {
    final r = _resizeRect(
      a.x,
      a.y,
      a.width,
      a.height,
      h,
      at,
      page,
      keepAspect: h.sx != 0 && h.sy != 0,
    );
    return a.copyWith(x: r.x, y: r.y, width: r.width, height: r.height);
  }

  /// The box [x], [y], [w0], [h0] with the handle [h] pulled to [at]. With
  /// [keepAspect] a corner scales the box keeping its proportions; without,
  /// every handle moves only its own sides. The box stays on the page and
  /// keeps at least 2 mm in each direction.
  ({int x, int y, int width, int height}) _resizeRect(
    int x0,
    int y0,
    int width0,
    int height0,
    _Handle h,
    Offset at,
    EditablePage page, {
    required bool keepAspect,
  }) {
    final sx = h.sx;
    final sy = h.sy;
    final w0 = width0.toDouble();
    final h0 = height0.toDouble();
    // The side or corner that stays where it is.
    final ax = sx > 0 ? x0.toDouble() : x0 + w0;
    final ay = sy > 0 ? y0.toDouble() : y0 + h0;
    double w = w0;
    double hh = h0;
    if (sx != 0 && sy != 0 && keepAspect) {
      final fx = sx > 0 ? (at.dx - ax) / w0 : (ax - at.dx) / w0;
      final fy = sy > 0 ? (at.dy - ay) / h0 : (ay - at.dy) / h0;
      var f = (fx + fy) / 2;
      final room = math.min(
        (sx > 0 ? page.width - ax : ax) / w0,
        (sy > 0 ? page.height - ay : ay) / h0,
      );
      f = f.clamp(
        math.max(_minImageSize / w0, _minImageSize / h0),
        math.max(room, 0.0001),
      );
      w = w0 * f;
      hh = h0 * f;
    } else {
      if (sx != 0) {
        final room = sx > 0 ? page.width - ax : ax;
        w = (sx > 0 ? at.dx - ax : ax - at.dx).clamp(
          _minImageSize,
          math.max(room, _minImageSize),
        );
      }
      if (sy != 0) {
        final room = sy > 0 ? page.height - ay : ay;
        hh = (sy > 0 ? at.dy - ay : ay - at.dy).clamp(
          _minImageSize,
          math.max(room, _minImageSize),
        );
      }
    }
    final x = sx > 0 ? ax : (sx < 0 ? ax - w : x0.toDouble());
    final y = sy > 0 ? ay : (sy < 0 ? ay - hh : y0.toDouble());
    return (x: x.round(), y: y.round(), width: w.round(), height: hh.round());
  }

  /// [a] with the handle pulled to [at], showing less (or more, up to the
  /// whole picture) of the picture. The part that stays visible keeps its
  /// place and its scale.
  AssetElement? _cropped(
    AssetElement a,
    _Handle h,
    Offset at,
    EditablePage page,
  ) {
    final size = _pixelSize(a);
    if (size == null) return null;
    final c0 = a.crop ?? ImageCrop(0, 0, size.width, size.height);
    final scaleX = c0.width / a.width;
    final scaleY = c0.height / a.height;
    var cx = c0.x;
    var cy = c0.y;
    var cw = c0.width;
    var ch = c0.height;
    var x = a.x;
    var y = a.y;
    var w = a.width;
    var hh = a.height;
    final minW = math.max(_minImageSize, 1 / scaleX);
    final minH = math.max(_minImageSize, 1 / scaleY);
    if (h.sx < 0) {
      final left = at.dx.clamp(
        math.max(a.x - c0.x / scaleX, 0.0),
        a.x + a.width - minW,
      );
      cx = (c0.x + (left - a.x) * scaleX).round().clamp(0, c0.x + c0.width - 1);
      cw = c0.x + c0.width - cx;
      w = (cw / scaleX).round();
      x = a.x + a.width - w;
    } else if (h.sx > 0) {
      final right = at.dx.clamp(
        a.x + minW,
        math.min(a.x + (size.width - c0.x) / scaleX, page.width.toDouble()),
      );
      cw = ((right - a.x) * scaleX).round().clamp(1, size.width - c0.x);
      w = (cw / scaleX).round();
    }
    if (h.sy < 0) {
      final top = at.dy.clamp(
        math.max(a.y - c0.y / scaleY, 0.0),
        a.y + a.height - minH,
      );
      cy = (c0.y + (top - a.y) * scaleY).round().clamp(0, c0.y + c0.height - 1);
      ch = c0.y + c0.height - cy;
      hh = (ch / scaleY).round();
      y = a.y + a.height - hh;
    } else if (h.sy > 0) {
      final bottom = at.dy.clamp(
        a.y + minH,
        math.min(a.y + (size.height - c0.y) / scaleY, page.height.toDouble()),
      );
      ch = ((bottom - a.y) * scaleY).round().clamp(1, size.height - c0.y);
      hh = (ch / scaleY).round();
    }
    final whole = cx == 0 && cy == 0 && cw == size.width && ch == size.height;
    return a.copyWith(
      x: x,
      y: y,
      width: math.max(1, w),
      height: math.max(1, hh),
      crop: whole ? null : ImageCrop(cx, cy, cw, ch),
      clearCrop: whole,
    );
  }

  /// Moves the selection to page [target], with its top left corner at the
  /// corner of [drop], inside the open 'Move' group (so one undo step holds
  /// the whole drag).
  void _moveToPage(int target, InkBounds drop) {
    final source = _selectionPage;
    final ink = _selection;
    final assets = _selAssets;
    final texts = _selTexts;
    final clip = copySelection();
    if (clip == null) return;
    final pasted = widget.editor.pasteClip(
      target,
      clip,
      dx: (drop.left - clip.bounds.left).round(),
      dy: (drop.top - clip.bounds.top).round(),
    );
    if (ink.isNotEmpty) widget.editor.eraseInk(source, ink);
    if (assets.isNotEmpty) widget.editor.removeAssets(source, assets);
    if (texts.isNotEmpty) widget.editor.removeTexts(source, texts);
    _setSelection(target, pasted.ink, pasted.assets, pasted.texts);
  }

  void _endSelect({required bool cancelled}) {
    if (_rotating) {
      _rotating = false;
      _rotStart = const [];
      widget.editor.endGroup();
      _publish();
    } else if (_handle != null) {
      _handle = null;
      _handleStart = null;
      widget.editor.endGroup();
      _publish();
    } else if (_moving) {
      final drop = cancelled ? null : _dropBounds;
      final target = _dropPage;
      _dropPage = -1;
      _dropBounds = null;
      // Still moving while the selection changes pages, so that the edits do
      // not trim the selection (_onEdit).
      if (drop != null) _moveToPage(target, drop);
      _moving = false;
      widget.editor.endGroup();
      _moveBounds = null;
      _publish();
    } else if (_lasso != null) {
      final lasso = _lasso!;
      _lasso = null;
      if (_textDrag) {
        _textDrag = false;
        if (!cancelled) _finishTextDrag(lasso);
      } else if (!cancelled) {
        _finishLasso(lasso);
      }
    }
    _live.bump();
  }

  /// A tap with the text tool asks for a text at that place; a drag asks for
  /// a text box of that size.
  void _finishTextDrag(List<Offset> drag) {
    final page = _lassoPage;
    final reach = drag.fold<double>(
      0,
      (sum, p) => math.max(sum, (p - _lassoStartScreen).distance),
    );
    final a = _toPage(page, _lassoStartScreen);
    if (reach < 12) {
      widget.onTextTap?.call(page, a);
      return;
    }
    final b = _toPage(page, drag.last);
    final box = Rect.fromPoints(a, b);
    final p = widget.editor.pages[page];
    final clipped = box.intersect(
      Rect.fromLTWH(0, 0, p.width.toDouble(), p.height.toDouble()),
    );
    if (clipped.width < _minImageSize || clipped.height < _minImageSize) {
      widget.onTextTap?.call(page, a);
      return;
    }
    widget.onTextBox?.call(page, clipped);
  }

  void _finishLasso(List<Offset> lasso) {
    final page = _lassoPage;
    final travelled = lasso.fold<double>(
      0,
      (sum, p) => math.max(sum, (p - _lassoStartScreen).distance),
    );
    if (travelled < 6) {
      // A tap: the ink under it, or else the topmost image.
      final at = _toPage(page, _lassoStartScreen);
      final ink = widget.editor
          .inkAt(page, at.dx, at.dy, 8 / (_view.value.zoom * logicalPxPerCoord))
          .take(1)
          .toList();
      final texts = ink.isNotEmpty
          ? const <TextElement>[]
          : widget.editor.textsAt(page, at.dx, at.dy).take(1).toList();
      final assets = ink.isNotEmpty || texts.isNotEmpty
          ? const <AssetElement>[]
          : widget.editor.assetsAt(page, at.dx, at.dy).take(1).toList();
      _setSelection(page, ink, assets, texts);
      return;
    }
    final polygon = [
      for (final p in lasso) (_toPage(page, p).dx, _toPage(page, p).dy),
    ];
    _setSelection(
      page,
      widget.editor.inkInPolygon(page, polygon),
      widget.editor.assetsInPolygon(page, polygon),
      widget.editor.textsInPolygon(page, polygon),
    );
  }

  void _addPoint(_Live live, PointerEvent e) {
    final page = widget.editor.pages[live.pageIndex];
    final p = _toPage(live.pageIndex, e.localPosition);
    final x = p.dx.round().clamp(0, page.width);
    final y = p.dy.round().clamp(0, page.height);
    final last = live.points.isEmpty ? null : live.points.last;
    if (last != null && last.x == x && last.y == y) return;
    final range = e.pressureMax - e.pressureMin;
    final pressure = live.noPressure || range <= 0
        ? 255
        : (((e.pressure - e.pressureMin) / range).clamp(0.0, 1.0) * 255)
              .round();
    // Only a stylus leans, and a pen that is upright (or a device that does
    // not report tilt) has no direction either, so there is nothing to keep.
    final leans =
        (e.kind == PointerDeviceKind.stylus ||
            e.kind == PointerDeviceKind.invertedStylus) &&
        e.tilt > 0;
    final angles = leans ? penAngles(e.tilt, e.orientation) : null;
    live.points.add(
      StrokePoint(
        x: x,
        y: y,
        pressure: pressure,
        timestamp: ((e.timeStamp.inMicroseconds - live.startMicros) / 1000)
            .round()
            .clamp(0, 0x7FFFFFFF),
        tiltX: angles?.tiltX,
        tiltY: angles?.tiltY,
        azimuth: angles?.azimuth,
      ),
    );
  }

  /// Erases along the way from the last position to [screen]. A fast stroke
  /// of the pen has few samples; checking only those would skip ink that the
  /// eraser passed over.
  void _eraseAt(_Live live, Offset screen) {
    final from = live.lastErased ?? screen;
    live.lastErased = screen;
    final steps = math.max(
      1,
      ((screen - from).distance / (_eraserRadiusPx / 2)).ceil(),
    );
    final radius = _eraserRadiusPx / (_view.value.zoom * logicalPxPerCoord);
    for (var i = 1; i <= steps; i++) {
      final at = Offset.lerp(from, screen, i / steps)!;
      final p = _toPage(live.pageIndex, at);
      if (widget.tools.eraserMode == EraserMode.partialStroke) {
        widget.editor.eraseInkPartial(live.pageIndex, p.dx, p.dy, radius);
        continue;
      }
      final hits = widget.editor.inkAt(live.pageIndex, p.dx, p.dy, radius);
      if (hits.isNotEmpty) widget.editor.eraseInk(live.pageIndex, hits);
    }
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer == _panPointer) {
      final v = _view.value;
      _setByUser(v.zoom, v.offset + e.delta);
      return;
    }
    if (e.pointer == _laserPointer) {
      _laserAt(e.localPosition);
      return;
    }
    if (e.pointer == _penPointer) {
      _penLast = e.localPosition;
      final live = _stroke!;
      if (_selecting) {
        _moveSelect(e.localPosition);
      } else if (_erasing) {
        _eraseAt(live, e.localPosition);
      } else if (live.shape != null) {
        _dragSnap(live, e.localPosition);
      } else {
        _addPoint(live, e);
        if ((e.localPosition - _holdAnchor).distance > _holdSlop) {
          _holdAnchor = e.localPosition;
          _restartHold();
        }
        _live.bump();
      }
      return;
    }
    if (_touches.containsKey(e.pointer)) {
      if (_tapPointer != null &&
          (e.localPosition - _tapStart).distance > kTouchSlop) {
        _tapPointer = null;
      }
      _touches[e.pointer] = e.localPosition;
      _updateTouchGesture(e.delta, e.timeStamp);
    }
  }

  void _onUp(PointerUpEvent e) {
    if (e.pointer == _panPointer) {
      _panPointer = null;
    } else if (e.pointer == _laserPointer) {
      _laserPointer = null;
      _laserLast = _laserNow;
    } else if (e.pointer == _penPointer) {
      final live = _stroke!;
      if (_selecting) {
        _endSelect(cancelled: false);
      } else if (_erasing) {
        widget.editor.endGroup();
      } else if (live.shape != null) {
        _commitShape(live);
      } else {
        _addPoint(live, e);
        _commit(live);
      }
      _endPen();
    } else if (_touches.containsKey(e.pointer)) {
      // The last finger leaving a scroll lets the page glide on.
      final scrolled = _touches.length == 1;
      _touches.remove(e.pointer);
      if (_tapPointer == e.pointer) clearSelection();
      _tapPointer = null;
      if (scrolled) {
        _fling.release(e.timeStamp);
      } else {
        _fling.reset();
      }
      _restartTouchGesture();
    }
  }

  void _onCancel(PointerCancelEvent e) {
    if (e.pointer == _panPointer) {
      _panPointer = null;
    } else if (e.pointer == _laserPointer) {
      _laserPointer = null;
      _laserLast = _laserNow;
    } else if (e.pointer == _penPointer) {
      // The system took the pointer (a palm, a gesture): the stroke is not
      // finished and is dropped. Erasing that was done stays and is one step.
      if (_selecting) {
        _endSelect(cancelled: true);
      } else if (_erasing) {
        widget.editor.endGroup();
      }
      _endPen();
    } else if (_touches.remove(e.pointer) != null) {
      _tapPointer = null;
      _fling.reset();
      _restartTouchGesture();
    }
  }

  /// Whether the pen that is down uses the select tool.
  bool get _selecting =>
      _moving || _rotating || _lasso != null || _handle != null;

  void _endPen() {
    _holdTimer?.cancel();
    _penPointer = null;
    _stroke = null;
    _erasing = false;
    _live.bump();
  }

  void _commit(_Live live) {
    if (live.points.isEmpty) return;
    final tool = widget.tools.tool;
    final pen = tool.pen;
    if (pen == null) return;
    final page = widget.editor.pages[live.pageIndex];
    widget.editor.addInk(
      live.pageIndex,
      Stroke(
        id: page.nextInkId(),
        tool: pen,
        sourceToolType: pen.index,
        color: widget.tools.colorOf(tool)!,
        baseWidth: widget.tools.widthOf(tool)!,
        createdAt: DateTime.now().millisecondsSinceEpoch,
        points: live.points,
        noPressure: live.noPressure,
        hasTimestamps: true,
      ),
    );
  }

  // --- touch navigation ----------------------------------------------------

  void _restartTouchGesture() {
    if (_touches.length < 2) return;
    final (a, b) = _firstTwo();
    final v = _view.value;
    _pinchStartDistance = math.max(1, (a - b).distance);
    _pinchStartZoom = v.zoom;
    _pinchStartWorld = ((a + b) / 2 - v.offset) / v.zoom;
  }

  (Offset, Offset) _firstTwo() {
    final it = _touches.values.iterator..moveNext();
    final a = it.current;
    it.moveNext();
    return (a, it.current);
  }

  void _updateTouchGesture(Offset delta, Duration at) {
    if (_touches.length == 1) {
      _fling.track(delta, at);
      final v = _view.value;
      _setByUser(v.zoom, v.offset + delta);
    } else if (_touches.length >= 2) {
      final (a, b) = _firstTwo();
      final zoom = (_pinchStartZoom * (a - b).distance / _pinchStartDistance)
          .clamp(_minZoom, _maxZoom);
      _setByUser(zoom, (a + b) / 2 - _pinchStartWorld * zoom);
    }
  }

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (HardwareKeyboard.instance.isControlPressed) {
      _zoomAround(event.localPosition, math.exp(-event.scrollDelta.dy / 300));
    } else {
      final v = _view.value;
      _setByUser(v.zoom, v.offset - event.scrollDelta);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        _onSize(constraints.biggest);
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onDown,
          onPointerMove: _onMove,
          onPointerUp: _onUp,
          onPointerCancel: _onCancel,
          onPointerHover: _onHover,
          onPointerSignal: _onSignal,
          child: ClipRect(
            child: CustomPaint(
              size: Size.infinite,
              painter: _EditorPainter(
                editor: widget.editor,
                tiles: widget.tiles,
                tools: widget.tools,
                boxes: _boxes,
                view: _view,
                live: _live,
                liveStroke: () => _stroke,
                laser: () => _LaserView(
                  trail: _trail,
                  now: _laserNow,
                  last: _laserLast,
                  down: _laserPointer != null,
                  active: _laserTicker?.isActive ?? false,
                  at: _laserPos,
                  color: Color(
                    (widget.tools.colorOf(EditorTool.laser) ??
                            const InkColor(229, 72, 77, 255))
                        .argb,
                  ),
                  radius: (widget.tools.widthOf(EditorTool.laser) ?? 9)
                      .toDouble(),
                ),
                selection: () => _SelectionView(
                  page: _selectionPage,
                  bounds: _selectionPage < 0 ? null : _selectionBounds(),
                  handles: _selectionPage >= 0 && _singleImage
                      ? _selAssets.first.bounds
                      : (_selectionPage >= 0 && _singleText
                            ? _selTexts.first.bounds
                            : null),
                  shapeHandles: _selectionPage >= 0 && _singleShape
                      ? shapeHandles(
                          (_selection.first as ShapeElement).geometry,
                        )
                      : null,
                  rotateHandle: _rotateHandle,
                  rotationDegrees: _rotating ? _rotDegrees : null,
                  dropPage: _dropPage,
                  dropBounds: _dropBounds,
                  textDrag: _textDrag,
                  cropping: _cropping,
                  lassoPage: _lassoPage,
                  lasso: _lasso,
                ),
                accent: context.ink.accent,
                erasing: () => _erasing,
                devicePixelRatio: dpr,
                unreadableTitle: widget.unreadableTitle,
                unreadableDetail: widget.unreadableDetail,
                invert: invertPagesOf(context),
                background: Theme.of(context).colorScheme.surfaceContainer,
                contentWidth: _contentWidth,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _EditorPainter extends CustomPainter {
  _EditorPainter({
    required this.editor,
    required this.tiles,
    required this.tools,
    required this.boxes,
    required this.view,
    required this.live,
    required this.liveStroke,
    required this.selection,
    required this.laser,
    required this.accent,
    required this.erasing,
    required this.devicePixelRatio,
    required this.unreadableTitle,
    required this.unreadableDetail,
    required this.background,
    required this.contentWidth,
    required this.invert,
  }) : super(repaint: Listenable.merge([view, tiles, live, tools]));

  final NoteEditor editor;
  final PageTileCache tiles;
  final ToolState tools;
  final List<_PageBox> boxes;
  final ValueNotifier<_View> view;
  final _Repaint live;
  final _Live? Function() liveStroke;
  final _SelectionView Function() selection;
  final _LaserView Function() laser;
  final Color accent;
  final bool Function() erasing;
  final double devicePixelRatio;
  final String Function(int) unreadableTitle;
  final String Function(String, String) unreadableDetail;
  final Color background;
  final double contentWidth;

  /// Show the page with inverted brightness (dark mode).
  final bool invert;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final v = view.value;
    canvas
      ..save()
      ..translate(v.offset.dx, v.offset.dy)
      ..scale(v.zoom);

    final worldTop = -v.offset.dy / v.zoom;
    final worldBottom = (size.height - v.offset.dy) / v.zoom;
    final pixelsPerCoord = v.zoom * logicalPxPerCoord * devicePixelRatio;
    final stroke = liveStroke();
    final sel = selection();

    // The page list may have changed since the layout (until the next build).
    final count = math.min(boxes.length, editor.pages.length);
    for (var i = 0; i < count; i++) {
      final box = boxes[i];
      if (box.top + box.height < worldTop || box.top > worldBottom) continue;
      final left = (contentWidth - box.width) / 2;
      canvas
        ..save()
        ..translate(left, box.top);
      canvas.drawRect(
        Rect.fromLTWH(1, 2, box.width, box.height),
        Paint()..color = const Color(0x33000000),
      );
      canvas.scale(logicalPxPerCoord);
      final page = editor.pages[i];
      if (page.content != null) {
        // The part of the page on screen, in coord units.
        final visible = InkBounds(
          (-v.offset.dx / v.zoom - left) / logicalPxPerCoord,
          (worldTop - box.top) / logicalPxPerCoord,
          ((size.width - v.offset.dx) / v.zoom - left) / logicalPxPerCoord,
          (worldBottom - box.top) / logicalPxPerCoord,
        );
        // Tiles and the stroke being drawn are inverted together; the
        // selection and handles are drawn after the layer, in UI colors.
        if (invert) {
          canvas.saveLayer(
            Rect.fromLTWH(0, 0, page.width.toDouble(), page.height.toDouble()),
            Paint()..colorFilter = pageInversionFilter,
          );
        }
        tiles.paintPage(canvas, i, visible, pixelsPerCoord);
        if (stroke != null &&
            stroke.pageIndex == i &&
            !erasing() &&
            (stroke.points.isNotEmpty || stroke.shape != null)) {
          final tool = tools.tool;
          final pen = tool.pen;
          if (pen != null) {
            canvas
              ..save()
              ..clipRect(
                Rect.fromLTWH(
                  0,
                  0,
                  page.width.toDouble(),
                  page.height.toDouble(),
                ),
              );
            final shape = stroke.shape;
            paintInk(
              canvas,
              shape != null
                  ? ShapeElement(
                      id: 0,
                      tool: pen,
                      sourceToolType: pen.index,
                      color: tools.colorOf(tool)!,
                      baseWidth: stroke.width,
                      geometry: shape,
                    )
                  : Stroke(
                      id: 0,
                      tool: pen,
                      sourceToolType: pen.index,
                      color: tools.colorOf(tool)!,
                      baseWidth: tools.widthOf(tool)!,
                      points: stroke.points,
                      noPressure: stroke.noPressure,
                    ),
            );
            canvas.restore();
          }
        }
        if (invert) canvas.restore();
        _paintSelection(canvas, i, sel, v, left, box.top);
      } else {
        final state = page.unreadable!;
        paintUnreadablePage(
          canvas,
          Size(_placeholderWidth.toDouble(), _placeholderHeight.toDouble()),
          unreadableTitle(i + 1),
          unreadableDetail(state.section, state.reason),
        );
      }
      canvas.restore();
    }
    canvas.restore();
    _paintLaser(canvas, laser());
  }

  /// The tail and the dot of the laser pointer, in screen coordinates.
  void _paintLaser(Canvas canvas, _LaserView laser) {
    if (!laser.active) return;
    final trail = laser.trail;
    final life = _laserTrailLife.inMicroseconds;
    for (var i = 1; i < trail.length; i++) {
      final age = (laser.now - trail[i].time).inMicroseconds;
      final fade = (1 - age / life).clamp(0.0, 1.0);
      if (fade <= 0) continue;
      canvas.drawLine(
        trail[i - 1].at,
        trail[i].at,
        Paint()
          ..color = laser.color.withValues(alpha: 0.55 * fade)
          ..strokeWidth = laser.radius * (0.4 + 1.2 * fade)
          ..strokeCap = StrokeCap.round,
      );
    }
    // The dot stays where the pointer is, then fades.
    final idle = laser.down ? Duration.zero : laser.now - laser.last;
    final dot = idle <= _laserHold
        ? 1.0
        : (1 - (idle - _laserHold).inMicroseconds / _laserFade.inMicroseconds)
              .clamp(0.0, 1.0);
    if (dot <= 0) return;
    final at = laser.at;
    canvas
      ..drawCircle(
        at,
        laser.radius * 2.6,
        Paint()..color = laser.color.withValues(alpha: 0.22 * dot),
      )
      ..drawCircle(
        at,
        laser.radius,
        Paint()..color = laser.color.withValues(alpha: dot),
      )
      ..drawCircle(
        at,
        laser.radius * 0.4,
        Paint()..color = Colors.white.withValues(alpha: 0.9 * dot),
      );
  }

  /// The box around the selection, and the lasso that is being drawn.
  void _paintSelection(
    Canvas canvas,
    int i,
    _SelectionView sel,
    _View v,
    double left,
    double top,
  ) {
    // One logical pixel, in coord units.
    final px = 1 / (v.zoom * logicalPxPerCoord);
    final bounds = sel.bounds;
    if (sel.page == i && bounds != null) {
      final r = Rect.fromLTRB(
        bounds.left,
        bounds.top,
        bounds.right,
        bounds.bottom,
      ).inflate(4 * px);
      canvas
        ..drawRect(r, Paint()..color = accent.withValues(alpha: 0.08))
        ..drawRect(
          r,
          Paint()
            ..color = accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 * px,
        );
    }
    final handles = sel.handles;
    if (sel.page == i && handles != null) {
      final half = 6 * px;
      for (final h in _Handle.values) {
        final c = Offset(
          h.sx < 0
              ? handles.left
              : (h.sx > 0 ? handles.right : (handles.left + handles.right) / 2),
          h.sy < 0
              ? handles.top
              : (h.sy > 0
                    ? handles.bottom
                    : (handles.top + handles.bottom) / 2),
        );
        final r = Rect.fromCenter(center: c, width: 2 * half, height: 2 * half);
        canvas
          ..drawRect(
            r,
            Paint()..color = sel.cropping ? accent : const Color(0xFFFFFFFF),
          )
          ..drawRect(
            r,
            Paint()
              ..color = accent
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5 * px,
          );
      }
    }
    final shapeHandles = sel.shapeHandles;
    if (sel.page == i && shapeHandles != null) {
      final half = 6 * px;
      for (final (x, y) in shapeHandles) {
        final r = Rect.fromCenter(
          center: Offset(x, y),
          width: 2 * half,
          height: 2 * half,
        );
        canvas
          ..drawRect(r, Paint()..color = const Color(0xFFFFFFFF))
          ..drawRect(
            r,
            Paint()
              ..color = accent
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5 * px,
          );
      }
    }
    final rotateHandle = sel.rotateHandle;
    final selBounds = sel.bounds;
    if (sel.page == i && rotateHandle != null && selBounds != null) {
      final stem = Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 * px;
      // A filled round button with a turning arrow in it, so that it reads as
      // "rotate" without a label.
      final r = 13 * px;
      final arrow = Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8 * px
        ..strokeCap = StrokeCap.round;
      final ar = 6 * px;
      final tip =
          rotateHandle + Offset(ar * math.cos(-0.3), ar * math.sin(-0.3));
      canvas
        ..drawLine(
          Offset((selBounds.left + selBounds.right) / 2, selBounds.top),
          rotateHandle + Offset(0, r),
          stem,
        )
        ..drawCircle(
          rotateHandle + Offset(0, 1.5 * px),
          r,
          Paint()..color = const Color(0x33000000),
        )
        ..drawCircle(rotateHandle, r, Paint()..color = accent)
        ..drawCircle(
          rotateHandle,
          r,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 * px,
        )
        ..drawArc(
          Rect.fromCircle(center: rotateHandle, radius: ar),
          -0.3,
          4.7,
          false,
          arrow,
        )
        ..drawLine(tip, tip + Offset(3.2 * px, -2.6 * px), arrow)
        ..drawLine(tip, tip + Offset(-2.4 * px, -3.4 * px), arrow);
      final degrees = sel.rotationDegrees;
      if (degrees != null) {
        final label = TextPainter(
          text: TextSpan(
            text: '${degrees.round()}\u00B0',
            style: TextStyle(
              color: Colors.white,
              fontSize: 14 * px,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final box = Rect.fromCenter(
          center: rotateHandle - Offset(0, r + 16 * px),
          width: label.width + 16 * px,
          height: label.height + 8 * px,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(box, Radius.circular(box.height / 2)),
          Paint()..color = const Color(0xE6202020),
        );
        label.paint(canvas, box.center - Offset(label.width, label.height) / 2);
        label.dispose();
      }
    }
    final drop = sel.dropBounds;
    if (sel.dropPage == i && drop != null) {
      final r = Rect.fromLTRB(drop.left, drop.top, drop.right, drop.bottom);
      canvas
        ..drawRect(r, Paint()..color = accent.withValues(alpha: 0.12))
        ..drawRect(
          r,
          Paint()
            ..color = accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2 * px,
        );
    }
    final lasso = sel.lasso;
    if (sel.lassoPage == i &&
        lasso != null &&
        lasso.length > 1 &&
        sel.textDrag) {
      Offset toPage(Offset s) {
        final w = (s - v.offset) / v.zoom;
        return Offset(
          (w.dx - left) / logicalPxPerCoord,
          (w.dy - top) / logicalPxPerCoord,
        );
      }

      final r = Rect.fromPoints(toPage(lasso.first), toPage(lasso.last));
      canvas
        ..drawRect(r, Paint()..color = accent.withValues(alpha: 0.08))
        ..drawRect(
          r,
          Paint()
            ..color = accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 * px,
        );
    } else if (sel.lassoPage == i && lasso != null && lasso.length > 1) {
      // The lasso points are screen positions: back to this page's coords.
      final path = Path();
      for (var k = 0; k < lasso.length; k++) {
        final w = (lasso[k] - v.offset) / v.zoom;
        final x = (w.dx - left) / logicalPxPerCoord;
        final y = (w.dy - top) / logicalPxPerCoord;
        if (k == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas
        ..drawPath(
          path..close(),
          Paint()..color = accent.withValues(alpha: 0.1),
        )
        ..drawPath(
          path,
          Paint()
            ..color = accent
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5 * px
            ..strokeJoin = StrokeJoin.round,
        );
    }
  }

  @override
  bool shouldRepaint(_EditorPainter old) =>
      old.editor != editor ||
      old.boxes != boxes ||
      old.devicePixelRatio != devicePixelRatio ||
      old.background != background ||
      old.invert != invert;
}
