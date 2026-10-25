// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart' show Matrix4;
import 'package:inkflux_core/inkflux_core.dart';
import 'package:pdf/pdf.dart' as pdf;

import '../pdf/pdf_engine.dart';
import '../render/asset_renderer.dart';
import '../render/ink_renderer.dart';
import '../render/render_strings.dart';
import '../render/text_renderer.dart';

/// Points per coord unit: a coord unit is 1/100 mm and a point 1/72 inch.
const _pointsPerCoord = 72 / 2540;

/// Resolution of the pictures that stand in for things a PDF cannot hold as
/// vectors (text, placeholders), in dots per inch.
const _rasterDpi = 300.0;

/// Resolution of the pictures of imported PDF pages, in dots per inch.
const _pdfPageDpi = 200.0;

/// The longest side of any picture made for the export, in pixels.
const _maxPictureSide = 4096;

/// A4 in coord units, the size of the stand-in for an unreadable page.
const _fallbackWidth = 21000;
const _fallbackHeight = 29700;

/// Called after each page with the number of pages done and the total.
typedef PdfExportProgress = void Function(int done, int total);

/// Writes every page of [doc] as a page of a PDF file and returns its bytes.
///
/// Ink, shapes, backgrounds and image placements are written as vector
/// graphics and embedded images; the highlighter keeps its multiply blending.
/// What a PDF cannot hold without font files is drawn as a picture: typed
/// text (the app lays it out with the fonts of the system and has no access
/// to their files), the placeholders of damaged assets, and the stand-in for
/// a page that could not be read. Pages of an imported PDF are drawn by the
/// PDF engine and embedded as pictures.
///
/// Pages are written one after the other and the event loop gets a turn
/// between them. [unreadablePageTitle] heads the stand-in for a page that
/// could not be read. Without [includePaper] the pages have no paper color
/// and no pattern.
Future<Uint8List> exportDocumentAsPdf(
  Document doc, {
  required RenderStrings strings,
  required String unreadablePageTitle,
  PdfExportProgress? onProgress,
  bool includePaper = true,
}) async {
  // PDF 1.4 is the first version with transparency and blend modes; it also
  // keeps the objects out of compressed object streams, which makes the file
  // readable by every viewer and checkable in tests.
  final out = pdf.PdfDocument(version: pdf.PdfVersion.pdf_1_4);
  // The info object registers itself with the document.
  pdf.PdfInfo(out, title: doc.title, creator: 'InkFlux', producer: 'InkFlux');
  final writer = _PageWriter(out, doc, strings, includePaper: includePaper);
  try {
    for (var i = 0; i < doc.pages.length; i++) {
      final page = doc.pages[i];
      switch (page.state) {
        case PageLoaded(:final content):
          await writer.write(content);
        case PageUnreadable(:final section, :final reason):
          await writer.writeUnreadable(
            unreadablePageTitle,
            'Section $section: $reason',
          );
      }
      onProgress?.call(i + 1, doc.pages.length);
      // Let the UI draw between pages.
      await Future<void>.delayed(Duration.zero);
    }
  } finally {
    await writer.dispose();
  }
  return out.save();
}

class _PageWriter {
  _PageWriter(
    this._out,
    this._doc,
    this._strings, {
    required this.includePaper,
  });

  final bool includePaper;

  final pdf.PdfDocument _out;
  final Document _doc;
  final RenderStrings _strings;

  final _images = <String, pdf.PdfImage?>{};
  final _pdfs = <String, PdfPages?>{};

  late pdf.PdfGraphics _g;

  Future<void> dispose() async {
    for (final p in _pdfs.values) {
      await p?.dispose();
    }
  }

  Future<void> write(PageContent content) async {
    _begin(content.width, content.height);
    _background(content);
    for (final layer in content.layers) {
      for (final a in layer.assets) {
        await _asset(a);
      }
      for (final t in layer.texts) {
        await _text(t);
      }
      for (final ink in layer.ink) {
        _ink(ink);
      }
    }
  }

  Future<void> writeUnreadable(String title, String detail) async {
    _begin(_fallbackWidth, _fallbackHeight);
    final rect = ui.Rect.fromLTWH(
      0,
      0,
      _fallbackWidth.toDouble(),
      _fallbackHeight.toDouble(),
    );
    final image = await _raster(
      rect,
      (canvas) => paintUnreadablePage(canvas, rect.size, title, detail),
    );
    if (image != null) _drawImage(image, rect);
  }

  /// Starts a page of the given size and makes its drawing space the page
  /// space of the file: coord units, y pointing down.
  void _begin(int width, int height) {
    final page = pdf.PdfPage(
      _out,
      pageFormat: pdf.PdfPageFormat(
        width * _pointsPerCoord,
        height * _pointsPerCoord,
      ),
    );
    _g = page.getGraphics();
    const s = _pointsPerCoord;
    _g.setTransform(
      Matrix4(s, 0, 0, 0, 0, -s, 0, 0, 0, 0, 1, 0, 0, height * s, 0, 1),
    );
  }

  // Colours and states ------------------------------------------------------

  static pdf.PdfColor _color(InkColor c) =>
      pdf.PdfColor(c.red / 255, c.green / 255, c.blue / 255);

  /// Sets fill and stroke colour and opacity. The blend mode is always set,
  /// so that nothing is inherited from an earlier call.
  void _paint(InkColor c, {double opacity = 1, bool multiply = false}) {
    _g
      ..setFillColor(_color(c))
      ..setStrokeColor(_color(c))
      ..setGraphicState(
        pdf.PdfGraphicState(
          opacity: (c.alpha / 255 * opacity).clamp(0.0, 1.0),
          blendMode: multiply
              ? pdf.PdfBlendMode.multiply
              : pdf.PdfBlendMode.normal,
        ),
      );
  }

  void _lineStyle(double width, {pdf.PdfLineCap cap = pdf.PdfLineCap.round}) {
    _g
      ..setLineWidth(width)
      ..setLineCap(cap)
      ..setLineJoin(pdf.PdfLineJoin.round);
  }

  void _polyline(List<StrokePoint> pts) {
    _g.moveTo(pts.first.x.toDouble(), pts.first.y.toDouble());
    for (final p in pts.skip(1)) {
      _g.lineTo(p.x.toDouble(), p.y.toDouble());
    }
  }

  void _circle(double x, double y, double r) => _g.drawEllipse(x, y, r, r);

  // Background (spec Section 6.3.2) -----------------------------------------

  void _background(PageContent page) {
    if (!includePaper) return;
    final bg = page.background;
    final w = page.width.toDouble();
    final h = page.height.toDouble();
    // White first, so that a translucent surface and the highlighter's
    // multiply blending have the same backdrop as on the screen.
    _g
      ..saveContext()
      ..setFillColor(pdf.PdfColors.white)
      ..drawRect(0, 0, w, h)
      ..fillPath();
    _paint(bg.surfaceColor);
    _g
      ..drawRect(0, 0, w, h)
      ..fillPath()
      ..restoreContext();

    final fg = bg.patternColor;
    final spacing = bg.spacing;
    if (bg.kind == BackgroundKind.blank || fg == null || spacing == null) {
      return;
    }
    // One physical pixel at the resolution of the stand-in pictures.
    const pixel = 2540 / _rasterDpi;
    if (spacing < pixel) return;
    final top = bg.topMargin.toDouble();
    final step = spacing.toDouble();

    _g.saveContext();
    switch (bg.kind) {
      case BackgroundKind.ruled || BackgroundKind.grid:
        final lineWidth = (bg.lineWidth ?? 0) > 0
            ? bg.lineWidth!.toDouble()
            : pixel;
        _paint(fg, opacity: 0.2);
        _lineStyle(math.max(lineWidth, pixel), cap: pdf.PdfLineCap.butt);
        for (var k = 1; k * spacing <= page.height; k++) {
          final y = k * step;
          if (y < top) continue;
          _g
            ..moveTo(0, y)
            ..lineTo(w, y);
        }
        if (bg.kind == BackgroundKind.grid) {
          for (var k = 1; k * spacing <= page.width; k++) {
            final x = k * step;
            _g
              ..moveTo(x, top)
              ..lineTo(x, h);
          }
        }
        _g.strokePath();
      case BackgroundKind.dotted:
        final diameter = math.max(step * 0.2, pixel);
        _paint(fg, opacity: 0.25);
        _lineStyle(diameter);
        // A dot is a very short line with round ends; a zero-length one is
        // not drawn by every viewer.
        for (var j = 1; j * spacing <= page.height; j++) {
          final y = j * step;
          if (y < top) continue;
          for (var k = 1; k * spacing <= page.width; k++) {
            _g
              ..moveTo(k * step, y)
              ..lineTo(k * step + 0.01, y);
          }
        }
        _g.strokePath();
      case BackgroundKind.blank:
        break;
    }
    _g.restoreContext();
  }

  // Ink (spec Sections 7.7 to 7.9) ------------------------------------------

  void _ink(Ink ink) {
    _g.saveContext();
    switch (ink) {
      case Stroke():
        _stroke(ink);
      case ShapeElement():
        _shape(ink);
    }
    _g.restoreContext();
  }

  void _stroke(Stroke s) {
    final pts = s.points;
    if (pts.isEmpty) return;
    final base = s.baseWidth.toDouble();

    if (pts.length == 1) {
      _paint(
        s.color,
        opacity: dotOpacity(s),
        multiply: s.tool == PenTool.highlighter,
      );
      _circle(pts.first.x.toDouble(), pts.first.y.toDouble(), base / 2);
      _g.fillPath();
      return;
    }

    switch (s.tool) {
      case PenTool.highlighter:
        _paint(s.color, multiply: true);
        _lineStyle(base);
        _polyline(pts);
        _g.strokePath();
      case PenTool.pencil:
        _pencil(s);
      case PenTool.ballpoint || PenTool.fountain:
        _variableWidth(s);
    }
  }

  void _pencil(Stroke s) {
    final pts = s.points;
    final base = s.baseWidth.toDouble();
    final levels = pencilLevels(s);
    var start = 0;
    for (var i = 1; i <= levels.length; i++) {
      if (i < levels.length && levels[i] == levels[start]) continue;
      _paint(s.color, opacity: levels[start]);
      _lineStyle(base, cap: pdf.PdfLineCap.butt);
      _polyline(pts.sublist(start, i + 1));
      _g.strokePath();
      start = i;
    }
    for (final (i, p) in [(0, pts.first), (levels.length - 1, pts.last)]) {
      _paint(s.color, opacity: levels[i]);
      _circle(p.x.toDouble(), p.y.toDouble(), base / 2);
      _g.fillPath();
    }
  }

  void _variableWidth(Stroke s) {
    final pts = s.points;
    final widths = sampleWidths(s);
    _paint(s.color);

    if (widths.every((w) => (w - widths.first).abs() < 1e-9)) {
      _lineStyle(widths.first);
      _polyline(pts);
      _g.strokePath();
      return;
    }

    // A circle per sample and the hull between neighbours, filled as one path
    // with the non-zero rule, as the screen does.
    ui.Offset at(int i) => ui.Offset(pts[i].x.toDouble(), pts[i].y.toDouble());
    for (var i = 0; i < pts.length; i++) {
      final r = widths[i] / 2;
      if (r <= 0) continue;
      _circle(pts[i].x.toDouble(), pts[i].y.toDouble(), r);
    }
    for (var i = 0; i < pts.length - 1; i++) {
      final quad = hullQuad(at(i), widths[i] / 2, at(i + 1), widths[i + 1] / 2);
      if (quad == null) continue;
      _g
        ..moveTo(quad[0].dx, quad[0].dy)
        ..lineTo(quad[1].dx, quad[1].dy)
        ..lineTo(quad[2].dx, quad[2].dy)
        ..lineTo(quad[3].dx, quad[3].dy)
        ..closePath();
    }
    _g.fillPath();
  }

  void _shape(ShapeElement s) {
    final multiply = s.tool == PenTool.highlighter;
    final width = s.baseWidth.toDouble();
    _paint(s.color, multiply: multiply);
    _lineStyle(width);

    // Rotation is clockwise on screen, in hundredths of a degree.
    Matrix4 placed(int cx, int cy, int rotation) => Matrix4.identity()
      ..translateByDouble(cx.toDouble(), cy.toDouble(), 0, 1)
      ..rotateZ(rotation / 100 * math.pi / 180);

    switch (s.geometry) {
      case EllipseGeometry(
        :final cx,
        :final cy,
        :final rx,
        :final ry,
        :final rotation,
      ):
        _g
          ..setTransform(placed(cx, cy, rotation))
          ..drawEllipse(0, 0, rx.toDouble(), ry.toDouble())
          ..strokePath();
      case RectangleGeometry(
        :final cx,
        :final cy,
        width: final w,
        height: final h,
        :final rotation,
      ):
        _g
          ..setTransform(placed(cx, cy, rotation))
          ..drawRect(-w / 2, -h / 2, w.toDouble(), h.toDouble())
          ..strokePath();
      case LineGeometry(:final x1, :final y1, :final x2, :final y2):
        if (x1 == x2 && y1 == y2) {
          // Section 7.9.5: identical end points give a filled circle.
          _circle(x1.toDouble(), y1.toDouble(), width / 2);
          _g.fillPath();
        } else {
          _g
            ..moveTo(x1.toDouble(), y1.toDouble())
            ..lineTo(x2.toDouble(), y2.toDouble())
            ..strokePath();
        }
      case TriangleGeometry(
        :final x1,
        :final y1,
        :final x2,
        :final y2,
        :final x3,
        :final y3,
      ):
        _g
          ..moveTo(x1.toDouble(), y1.toDouble())
          ..lineTo(x2.toDouble(), y2.toDouble())
          ..lineTo(x3.toDouble(), y3.toDouble())
          ..closePath()
          ..strokePath();
    }
  }

  // Text --------------------------------------------------------------------

  Future<void> _text(TextElement t) async {
    if (t.content.isEmpty || t.width <= 0 || t.height <= 0) return;
    final rect = ui.Rect.fromLTWH(
      t.x.toDouble(),
      t.y.toDouble(),
      t.width.toDouble(),
      t.height.toDouble(),
    );
    final image = await _raster(rect, (canvas) => paintText(canvas, t));
    if (image != null) _drawImage(image, rect);
  }

  // Assets (spec Section 9.4) -----------------------------------------------

  Future<void> _asset(AssetElement a) async {
    final dst = ui.Rect.fromLTWH(
      a.x.toDouble(),
      a.y.toDouble(),
      a.width.toDouble(),
      a.height.toDouble(),
    );
    if (dst.isEmpty) return;
    var failed = false;
    if (a.status is AssetUsable) {
      switch (a.kind) {
        case AssetKind.image:
          final image = _embeddedImage(a);
          if (image != null) {
            _drawPlacedImage(a, image, dst);
            return;
          }
        case AssetKind.pdf:
          final image = await _pdfPage(a);
          if (image != null) {
            _drawImage(image, dst);
            return;
          }
          failed = true;
        case AssetKind.unsupported:
          break;
      }
    }
    // Missing, damaged or unsupported: the placeholder of the screen.
    final placeholder = await _raster(
      dst,
      (canvas) => paintAsset(canvas, a, null, _strings, failed: failed),
    );
    if (placeholder != null) _drawImage(placeholder, dst);
  }

  /// The embedded picture of an image asset, null if it cannot be read.
  pdf.PdfImage? _embeddedImage(AssetElement a) {
    return _images.putIfAbsent(a.renderKey, () {
      final bytes = _doc.assets[a.assetPath];
      if (bytes == null) return null;
      try {
        // Section 9.2.3: the orientation of the file is not applied, so a JPEG
        // is embedded as it is.
        if (bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
          return pdf.PdfImage.jpeg(
            _out,
            image: bytes,
            orientation: pdf.PdfImageOrientation.topLeft,
          );
        }
        return pdf.PdfImage.file(_out, bytes: bytes);
      } on Object {
        return null;
      }
    });
  }

  /// Draws an image so that its crop region fills [dst] (Section 9.4.3).
  void _drawPlacedImage(AssetElement a, pdf.PdfImage image, ui.Rect dst) {
    final crop = a.crop;
    if (crop == null || crop.width <= 0 || crop.height <= 0) {
      _drawImage(image, dst);
      return;
    }
    final sx = dst.width / crop.width;
    final sy = dst.height / crop.height;
    final full = ui.Rect.fromLTWH(
      dst.left - crop.x * sx,
      dst.top - crop.y * sy,
      image.width * sx,
      image.height * sy,
    );
    _g
      ..saveContext()
      ..drawRect(dst.left, dst.top, dst.width, dst.height)
      ..clipPath();
    _drawImage(image, full);
    _g.restoreContext();
  }

  /// Draws [image] filling [dst], upright in the page space (y down).
  void _drawImage(pdf.PdfImage image, ui.Rect dst) {
    _g
      ..saveContext()
      ..setTransform(
        Matrix4.identity()
          ..translateByDouble(dst.left, dst.bottom, 0, 1)
          ..scaleByDouble(1, -1, 1, 1),
      )
      ..drawImage(image, 0, 0, dst.width, dst.height)
      ..restoreContext();
  }

  /// The picture of a page of an imported PDF, drawn by the PDF engine.
  Future<pdf.PdfImage?> _pdfPage(AssetElement a) async {
    final key = a.renderKey;
    if (_images.containsKey(key)) return _images[key];
    final bytes = _doc.assets[a.assetPath];
    PdfPages? pages;
    if (bytes != null) {
      pages = _pdfs.containsKey(a.assetPath)
          ? _pdfs[a.assetPath]
          : _pdfs[a.assetPath] = await PdfPages.open(bytes);
    }
    pdf.PdfImage? result;
    if (pages != null) {
      final (w, h) = _pixels(
        a.width.toDouble(),
        a.height.toDouble(),
        _pdfPageDpi,
      );
      final image = await pages.render(a.pdfPage ?? 1, w, h);
      if (image != null) {
        try {
          result = await _opaqueImage(image);
        } finally {
          image.dispose();
        }
      }
    }
    return _images[key] = result;
  }

  // Pictures ----------------------------------------------------------------

  /// Pixel size for [width] by [height] coord units at [dpi], with the longest
  /// side limited.
  (int, int) _pixels(double width, double height, double dpi) {
    var scale = dpi / 2540;
    final longest = math.max(width, height) * scale;
    if (longest > _maxPictureSide) scale *= _maxPictureSide / longest;
    return (
      math.max(1, (width * scale).round()),
      math.max(1, (height * scale).round()),
    );
  }

  /// Draws what [paint] draws in page coordinates inside [region] into a
  /// picture with transparent background, for embedding.
  Future<pdf.PdfImage?> _raster(
    ui.Rect region,
    void Function(ui.Canvas canvas) paint,
  ) async {
    final (w, h) = _pixels(region.width, region.height, _rasterDpi);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..scale(w / region.width, h / region.height)
      ..translate(-region.left, -region.top);
    paint(canvas);
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(w, h);
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (data == null) return null;
      return pdf.PdfImage(
        _out,
        image: data.buffer.asUint8List(),
        width: w,
        height: h,
      );
    } on Object {
      return null;
    } finally {
      image?.dispose();
      picture.dispose();
    }
  }

  /// An opaque picture (RGB, no alpha channel) of [image].
  Future<pdf.PdfImage?> _opaqueImage(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return null;
    final rgba = data.buffer.asUint8List();
    final pixels = image.width * image.height;
    final rgb = Uint8List(pixels * 3);
    for (var i = 0; i < pixels; i++) {
      rgb[i * 3] = rgba[i * 4];
      rgb[i * 3 + 1] = rgba[i * 4 + 1];
      rgb[i * 3 + 2] = rgba[i * 4 + 2];
    }
    return pdf.PdfImage(
      _out,
      image: rgb,
      width: image.width,
      height: image.height,
      alpha: false,
    );
  }
}
