// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../render/font_resolver.dart';
import '../render/image_store.dart';
import '../render/render_strings.dart';
import 'page_thumbnails.dart';
import 'tile_cache.dart';

/// What the editor draws with: the decoded pictures, the pre-rendered tiles of
/// the pages and the page thumbnails. The large part of the memory of an open
/// note.
///
/// A tab can keep these alive while its screen is gone, so that showing the
/// tab again needs no decoding and no rendering. Whoever creates them
/// disposes them.
class EditorRenderResources {
  EditorRenderResources({
    required this.editor,
    required this.document,
    required this.strings,
  }) : notices = [
         ...document.notices,
         ...FontResolver().substitutionNotices(document),
       ] {
    images = ImageStore(
      document: document,
      addedBytes: editor.assetBytes,
      // A PDF page was drawn in the background.
      onUpdated: () {
        if (_disposed) return;
        tiles.clear();
        thumbnails.refreshPdf();
      },
      onNotice: (n) {
        if (_disposed) return;
        notices.add(n);
        onNoticesChanged?.call();
      },
    );
    tiles = PageTileCache(editor: editor, images: images, strings: strings);
    thumbnails = PageThumbnails(
      editor: editor,
      images: images,
      strings: tiles.strings,
    );
    unawaited(_decodeImages());
  }

  final NoteEditor editor;
  final Document document;
  final RenderStrings strings;

  late final ImageStore images;
  late final PageTileCache tiles;
  late final PageThumbnails thumbnails;

  /// What the note's display could not do (a font that was replaced, a picture
  /// that could not be decoded).
  final List<DocumentNotice> notices;

  /// Set by the screen that shows the notices; told when one was added.
  VoidCallback? onNoticesChanged;

  bool _disposed = false;

  Future<void> _decodeImages() async {
    for (final page in editor.pages) {
      final content = page.content;
      // PDF pages are drawn when they come into view.
      if (content != null) await images.ensure(content, page.id, pdf: false);
    }
    if (!_disposed) {
      tiles.clear();
      thumbnails.clear();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    thumbnails.dispose();
    tiles.dispose();
    images.dispose();
  }
}
