// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:inkflux_core/inkflux_core.dart';

import '../pdf/pdf_engine.dart';

/// Decodes the images of a document once and keeps them for drawing.
class ImageStore {
  ImageStore({
    required this.document,
    required this.onNotice,
    this.onUpdated,
    this.addedBytes,
  });

  final Document document;

  /// Called when a picture that was asked for in the background (a PDF page)
  /// is ready, so that what shows it can be drawn again.
  final void Function()? onUpdated;

  /// The content of asset files added to the note after it was opened (by
  /// archive path); asked when a file is not in [document].
  final Uint8List? Function(String path)? addedBytes;

  /// Called for an image the platform decoder rejects.
  final void Function(DocumentNotice notice) onNotice;

  final _images = <String, ui.Image>{};
  final _added = <String, Uint8List>{};
  final _failed = <String>{};
  bool _disposed = false;

  // PDF pages are drawn on demand: a few at full size, and small ones for the
  // page thumbnails.
  final _pdfs = <String, Future<PdfPages?>>{};
  final _thumbs = <String, ui.Image>{};
  final _asked = <String>{};
  final _recentPdf = <String>[];
  final _recentThumbs = <String>[];

  /// How many full-size PDF pages are kept.
  static const maxPdfPages = 10;

  /// How many small pictures of PDF pages are kept.
  static const maxPdfThumbnails = 300;

  /// The width of a small picture of a PDF page, in pixels.
  static const thumbnailWidth = 160;

  /// The decoded images by [AssetElement.renderKey]. A failed image is not in
  /// the map and is drawn as a damaged-file placeholder.
  Map<String, ui.Image> get images => _images;

  /// The keys of pictures that could not be made.
  Set<String> get failed => _failed;

  /// The pictures for the page thumbnails: small ones for PDF pages that have
  /// one, the others as they are.
  Map<String, ui.Image> get forThumbnails =>
      _thumbs.isEmpty ? _images : {..._images, ..._thumbs};

  /// Decodes the usable images placed on [content] that are not decoded yet,
  /// and with [pdf] draws the PDF pages too (for a viewer that shows one page
  /// at a time).
  Future<void> ensure(
    PageContent content,
    String pageId, {
    bool pdf = true,
  }) async {
    for (final layer in content.layers) {
      for (final a in layer.assets) {
        if (a.status is! AssetUsable) continue;
        if (a.kind == AssetKind.image &&
            !_images.containsKey(a.renderKey) &&
            !_failed.contains(a.renderKey)) {
          await _decode(a, pageId);
        } else if (pdf &&
            a.kind == AssetKind.pdf &&
            !_images.containsKey(a.renderKey) &&
            !_failed.contains(a.renderKey)) {
          await _renderPdf(a, pageId);
        }
      }
    }
  }

  /// Starts drawing the PDF pages placed on [page] that are not drawn yet,
  /// in the background; [onUpdated] is called as they arrive. Cheap to call
  /// again and again.
  void requestPdfPages(Iterable<AssetElement> assets, String pageId) {
    for (final a in assets) {
      if (a.kind != AssetKind.pdf || a.status is! AssetUsable) continue;
      final key = a.renderKey;
      if (_images.containsKey(key) || _failed.contains(key)) {
        _touch(_recentPdf, key);
        continue;
      }
      if (!_asked.add(key)) continue;
      unawaited(
        _renderPdf(a, pageId).whenComplete(() {
          _asked.remove(key);
          if (!_disposed) onUpdated?.call();
        }),
      );
    }
  }

  /// Like [requestPdfPages], for the small pictures of the thumbnails.
  void requestPdfThumbnails(Iterable<AssetElement> assets, String pageId) {
    for (final a in assets) {
      if (a.kind != AssetKind.pdf || a.status is! AssetUsable) continue;
      final key = a.renderKey;
      if (_thumbs.containsKey(key) || _failed.contains(key)) continue;
      if (!_asked.add('thumb:$key')) continue;
      unawaited(
        _renderPdfThumbnail(a, pageId).whenComplete(() {
          _asked.remove('thumb:$key');
          if (!_disposed) onUpdated?.call();
        }),
      );
    }
  }

  void _touch(List<String> recent, String key) {
    recent
      ..remove(key)
      ..add(key);
  }

  Uint8List? _bytesOf(String path) =>
      _added[path] ?? document.assets[path] ?? addedBytes?.call(path);

  Future<PdfPages?> _pdfOf(String path) => _pdfs.putIfAbsent(path, () async {
    final bytes = _bytesOf(path);
    return bytes == null ? null : PdfPages.open(bytes);
  });

  /// The size in pixels of a PDF page for a placement [a]: about 200 dpi,
  /// between 400 and 2400 pixels wide (the page fills the placement, so its
  /// proportions are the placement's, Section 9.4.3).
  static ({int width, int height}) pdfPixelSize(AssetElement a, int width) {
    final w = width.clamp(1, 4096);
    final h = (w * a.height / a.width).round().clamp(1, 8192);
    return (width: w, height: h);
  }

  Future<void> _renderPdf(AssetElement a, String pageId) async {
    final key = a.renderKey;
    final doc = await _pdfOf(a.assetPath);
    if (_disposed) return;
    final px = pdfPixelSize(
      a,
      (a.width / 100 / 25.4 * 200).round().clamp(400, 2400),
    );
    final image = doc == null
        ? null
        : await doc.render(a.pdfPage ?? 1, px.width, px.height);
    if (_disposed) {
      image?.dispose();
      return;
    }
    if (image == null) {
      _failed.add(key);
      onNotice(
        CorruptAssetNotice(
          hash: a.hash,
          reason: CorruptReason.undecodable,
          pageId: pageId,
        ),
      );
      return;
    }
    _images[key] = image;
    _touch(_recentPdf, key);
    while (_recentPdf.length > maxPdfPages) {
      _images.remove(_recentPdf.removeAt(0))?.dispose();
    }
  }

  Future<void> _renderPdfThumbnail(AssetElement a, String pageId) async {
    final key = a.renderKey;
    final doc = await _pdfOf(a.assetPath);
    if (_disposed || doc == null) return;
    final px = pdfPixelSize(a, thumbnailWidth);
    final image = await doc.render(a.pdfPage ?? 1, px.width, px.height);
    if (_disposed) {
      image?.dispose();
      return;
    }
    if (image == null) return;
    _thumbs[key] = image;
    _touch(_recentThumbs, key);
    while (_recentThumbs.length > maxPdfThumbnails) {
      _thumbs.remove(_recentThumbs.removeAt(0))?.dispose();
    }
  }

  /// Decodes an image that was added to the note after it was opened
  /// ([path] is `assets/<hash>.<ext>`). Returns false if the engine cannot
  /// decode it.
  Future<bool> addImage(String path, Uint8List bytes) async {
    if (_images.containsKey(path)) return true;
    _added[path] = bytes;
    _failed.remove(path);
    try {
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (_disposed) {
        frame.image.dispose();
        return false;
      }
      _images[path] = frame.image;
      return true;
    } on Exception {
      _failed.add(path);
      return false;
    }
  }

  Future<void> _decode(AssetElement a, String pageId) async {
    final bytes = _bytesOf(a.assetPath);
    try {
      final codec = await ui.instantiateImageCodec(bytes!);
      // Only the first frame is shown (spec Section 9.2.3).
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (_disposed) {
        frame.image.dispose();
        return;
      }
      _images[a.renderKey] = frame.image;
    } on Exception {
      _failed.add(a.renderKey);
      onNotice(
        CorruptAssetNotice(
          hash: a.hash,
          reason: CorruptReason.undecodable,
          pageId: pageId,
        ),
      );
    }
  }

  void dispose() {
    _disposed = true;
    for (final i in _images.values) {
      i.dispose();
    }
    _images.clear();
    for (final i in _thumbs.values) {
      i.dispose();
    }
    _thumbs.clear();
    for (final doc in _pdfs.values) {
      unawaited(doc.then((d) => d?.dispose()));
    }
    _pdfs.clear();
  }
}
