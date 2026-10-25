// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../render/asset_renderer.dart';
import '../render/ink_renderer.dart';
import '../render/units.dart';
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

  @override
  State<EditorViewport> createState() => EditorViewportState();
}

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

  // A middle-button drag pans.
  int? _panPointer;

  /// The current stroke while it is drawn, for tests.
  int get livePointCount => _stroke?.points.length ?? 0;

  /// Current zoom, for tests.
  double get zoom => _view.value.zoom;

  late final StreamSubscription<void> _structureSubscription;

  @override
  void initState() {
    super.initState();
    _layoutPages();
    _structureSubscription = widget.editor.structure.listen((_) => _relayout());
  }

  /// The page list changed: lay out again, keep the view where it is as far
  /// as the new size allows, and drop a stroke that was being drawn.
  void _relayout() {
    if (!mounted) return;
    _stroke = null;
    _penPointer = null;
    _erasing = false;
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
    if (_isEraser(e)) {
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
      if (_erasing) {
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
      if (_erasing) {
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
      if (_erasing) widget.editor.endGroup();
      _endPen();
    } else if (_touches.remove(e.pointer) != null) {
      _restartTouchGesture();
    }
  }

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

  @override
  bool shouldRepaint(_EditorPainter old) =>
      old.editor != editor ||
      old.boxes != boxes ||
      old.devicePixelRatio != devicePixelRatio ||
      old.background != background;
}
