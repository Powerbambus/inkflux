// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../render/background_renderer.dart';
import '../render/image_store.dart';
import '../render/ink_renderer.dart';
import '../render/page_renderer.dart';
import '../render/render_strings.dart';

/// Side of a tile in physical pixels.
const tileSize = 512;

/// Pre-rendered pieces of the committed content of the pages (background,
/// text, images and ink), so that a frame draws a few images instead of
/// thousands of strokes.
///
/// Tiles are made at a scale of a power of two pixels per coord unit (the
/// smallest one that is not below the screen scale, so tiles are never
/// enlarged), which keeps them valid while the user zooms inside one
/// bucket.
///
/// Nothing is rendered while painting. A tile that is missing is built in
/// the frame after, a few per frame:
///
/// - until then the area shows tiles of another scale if they cover it
///   (slightly blurred while zooming), or else the bare background;
/// - a tile that an edit made out of date keeps showing its old image until
///   it is rebuilt;
/// - a stroke that was only added on top is drawn over the old image at
///   once and merged into the tile later, so ending a stroke costs one
///   stroke, not a tile.
class PageTileCache extends ChangeNotifier {
  PageTileCache({
    required this.editor,
    required this.images,
    required this.strings,
    this.maxTiles = 96,
    this.buildsPerFrame = 3,
  }) {
    _subscription = editor.changes.listen(_onChange);
    // Tiles are found by page index, which changes with the page list.
    _structureSubscription = editor.structure.listen((_) => clear());
  }

  final NoteEditor editor;
  final ImageStore images;
  final RenderStrings strings;
  final int maxTiles;
  final int buildsPerFrame;

  late final StreamSubscription<EditChange> _subscription;
  late final StreamSubscription<void> _structureSubscription;
  // Insertion order is the order of use: the first entry is the oldest.
  final _tiles = <_TileKey, _Tile>{};
  final _wanted = <_TileKey>{};
  bool _buildScheduled = false;
  bool _disposed = false;

  /// Statistics for tests and measurements.
  int tilesBuilt = 0;
  int tilesPatched = 0;
  int placeholderPaints = 0;
  int standInPaints = 0;

  int get tileCount => _tiles.length;

  /// The tile scale (pixels per coord unit) used for a screen scale of
  /// [pixelsPerCoord].
  static double tileScaleFor(double pixelsPerCoord) =>
      math.pow(2, (math.log(pixelsPerCoord) / math.ln2).ceil()).toDouble();

  int _hiddenPage = -1;
  String? _hiddenText;

  /// Stops drawing the text with the id [textId] on page [pageIndex] (the
  /// editing field shows it); null shows it again.
  void hideText(int pageIndex, String? textId) {
    final oldPage = _hiddenPage;
    final oldId = _hiddenText;
    _hiddenPage = textId == null ? -1 : pageIndex;
    _hiddenText = textId;
    for (final (page, id) in [(oldPage, oldId), (pageIndex, textId)]) {
      if (page < 0 || page >= editor.pages.length || id == null) continue;
      for (final layer in editor.pages[page].layers) {
        for (final t in layer.texts) {
          if (t.id == id) _onChange(EditChange(page, t.bounds));
        }
      }
    }
  }

  void _onChange(EditChange change) {
    final area = change.region.inflate(1);
    final added = change.added;
    for (final entry in _tiles.entries) {
      final key = entry.key;
      if (key.page != change.pageIndex || !_rectOf(key).intersects(area)) {
        continue;
      }
      final tile = entry.value;
      if (added != null) {
        tile.added.add(added);
      } else {
        tile.stale = true;
        tile.added.clear();
      }
      _wanted.add(key);
    }
    _scheduleBuild();
  }

  static InkBounds _rectOf(_TileKey k) {
    final size = tileSize / k.scale;
    return InkBounds(
      k.x * size,
      k.y * size,
      (k.x + 1) * size,
      (k.y + 1) * size,
    );
  }

  /// Paints page [index] into [canvas], which is in page coordinates (coord
  /// units). [visible] is the part of the page on screen and
  /// [pixelsPerCoord] the physical pixels per coord unit.
  void paintPage(
    ui.Canvas canvas,
    int index,
    InkBounds visible,
    double pixelsPerCoord,
  ) {
    final page = editor.pages[index];
    final content = page.content;
    if (content == null) return;
    // PDF pages are drawn when they come into view.
    images.requestPdfPages([for (final l in page.layers) ...l.assets], page.id);
    final scale = tileScaleFor(pixelsPerCoord);
    final size = tileSize / scale;
    final x0 = math.max(0, (visible.left / size).floor());
    final y0 = math.max(0, (visible.top / size).floor());
    final x1 = math.min(
      (content.width / size).ceil() - 1,
      (visible.right / size).floor(),
    );
    final y1 = math.min(
      (content.height / size).ceil() - 1,
      (visible.bottom / size).floor(),
    );
    final paint = ui.Paint()..filterQuality = ui.FilterQuality.low;
    final inUse = <_TileKey>{};
    for (var ty = y0; ty <= y1; ty++) {
      for (var tx = x0; tx <= x1; tx++) {
        final key = _TileKey(index, scale, tx, ty);
        inUse.add(key);
        final dst = ui.Rect.fromLTWH(tx * size, ty * size, size, size);
        final tile = _tiles.remove(key);
        if (tile != null) {
          _tiles[key] = tile; // most recently used
          canvas.drawImageRect(tile.image, _full, dst, paint);
          if (tile.added.isNotEmpty) {
            canvas
              ..save()
              ..clipRect(dst);
            for (final ink in tile.added) {
              paintInk(canvas, ink);
            }
            canvas.restore();
          }
          if (tile.stale || tile.added.isNotEmpty) _wanted.add(key);
        } else {
          if (_drawStandIn(canvas, index, dst, scale, paint)) {
            standInPaints++;
          } else {
            placeholderPaints++;
            canvas
              ..save()
              ..clipRect(dst);
            paintBackground(
              canvas,
              content.background,
              content.width,
              content.height,
              1 / pixelsPerCoord,
            );
            canvas.restore();
          }
          _wanted.add(key);
        }
      }
    }
    _evict(keep: inUse);
    _scheduleBuild();
  }

  static final _full = ui.Rect.fromLTWH(
    0,
    0,
    tileSize.toDouble(),
    tileSize.toDouble(),
  );

  /// Draws the area [dst] from tiles of another scale, if they cover all of
  /// it. Returns false (and draws nothing) otherwise.
  bool _drawStandIn(
    ui.Canvas canvas,
    int page,
    ui.Rect dst,
    double wanted,
    ui.Paint paint,
  ) {
    final scales =
        <double>{
          for (final k in _tiles.keys)
            if (k.page == page && k.scale != wanted) k.scale,
        }.toList()..sort(
          (a, b) =>
              (math.log(a / wanted))
                  .abs()
                  .compareTo((math.log(b / wanted)).abs()),
        );
    for (final s in scales) {
      final size = tileSize / s;
      final tx0 = (dst.left / size).floor();
      final tx1 = ((dst.right - 1e-6) / size).floor();
      final ty0 = (dst.top / size).floor();
      final ty1 = ((dst.bottom - 1e-6) / size).floor();
      final parts = <(ui.Image, ui.Rect, ui.Rect)>[];
      var complete = true;
      for (var ty = ty0; ty <= ty1 && complete; ty++) {
        for (var tx = tx0; tx <= tx1; tx++) {
          final key = _TileKey(page, s, tx, ty);
          final tile = _tiles[key];
          if (tile == null) {
            complete = false;
            break;
          }
          final rect = ui.Rect.fromLTWH(tx * size, ty * size, size, size);
          final part = rect.intersect(dst);
          parts.add((
            tile.image,
            ui.Rect.fromLTRB(
              (part.left - rect.left) * s,
              (part.top - rect.top) * s,
              (part.right - rect.left) * s,
              (part.bottom - rect.top) * s,
            ),
            part,
          ));
        }
      }
      if (!complete) continue;
      for (final (image, src, to) in parts) {
        canvas.drawImageRect(image, src, to, paint);
      }
      return true;
    }
    return false;
  }

  void _evict({required Set<_TileKey> keep}) {
    if (_tiles.length <= maxTiles) return;
    final victims = <_TileKey>[];
    for (final key in _tiles.keys) {
      if (_tiles.length - victims.length <= maxTiles) break;
      if (!keep.contains(key)) victims.add(key);
    }
    for (final k in victims) {
      _tiles.remove(k)?.image.dispose();
      _wanted.remove(k);
    }
  }

  void _scheduleBuild() {
    if (_buildScheduled || _wanted.isEmpty || _disposed) return;
    _buildScheduled = true;
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _buildSome())
      ..ensureVisualUpdate();
  }

  void _buildSome() {
    _buildScheduled = false;
    if (_disposed) return;
    var built = 0;
    final done = <_TileKey>[];
    for (final key in _wanted) {
      if (built >= buildsPerFrame) break;
      done.add(key);
      if (key.page >= editor.pages.length) continue;
      final tile = _tiles[key];
      if (tile != null && !tile.stale) {
        // Only strokes to merge into the old image.
        if (tile.added.isEmpty) continue;
        final old = tile.image;
        tile.image = _renderPatch(key, old, tile.added);
        old.dispose();
        tile.added.clear();
        tilesPatched++;
      } else {
        final image = _render(key);
        if (tile == null) {
          _tiles[key] = _Tile(image);
        } else {
          tile.image.dispose();
          tile
            ..image = image
            ..stale = false
            ..added.clear();
        }
        tilesBuilt++;
      }
      built++;
    }
    _wanted.removeAll(done);
    if (built > 0) notifyListeners();
    _scheduleBuild();
  }

  ui.Canvas _tileCanvas(ui.PictureRecorder recorder, _TileKey key) {
    final canvas = ui.Canvas(recorder);
    final size = tileSize / key.scale;
    canvas
      ..scale(key.scale)
      ..translate(-key.x * size, -key.y * size);
    return canvas;
  }

  ui.Image _render(_TileKey key) {
    final recorder = ui.PictureRecorder();
    final canvas = _tileCanvas(recorder, key);
    paintEditablePage(
      canvas,
      editor.pages[key.page],
      images.images,
      strings,
      pixelInCoord: 1 / key.scale,
      region: _rectOf(key),
      hiddenTextId: key.page == _hiddenPage ? _hiddenText : null,
      failedImages: images.failed,
    );
    return _finish(recorder);
  }

  /// The old image of a tile with [added] drawn over it.
  ui.Image _renderPatch(_TileKey key, ui.Image old, List<Ink> added) {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder)
      ..drawImage(old, ui.Offset.zero, ui.Paint());
    final size = tileSize / key.scale;
    canvas
      ..scale(key.scale)
      ..translate(-key.x * size, -key.y * size);
    final page = editor.pages[key.page];
    canvas.clipRect(
      ui.Rect.fromLTWH(0, 0, page.width.toDouble(), page.height.toDouble()),
    );
    for (final ink in added) {
      paintInk(canvas, ink);
    }
    return _finish(recorder);
  }

  ui.Image _finish(ui.PictureRecorder recorder) {
    final picture = recorder.endRecording();
    final image = picture.toImageSync(tileSize, tileSize);
    picture.dispose();
    return image;
  }

  /// Drops every tile, for example after the images were decoded.
  void clear() {
    for (final t in _tiles.values) {
      t.image.dispose();
    }
    _tiles.clear();
    _wanted.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_subscription.cancel());
    unawaited(_structureSubscription.cancel());
    for (final t in _tiles.values) {
      t.image.dispose();
    }
    _tiles.clear();
    super.dispose();
  }
}

class _Tile {
  _Tile(this.image);

  ui.Image image;

  /// An edit changed something under this tile; the image is out of date.
  bool stale = false;

  /// Ink put on top since the image was made (only if not [stale]).
  final added = <Ink>[];
}

@immutable
class _TileKey {
  const _TileKey(this.page, this.scale, this.x, this.y);

  final int page;
  final double scale;
  final int x;
  final int y;

  @override
  bool operator ==(Object other) =>
      other is _TileKey &&
      other.page == page &&
      other.scale == scale &&
      other.x == x &&
      other.y == y;

  @override
  int get hashCode => Object.hash(page, scale, x, y);
}
