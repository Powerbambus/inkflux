// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../fling.dart';
import '../render/asset_renderer.dart';
import '../render/page_render_cache.dart';
import '../render/page_renderer.dart';
import '../render/units.dart';
import '../theme/page_inversion.dart';

/// Pan and zoom state: the screen position of the document origin and the
/// zoom (1 = 96 pixels per inch).
class ViewState {
  const ViewState(this.zoom, this.offset);

  final double zoom;
  final Offset offset;
}

/// A page without readable content is shown as an A4 portrait placeholder.
// SPEC-AMBIGUITY: Section 12.3.1 asks for a placeholder in place of the page
// but its size is unknown when meta.json is unreadable; A4 portrait is used.
const _placeholderWidth = 21000;
const _placeholderHeight = 29700;

const _gap = 24.0;
const _margin = 16.0;
const _maxZoom = 8.0;

/// Pages below each other with pan, pinch zoom and wheel zoom.
///
/// The mouse wheel scrolls; Ctrl and the wheel zoom around the pointer.
class DocumentViewport extends StatefulWidget {
  const DocumentViewport({
    super.key,
    required this.document,
    required this.cache,
    required this.unreadableTitle,
    required this.unreadableDetail,
    required this.onCurrentPage,
  });

  final Document document;
  final PageRenderCache cache;

  /// Texts of the placeholder of an unreadable page.
  final String Function(int pageNumber) unreadableTitle;
  final String Function(String section, String reason) unreadableDetail;

  /// Called with the 1-based number of the page in the middle of the view.
  final ValueChanged<int> onCurrentPage;

  @override
  State<DocumentViewport> createState() => _DocumentViewportState();
}

class _PageBox {
  _PageBox(this.top, this.width, this.height);

  /// In logical pixels at zoom 1, relative to the document origin.
  final double top;
  final double width;
  final double height;
}

class _DocumentViewportState extends State<DocumentViewport>
    with SingleTickerProviderStateMixin {
  late final Fling _fling = Fling(vsync: this, apply: _flingBy);
  bool _zoomed = false;

  late List<_PageBox> _boxes;
  late double _contentWidth;
  late double _contentHeight;
  final _view = ValueNotifier<ViewState>(const ViewState(1, Offset.zero));
  Size _size = Size.zero;
  bool _fitted = false;
  int _reportedPage = 0;

  double _startZoom = 1;
  Offset _startFocalWorld = Offset.zero;

  @override
  void initState() {
    super.initState();
    _layoutPages();
  }

  @override
  void didUpdateWidget(DocumentViewport old) {
    super.didUpdateWidget(old);
    if (old.document != widget.document) {
      _layoutPages();
      _fitted = false;
    }
  }

  @override
  void dispose() {
    _fling.dispose();
    _view.dispose();
    super.dispose();
  }

  void _layoutPages() {
    var y = 0.0;
    var maxW = 0.0;
    _boxes = [];
    for (final page in widget.document.pages) {
      final c = page.content;
      final w = (c?.width ?? _placeholderWidth) * logicalPxPerCoord;
      final h = (c?.height ?? _placeholderHeight) * logicalPxPerCoord;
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

  ViewState _clamp(double zoom, Offset offset) {
    final z = zoom.clamp(_minZoom, _maxZoom);
    final cw = _contentWidth * z;
    final ch = _contentHeight * z;
    final dx = cw + 2 * _margin <= _size.width
        ? (_size.width - cw) / 2
        : offset.dx.clamp(_size.width - cw - _margin, _margin);
    final dy = ch + 2 * _margin <= _size.height
        ? _margin
        : offset.dy.clamp(_size.height - ch - _margin, _margin);
    return ViewState(z, Offset(dx, dy));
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
    // At either end of the document the first or last page counts, however
    // small it is next to its neighbours.
    final topY = -v.offset.dy / v.zoom;
    final bottomY = (_size.height - v.offset.dy) / v.zoom;
    if (topY <= 0) index = 0;
    if (bottomY >= _contentHeight) index = _boxes.length - 1;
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

  /// Moves the view for the glide after a scroll; returns how far it moved.
  Offset _flingBy(Offset delta) {
    final v = _view.value;
    _set(v.zoom, v.offset + delta);
    return _view.value.offset - v.offset;
  }

  void _zoomAround(Offset focal, double factor) {
    final v = _view.value;
    final world = (focal - v.offset) / v.zoom;
    final zoom = (v.zoom * factor).clamp(_minZoom, _maxZoom);
    _set(zoom, focal - world * zoom);
  }

  void _onSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (HardwareKeyboard.instance.isControlPressed) {
      _zoomAround(event.localPosition, math.exp(-event.scrollDelta.dy / 300));
    } else {
      final v = _view.value;
      _set(v.zoom, v.offset - event.scrollDelta);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        _onSize(constraints.biggest);
        return Listener(
          onPointerSignal: _onSignal,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onScaleStart: (d) {
              _fling.stop();
              _zoomed = false;
              _startZoom = _view.value.zoom;
              _startFocalWorld =
                  (d.localFocalPoint - _view.value.offset) / _startZoom;
            },
            onScaleUpdate: (d) {
              if (d.pointerCount > 1 || (d.scale - 1).abs() > 0.01) {
                _zoomed = true;
              }
              final zoom = (_startZoom * d.scale).clamp(_minZoom, _maxZoom);
              _set(zoom, d.localFocalPoint - _startFocalWorld * zoom);
            },
            onScaleEnd: (d) {
              // A one-finger scroll glides on; a pinch does not.
              if (!_zoomed && d.pointerCount == 0) {
                _fling.start(d.velocity.pixelsPerSecond);
              }
            },
            child: ClipRect(
              child: CustomPaint(
                size: Size.infinite,
                painter: _ViewportPainter(
                  document: widget.document,
                  cache: widget.cache,
                  boxes: _boxes,
                  view: _view,
                  devicePixelRatio: dpr,
                  unreadableTitle: widget.unreadableTitle,
                  unreadableDetail: widget.unreadableDetail,
                  background: Theme.of(context).colorScheme.surfaceContainer,
                  invert: invertPagesOf(context),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ViewportPainter extends CustomPainter {
  _ViewportPainter({
    required this.document,
    required this.cache,
    required this.boxes,
    required this.view,
    required this.devicePixelRatio,
    required this.unreadableTitle,
    required this.unreadableDetail,
    required this.background,
    required this.invert,
  }) : super(repaint: Listenable.merge([view, cache]));

  final Document document;
  final PageRenderCache cache;
  final List<_PageBox> boxes;
  final ValueNotifier<ViewState> view;
  final double devicePixelRatio;
  final String Function(int) unreadableTitle;
  final String Function(String, String) unreadableDetail;
  final Color background;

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
    final worldWidth = boxes.fold<double>(0, (m, b) => math.max(m, b.width));

    for (var i = 0; i < boxes.length; i++) {
      final box = boxes[i];
      if (box.top + box.height < worldTop || box.top > worldBottom) continue;
      final left = (worldWidth - box.width) / 2;
      canvas
        ..save()
        ..translate(left, box.top);
      // A thin shadow.
      canvas.drawRect(
        Rect.fromLTWH(1, 2, box.width, box.height),
        Paint()..color = const Color(0x33000000),
      );
      canvas.scale(logicalPxPerCoord);
      final page = document.pages[i];
      final content = page.content;
      if (content != null) {
        if (invert) {
          canvas.saveLayer(
            Rect.fromLTWH(
              0,
              0,
              content.width.toDouble(),
              content.height.toDouble(),
            ),
            Paint()..colorFilter = pageInversionFilter,
          );
        }
        paintPage(
          canvas,
          content,
          cache.pictureFor(i),
          1 / (v.zoom * logicalPxPerCoord * devicePixelRatio),
        );
        if (invert) canvas.restore();
      } else {
        final state = page.state as PageUnreadable;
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
  bool shouldRepaint(_ViewportPainter old) =>
      old.document != document ||
      old.boxes != boxes ||
      old.devicePixelRatio != devicePixelRatio ||
      old.background != background ||
      old.invert != invert;
}
