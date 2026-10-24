// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:inkflux_core/inkflux_core.dart';

import 'page_renderer.dart';
import 'render_strings.dart';

/// Decodes the images of a document and keeps the recorded content of each
/// page, so that panning and zooming only replay pictures.
class PageRenderCache extends ChangeNotifier {
  PageRenderCache({
    required this.document,
    required this.strings,
    required this.onNotice,
  });

  final Document document;
  final RenderStrings strings;

  /// Called for a problem found while decoding (an image the platform
  /// decoder rejects).
  final void Function(DocumentNotice notice) onNotice;

  final _pictures = <int, ui.Picture>{};
  final _pending = <int>{};
  final _images = <String, ui.Image>{};
  final _failed = <String>{};
  bool _disposed = false;

  /// The recorded content of page [index], or null while it is prepared. The
  /// first call for a page starts the preparation.
  ui.Picture? pictureFor(int index) {
    final cached = _pictures[index];
    if (cached != null) return cached;
    if (document.pages[index].content != null && _pending.add(index)) {
      _prepare(index);
    }
    return null;
  }

  Future<void> _prepare(int index) async {
    // Never notify while the caller is painting.
    await Future<void>.value();
    final page = document.pages[index];
    final content = page.content!;
    for (final layer in content.layers) {
      for (final a in layer.assets) {
        if (a.status is AssetUsable &&
            a.kind == AssetKind.image &&
            !_images.containsKey(a.assetPath) &&
            !_failed.contains(a.assetPath)) {
          await _decode(a, page.id);
        }
      }
    }
    if (_disposed) return;
    // A failed image is drawn as a damaged-file placeholder: it is not in
    // the image map.
    _pictures[index] = recordPageContent(content, _images, strings);
    _pending.remove(index);
    notifyListeners();
  }

  Future<void> _decode(AssetElement a, String pageId) async {
    final bytes = document.assets[a.assetPath];
    try {
      final codec = await ui.instantiateImageCodec(bytes!);
      // Only the first frame is shown (spec Section 9.2.3).
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (_disposed) {
        frame.image.dispose();
        return;
      }
      _images[a.assetPath] = frame.image;
    } on Exception {
      _failed.add(a.assetPath);
      onNotice(
        CorruptAssetNotice(
          hash: a.hash,
          reason: CorruptReason.undecodable,
          pageId: pageId,
        ),
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    for (final p in _pictures.values) {
      p.dispose();
    }
    for (final i in _images.values) {
      i.dispose();
    }
    _pictures.clear();
    _images.clear();
    super.dispose();
  }
}
