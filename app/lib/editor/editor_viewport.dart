// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Ink;
import 'package:flutter/services.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../render/asset_renderer.dart';
import '../render/ink_renderer.dart';
import '../render/units.dart';
import '../theme/ink_tokens.dart';
import 'tile_cache.dart';
import 'tool_state.dart';

const _gap = 24.0;
const _margin = 16.0;
const _maxZoom = 8.0;

// SPEC-AMBIGUITY: see DocumentViewport; the same A4 placeholder is used for
// a page whose size is unknown.
const _placeholderWidth = 21000;
const _placeholderHeight = 29700;

/// Radius of the eraser in logical pixels on screen.
const _eraserRadiusPx = 10.0;

/// Pages below each other, with drawing, erasing, pan and zoom.
///
/// Input rules (from the input spike, `docs/input-spike.md`):
///
/// - A stylus and the mouse draw. A finger pans and zooms, unless
///   [ToolState.fingerDraws] is set.
/// - The inverted end of a stylus, and a stylus with a side button pressed,
///   erase. The S Pen reports its one button as the primary stylus button
///   (spike, section 4); other pens use the secondary one.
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
    this.selectionInfo,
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

  /// Told what is selected (the select tool).
  final ValueNotifier<SelectionInfo>? selectionInfo;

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
  });

  /// How many ink elements and images are selected.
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
      other.cropped == cropped;

  @override
  int get hashCode => Object.hash(count, image, cropping, cropped);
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
    required this.cropping,
    required this.lassoPage,
    required this.lasso,
  });

  final int page;
  final InkBounds? bounds;

  /// The rectangle whose handles are shown: a single selected image.
  final InkBounds? handles;
  final bool cropping;
  final int lassoPage;
  final List<Offset>? lasso;
}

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

class EditorViewportState extends State<EditorViewport> {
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
  double _pinchStartDistance = 0;
  double _pinchStartZoom = 1;
  Offset _pinchStartWorld = Offset.zero;

  // The pointer that draws or erases.
  int? _penPointer;
  _Live? _stroke;
  bool _erasing = false;

  // The select tool: the selected ink, the lasso, and a move in progress.
  int _selectionPage = -1;
  List<Ink> _selection = const [];
  List<AssetElement> _selAssets = const [];
  bool _cropping = false;
  _Handle? _handle;
  AssetElement? _handleStart;
  List<Offset>? _lasso;
  int _lassoPage = -1;
  Offset _lassoStartScreen = Offset.zero;
  bool _moving = false;
  Offset _moveStart = Offset.zero;
  InkBounds? _moveBounds;
  int _movedX = 0;
  int _movedY = 0;

  // A middle-button drag pans.
  int? _panPointer;

  /// The current stroke while it is drawn, for tests.
  int get livePointCount => _stroke?.points.length ?? 0;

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
  }

  void _onTool() {
    if (widget.tools.tool != EditorTool.select && _hasSelection) {
      clearSelection();
    }
  }

  bool get _hasSelection => _selection.isNotEmpty || _selAssets.isNotEmpty;

  /// An edit that the selection did not make (undo, a stroke): ink and
  /// images that are not on the page any more cannot stay selected.
  void _onEdit(EditChange change) {
    if (_moving || _handle != null || !_hasSelection) return;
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
    if (stillInk.length != _selection.length ||
        stillAssets.length != _selAssets.length) {
      _setSelection(_selectionPage, stillInk, stillAssets);
    }
  }

  bool get _singleImage =>
      _selection.isEmpty &&
      _selAssets.length == 1 &&
      _selAssets.first.kind == AssetKind.image &&
      _selAssets.first.status is AssetUsable;

  void _setSelection(
    int page,
    List<Ink> ink, [
    List<AssetElement> assets = const [],
  ]) {
    final empty = ink.isEmpty && assets.isEmpty;
    _selectionPage = empty ? -1 : page;
    _selection = ink;
    _selAssets = assets;
    _publish();
    _live.bump();
  }

  void _publish() {
    if (!_singleImage) _cropping = false;
    widget.selectionInfo?.value = SelectionInfo(
      count: _selection.length + _selAssets.length,
      image: _singleImage,
      cropping: _cropping,
      cropped: _singleImage && _selAssets.first.crop != null,
    );
  }

  /// Ends the selection.
  void clearSelection() => _setSelection(-1, const []);

  /// Selects [asset] of [pageIndex] (a picture that was just placed).
  void selectAsset(int pageIndex, AssetElement asset) =>
      _setSelection(pageIndex, const [], [asset]);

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
    widget.editor.endGroup();
    clearSelection();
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
    _stroke = null;
    _penPointer = null;
    _erasing = false;
    _lasso = null;
    _moving = false;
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

  double get _minZoom => _fitZoom * 0.5;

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
      _set(_fitZoom, Offset.zero);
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
    PointerDeviceKind.touch => widget.tools.fingerDraws,
    _ => false,
  };

  bool _isEraser(PointerEvent e) =>
      widget.tools.tool == EditorTool.eraser ||
      e.kind == PointerDeviceKind.invertedStylus ||
      (e.kind == PointerDeviceKind.stylus &&
          e.buttons & (kPrimaryStylusButton | kSecondaryStylusButton) != 0);

  void _onDown(PointerDownEvent e) {
    if (e.kind == PointerDeviceKind.mouse &&
        e.buttons & kMiddleMouseButton != 0) {
      _panPointer = e.pointer;
      return;
    }
    if (_draws(e)) {
      if (_penPointer != null) return;
      _beginPen(e);
    } else if (e.kind == PointerDeviceKind.touch) {
      _touches[e.pointer] = e.localPosition;
      _restartTouchGesture();
    }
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
    // A finger that was panning stops when the pen goes down.
    _touches.clear();
    if (widget.tools.tool == EditorTool.select && !_isEraser(e)) {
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
      _live.bump();
    }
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
    if (!_singleImage || page != _selectionPage) return null;
    final b = _selAssets.first.bounds;
    _Handle? best;
    var bestDistance = 22.0;
    for (final h in _Handle.values) {
      final d = (_toScreen(page, _handlePoint(b, h)) - screen).distance;
      if (d < bestDistance) {
        bestDistance = d;
        best = h;
      }
    }
    return best;
  }

  InkBounds? _selectionBounds() {
    final ink = boundsOfAll(_selection);
    InkBounds? all = ink;
    for (final a in _selAssets) {
      all = all == null ? a.bounds : all.union(a.bounds);
    }
    return all;
  }

  void _beginSelect(int page, Offset screen) {
    _lassoStartScreen = screen;
    final at = _toPage(page, screen);
    final handle = _handleAt(page, screen);
    if (handle != null) {
      // A handle of the selected image resizes or crops it.
      _handle = handle;
      _handleStart = _selAssets.first;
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
    if (handle != null) {
      _dragHandle(handle, _toPage(_selectionPage, screen));
    } else if (_moving) {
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
    final start = _handleStart!;
    final page = widget.editor.pages[_selectionPage];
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
    final sx = h.sx;
    final sy = h.sy;
    final w0 = a.width.toDouble();
    final h0 = a.height.toDouble();
    // The side or corner that stays where it is.
    final ax = sx > 0 ? a.x.toDouble() : a.x + w0;
    final ay = sy > 0 ? a.y.toDouble() : a.y + h0;
    double w;
    double hh;
    if (sx != 0 && sy != 0) {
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
    } else if (sx != 0) {
      final room = sx > 0 ? page.width - ax : ax;
      w = (sx > 0 ? at.dx - ax : ax - at.dx).clamp(
        _minImageSize,
        math.max(room, _minImageSize),
      );
      hh = h0;
    } else {
      final room = sy > 0 ? page.height - ay : ay;
      hh = (sy > 0 ? at.dy - ay : ay - at.dy).clamp(
        _minImageSize,
        math.max(room, _minImageSize),
      );
      w = w0;
    }
    final x = sx > 0 ? ax : (sx < 0 ? ax - w : a.x.toDouble());
    final y = sy > 0 ? ay : (sy < 0 ? ay - hh : a.y.toDouble());
    return a.copyWith(
      x: x.round(),
      y: y.round(),
      width: w.round(),
      height: hh.round(),
    );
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

  void _endSelect({required bool cancelled}) {
    if (_handle != null) {
      _handle = null;
      _handleStart = null;
      widget.editor.endGroup();
      _publish();
    } else if (_moving) {
      _moving = false;
      widget.editor.endGroup();
      _moveBounds = null;
      _publish();
    } else if (_lasso != null) {
      final lasso = _lasso!;
      _lasso = null;
      if (!cancelled) _finishLasso(lasso);
    }
    _live.bump();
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
      final assets = ink.isNotEmpty
          ? const <AssetElement>[]
          : widget.editor.assetsAt(page, at.dx, at.dy).take(1).toList();
      _setSelection(page, ink, assets);
      return;
    }
    final polygon = [
      for (final p in lasso) (_toPage(page, p).dx, _toPage(page, p).dy),
    ];
    _setSelection(
      page,
      widget.editor.inkInPolygon(page, polygon),
      widget.editor.assetsInPolygon(page, polygon),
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
    live.points.add(
      StrokePoint(
        x: x,
        y: y,
        pressure: pressure,
        timestamp: ((e.timeStamp.inMicroseconds - live.startMicros) / 1000)
            .round()
            .clamp(0, 0x7FFFFFFF),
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
    if (e.pointer == _penPointer) {
      final live = _stroke!;
      if (_selecting) {
        _moveSelect(e.localPosition);
      } else if (_erasing) {
        _eraseAt(live, e.localPosition);
      } else {
        _addPoint(live, e);
        _live.bump();
      }
      return;
    }
    if (_touches.containsKey(e.pointer)) {
      _touches[e.pointer] = e.localPosition;
      _updateTouchGesture(e.delta);
    }
  }

  void _onUp(PointerUpEvent e) {
    if (e.pointer == _panPointer) {
      _panPointer = null;
    } else if (e.pointer == _penPointer) {
      final live = _stroke!;
      if (_selecting) {
        _endSelect(cancelled: false);
      } else if (_erasing) {
        widget.editor.endGroup();
      } else {
        _addPoint(live, e);
        _commit(live);
      }
      _endPen();
    } else if (_touches.remove(e.pointer) != null) {
      _restartTouchGesture();
    }
  }

  void _onCancel(PointerCancelEvent e) {
    if (e.pointer == _panPointer) {
      _panPointer = null;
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
      _restartTouchGesture();
    }
  }

  /// Whether the pen that is down uses the select tool.
  bool get _selecting => _moving || _lasso != null || _handle != null;

  void _endPen() {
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

  void _updateTouchGesture(Offset delta) {
    if (_touches.length == 1) {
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
                selection: () => _SelectionView(
                  page: _selectionPage,
                  bounds: _selectionPage < 0 ? null : _selectionBounds(),
                  handles: _selectionPage >= 0 && _singleImage
                      ? _selAssets.first.bounds
                      : null,
                  cropping: _cropping,
                  lassoPage: _lassoPage,
                  lasso: _lasso,
                ),
                accent: context.ink.accent,
                erasing: () => _erasing,
                devicePixelRatio: dpr,
                unreadableTitle: widget.unreadableTitle,
                unreadableDetail: widget.unreadableDetail,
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
    required this.accent,
    required this.erasing,
    required this.devicePixelRatio,
    required this.unreadableTitle,
    required this.unreadableDetail,
    required this.background,
    required this.contentWidth,
  }) : super(repaint: Listenable.merge([view, tiles, live, tools]));

  final NoteEditor editor;
  final PageTileCache tiles;
  final ToolState tools;
  final List<_PageBox> boxes;
  final ValueNotifier<_View> view;
  final _Repaint live;
  final _Live? Function() liveStroke;
  final _SelectionView Function() selection;
  final Color accent;
  final bool Function() erasing;
  final double devicePixelRatio;
  final String Function(int) unreadableTitle;
  final String Function(String, String) unreadableDetail;
  final Color background;
  final double contentWidth;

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
        tiles.paintPage(canvas, i, visible, pixelsPerCoord);
        if (stroke != null &&
            stroke.pageIndex == i &&
            !erasing() &&
            stroke.points.isNotEmpty) {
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
            paintInk(
              canvas,
              Stroke(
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
    final lasso = sel.lasso;
    if (sel.lassoPage == i && lasso != null && lasso.length > 1) {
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
      old.background != background;
}
