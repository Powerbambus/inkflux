// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:inkflux_core/inkflux_core.dart';

/// Decodes the images of a document once and keeps them for drawing.
class ImageStore {
  ImageStore({required this.document, required this.onNotice});

  final Document document;

  /// Called for an image the platform decoder rejects.
  final void Function(DocumentNotice notice) onNotice;

  final _images = <String, ui.Image>{};
  final _added = <String, Uint8List>{};
  final _failed = <String>{};
  bool _disposed = false;

  /// The decoded images by asset path. A failed image is not in the map and
  /// is drawn as a damaged-file placeholder.
  Map<String, ui.Image> get images => _images;

  /// Decodes the usable images placed on [content] that are not decoded yet.
  Future<void> ensure(PageContent content, String pageId) async {
    for (final layer in content.layers) {
      for (final a in layer.assets) {
        if (a.status is AssetUsable &&
            a.kind == AssetKind.image &&
            !_images.containsKey(a.assetPath) &&
            !_failed.contains(a.assetPath)) {
          await _decode(a, pageId);
        }
      }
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
    final bytes = _added[a.assetPath] ?? document.assets[a.assetPath];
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

  void dispose() {
    _disposed = true;
    for (final i in _images.values) {
      i.dispose();
    }
    _images.clear();
  }
}
