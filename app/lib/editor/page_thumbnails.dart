// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../render/image_store.dart';
import '../render/page_renderer.dart';
import '../render/render_strings.dart';

/// Small pictures of the pages for the page strip and the page overview.
///
/// A picture is made the first time it is asked for, one per frame, and made
/// again a moment after the ink of its page stopped changing. Until then the
/// old picture is shown. Pages that cannot be read have none.
class PageThumbnails extends ChangeNotifier {
  PageThumbnails({
    required this.editor,
    required this.images,
    required this.strings,
    this.width = 192,
    this.settleDelay = const Duration(milliseconds: 600),
  }) {
    _subscription = editor.changes.listen(_onChange);
    _structureSubscription = editor.structure.listen((_) => _prune());
  }

  final NoteEditor editor;
  final ImageStore images;
  final RenderStrings strings;

  /// Width of a picture in physical pixels.
  final int width;
  final Duration settleDelay;

  late final StreamSubscription<EditChange> _subscription;
  late final StreamSubscription<void> _structureSubscription;
  final _thumbs = Map<EditablePage, _Thumb>.identity();
  final _wanted = Set<EditablePage>.identity();
  Timer? _settle;
  bool _scheduled = false;
  bool _disposed = false;

  int made = 0;

  /// The picture of [page], or null while there is none.
  ui.Image? imageFor(EditablePage page) {
    if (page.content == null) return null;
    final thumb = _thumbs[page];
    if (thumb == null) {
      _wanted.add(page);
      _schedule();
      return null;
    }
    if (thumb.revision != page.revision && !thumb.settling) {
      thumb.settling = true;
      _settle?.cancel();
      _settle = Timer(settleDelay, () {
        _wanted.addAll(
          _thumbs.entries.where((e) => e.value.settling).map((e) => e.key),
        );
        _schedule();
      });
    }
    return thumb.image;
  }

  void _onChange(EditChange change) {
    final page = editor.pages[change.pageIndex];
    final thumb = _thumbs[page];
    if (thumb != null) {
      thumb.settling = false;
      // A later change moves the time of the new picture back.
      _settle?.cancel();
      _settle = Timer(settleDelay, () {
        _wanted.add(page);
        _schedule();
      });
    }
  }

  void _prune() {
    final live = Set<EditablePage>.identity()..addAll(editor.pages);
    final gone = [
      for (final p in _thumbs.keys)
        if (!live.contains(p)) p,
    ];
    for (final p in gone) {
      _thumbs.remove(p)?.image.dispose();
    }
    _wanted.removeWhere((p) => !live.contains(p));
    notifyListeners();
  }

  void _schedule() {
    if (_scheduled || _wanted.isEmpty || _disposed) return;
    _scheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _makeOne())
      ..ensureVisualUpdate();
  }

  void _makeOne() {
    _scheduled = false;
    if (_disposed || _wanted.isEmpty) return;
    final page = _wanted.first;
    _wanted.remove(page);
    final content = page.content;
    if (content != null && editor.pages.any((p) => identical(p, page))) {
      final scale = width / content.width;
      final height = (content.height * scale).ceil();
      final (picture, pdfPending) = _record(page, content, scale);
      if (pdfPending) _waitingPdf.add(page);
      final image = picture.toImageSync(width, height);
      picture.dispose();
      final old = _thumbs[page];
      old?.image.dispose();
      _thumbs[page] = _Thumb(image, page.revision);
      made++;
      notifyListeners();
    }
    _schedule();
  }

  /// Records [page] drawn at [scale] pixels per coord unit. The second value
  /// is true if a PDF page under it is not drawn yet (it is asked for).
  (ui.Picture, bool) _record(
    EditablePage page,
    PageContent content,
    double scale,
  ) {
    final pdfs = [
      for (final l in page.layers)
        for (final a in l.assets)
          if (a.kind == AssetKind.pdf) a,
    ];
    var pending = false;
    if (pdfs.isNotEmpty) {
      images.requestPdfThumbnails(pdfs, page.id);
      final have = images.forThumbnails;
      pending = pdfs.any(
        (a) =>
            !have.containsKey(a.renderKey) &&
            !images.failed.contains(a.renderKey),
      );
    }
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)..scale(scale);
    paintEditablePage(
      canvas,
      page,
      images.forThumbnails,
      strings,
      pixelInCoord: 1 / scale,
      failedImages: images.failed,
    );
    return (recorder.endRecording(), pending);
  }

  /// The picture of [page] as PNG for `thumbnail.png`, its longest side
  /// [maxSide] pixels (Section 4.3). Null if the page cannot be read or a
  /// PDF page under it is not drawn yet; it is made on a later save then.
  Future<Uint8List?> renderPng(EditablePage page, {int maxSide = 256}) async {
    final content = page.content;
    if (content == null || _disposed) return null;
    final scale = maxSide / math.max(content.width, content.height);
    final w = (content.width * scale).round().clamp(1, maxSide);
    final h = (content.height * scale).round().clamp(1, maxSide);
    final (picture, pdfPending) = _record(page, content, scale);
    if (pdfPending) {
      picture.dispose();
      _waitingPdf.add(page);
      return null;
    }
    final image = picture.toImageSync(w, h);
    picture.dispose();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } finally {
      image.dispose();
    }
  }

  final _waitingPdf = Set<EditablePage>.identity();

  /// A PDF page was drawn: the pictures of the pages that were waiting for
  /// one are made again.
  void refreshPdf() {
    if (_waitingPdf.isEmpty || _disposed) return;
    final have = images.forThumbnails;
    final ready = [
      for (final p in _waitingPdf)
        if (p.layers.every(
          (l) => l.assets.every(
            (a) =>
                a.kind != AssetKind.pdf ||
                have.containsKey(a.renderKey) ||
                images.failed.contains(a.renderKey),
          ),
        ))
          p,
    ];
    if (ready.isEmpty) return;
    _waitingPdf.removeAll(ready);
    _wanted.addAll(ready);
    _schedule();
  }

  /// Forgets all pictures, for example after the images were decoded.
  void clear() {
    for (final t in _thumbs.values) {
      t.image.dispose();
    }
    _thumbs.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _settle?.cancel();
    unawaited(_subscription.cancel());
    unawaited(_structureSubscription.cancel());
    for (final t in _thumbs.values) {
      t.image.dispose();
    }
    _thumbs.clear();
    super.dispose();
  }
}

class _Thumb {
  _Thumb(this.image, this.revision);

  final ui.Image image;
  final int revision;
  bool settling = false;
}
