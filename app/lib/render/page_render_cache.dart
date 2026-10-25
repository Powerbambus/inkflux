// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:inkflux_core/inkflux_core.dart';

import 'image_store.dart';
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

  late final _store = ImageStore(document: document, onNotice: onNotice);
  final _pictures = <int, ui.Picture>{};
  final _pending = <int>{};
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
    await _store.ensure(content, page.id);
    if (_disposed) return;
    // A failed image is drawn as a damaged-file placeholder: it is not in
    // the image map.
    _pictures[index] = recordPageContent(
      content,
      _store.images,
      strings,
      failedImages: _store.failed,
    );
    _pending.remove(index);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final p in _pictures.values) {
      p.dispose();
    }
    _store.dispose();
    _pictures.clear();
    super.dispose();
  }
}
