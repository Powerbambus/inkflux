// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/tile_cache.dart';
import 'package:inkflux/render/image_store.dart';
import 'package:inkflux/render/page_renderer.dart';
import 'package:inkflux/render/render_strings.dart';
import 'package:inkflux_core/inkflux_core.dart';

Uint8List corpus(String name) =>
    File('../testdata/onf/$name').readAsBytesSync();

const strings = RenderStrings(
  missingAsset: 'missing',
  unsupportedAsset: 'unsupported',
  corruptAsset: 'corrupt',
  pdfNotSupported: 'pdf',
);

/// The scale of the test renderings: physical pixels per coord unit.
const scale = 0.04;

Stroke stroke(int id, int x, int y) => Stroke(
  id: id,
  tool: PenTool.ballpoint,
  sourceToolType: 0,
  color: InkColor.black,
  baseWidth: 300,
  points: [
    StrokePoint(x: x, y: y, pressure: 255, timestamp: 0),
    StrokePoint(x: x + 3000, y: y + 1500, pressure: 255, timestamp: 8),
  ],
);

class Setup {
  Setup(String file, {int maxTiles = 96}) {
    final bytes = corpus(file);
    final doc = (loadDocument(bytes) as LoadedDocument).document;
    editor = NoteEditor(doc, bytes);
    images = ImageStore(document: doc, onNotice: (_) {});
    cache = PageTileCache(
      editor: editor,
      images: images,
      strings: strings,
      maxTiles: maxTiles,
    );
  }

  late final NoteEditor editor;
  late final ImageStore images;
  late final PageTileCache cache;

  PageContent get content => editor.pages[0].content!;

  InkBounds get all =>
      InkBounds(0, 0, content.width.toDouble(), content.height.toDouble());

  /// The page drawn through the tile cache.
  Future<ui.Image> viaTiles() {
    final r = ui.PictureRecorder();
    final c = ui.Canvas(r)..scale(scale);
    cache.paintPage(c, 0, all, scale);
    return r.endRecording().toImage(
      (content.width * scale).ceil(),
      (content.height * scale).ceil(),
    );
  }

  /// The page drawn directly, without tiles.
  Future<ui.Image> direct() {
    final r = ui.PictureRecorder();
    final c = ui.Canvas(r)..scale(scale);
    paintEditablePage(
      c,
      editor.pages[0],
      images.images,
      strings,
      pixelInCoord: 1 / scale,
    );
    return r.endRecording().toImage(
      (content.width * scale).ceil(),
      (content.height * scale).ceil(),
    );
  }

  void dispose() {
    cache.dispose();
    images.dispose();
    editor.dispose();
  }
}

Future<double> meanDifference(ui.Image a, ui.Image b) async {
  final da = (await a.toByteData())!.buffer.asUint8List();
  final db = (await b.toByteData())!.buffer.asUint8List();
  expect(da.length, db.length);
  var sum = 0;
  for (var i = 0; i < da.length; i++) {
    sum += (da[i] - db[i]).abs();
  }
  return sum / da.length;
}

/// Paints and lets frames pass until all tiles of the page are built (a
/// frame builds a few of them at most).
Future<void> settle(WidgetTester tester, Setup s) async {
  for (var i = 0; i < 20; i++) {
    final before = s.cache.tilesBuilt;
    await tester.runAsync(s.viaTiles);
    await tester.pump();
    if (s.cache.tilesBuilt == before) return;
  }
  fail('tiles do not settle');
}

void main() {
  testWidgets('tiles show the same page as direct painting', (tester) async {
    final s = Setup('synthetic-tools.onf');
    addTearDown(s.dispose);
    await tester.runAsync(() async {
      await s.images.ensure(s.content, s.editor.pages[0].id);
    });
    await settle(tester, s);
    expect(s.cache.tilesBuilt, greaterThan(0));
    final built = s.cache.tilesBuilt;
    final tiled = await tester.runAsync(s.viaTiles);
    final direct = await tester.runAsync(s.direct);
    // Tiles are drawn with a little smoothing: not identical, but close.
    expect(
      await tester.runAsync(() => meanDifference(tiled!, direct!)),
      lessThan(2),
    );
    expect(s.cache.tilesBuilt, built, reason: 'nothing is rebuilt');
  });

  testWidgets('a new stroke is merged into the tiles it touches', (
    tester,
  ) async {
    final s = Setup('synthetic-minimal.onf');
    addTearDown(s.dispose);
    await settle(tester, s);
    final count = s.cache.tileCount;
    final built = s.cache.tilesBuilt;
    expect(count, greaterThan(3));
    s.editor.addInk(0, stroke(1, 500, 500));
    // Nothing is thrown away, and the stroke shows at once.
    expect(s.cache.tileCount, count);
    final at = await tester.runAsync(s.viaTiles);
    final direct = await tester.runAsync(s.direct);
    expect(
      await tester.runAsync(() => meanDifference(at!, direct!)),
      lessThan(2),
    );
    // Later it is part of the tile images; no tile was rendered again.
    await settle(tester, s);
    expect(s.cache.tilesPatched, greaterThan(0));
    expect(s.cache.tilesBuilt, built);
    final merged = await tester.runAsync(s.viaTiles);
    expect(
      await tester.runAsync(() => meanDifference(merged!, direct!)),
      lessThan(2),
    );
  });

  testWidgets('erasing re-renders the tiles under the stroke only', (
    tester,
  ) async {
    final s = Setup('synthetic-minimal.onf');
    addTearDown(s.dispose);
    final ink = stroke(1, 500, 500);
    s.editor.addInk(0, ink);
    await settle(tester, s);
    final built = s.cache.tilesBuilt;
    s.editor.eraseInk(0, [ink]);
    // The old image stays until the new one is made.
    await settle(tester, s);
    expect(s.cache.tilesBuilt, greaterThan(built));
    expect(s.cache.tilesBuilt - built, lessThan(s.cache.tileCount));
    final tiled = await tester.runAsync(s.viaTiles);
    final direct = await tester.runAsync(s.direct);
    expect(
      await tester.runAsync(() => meanDifference(tiled!, direct!)),
      lessThan(2),
    );
  });

  testWidgets('the first painting shows the bare page and builds the tiles', (
    tester,
  ) async {
    final s = Setup('synthetic-tools.onf');
    addTearDown(s.dispose);
    await tester.runAsync(s.viaTiles);
    expect(s.cache.placeholderPaints, greaterThan(0));
    expect(s.cache.tileCount, 0, reason: 'nothing is rendered while painting');
    await settle(tester, s);
    expect(s.cache.tileCount, greaterThan(0));
  });

  testWidgets('tiles of another scale stand in while the new ones are built', (
    tester,
  ) async {
    final s = Setup('synthetic-tools.onf');
    addTearDown(s.dispose);
    await settle(tester, s);
    final bare = s.cache.placeholderPaints;
    final r = ui.PictureRecorder();
    final c = ui.Canvas(r)..scale(scale * 2);
    s.cache.paintPage(c, 0, s.all, scale * 2);
    expect(s.cache.standInPaints, greaterThan(0));
    expect(s.cache.placeholderPaints, bare);
  });

  testWidgets('undo and redo also update the tiles', (tester) async {
    final s = Setup('synthetic-minimal.onf');
    addTearDown(s.dispose);
    s.editor.addInk(0, stroke(1, 500, 500));
    await settle(tester, s);
    s.editor.undo();
    await settle(tester, s);
    final tiled = await tester.runAsync(s.viaTiles);
    final blank = await tester.runAsync(s.direct);
    expect(
      await tester.runAsync(() => meanDifference(tiled!, blank!)),
      lessThan(2),
    );
    s.editor.redo();
    await settle(tester, s);
    final again = await tester.runAsync(s.viaTiles);
    final withStroke = await tester.runAsync(s.direct);
    expect(
      await tester.runAsync(() => meanDifference(again!, withStroke!)),
      lessThan(2),
    );
    expect(
      await tester.runAsync(() => meanDifference(again!, blank!)),
      greaterThan(0),
    );
  });

  testWidgets('the cache keeps at most maxTiles tiles', (tester) async {
    final s = Setup('synthetic-minimal.onf', maxTiles: 2);
    addTearDown(s.dispose);
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(s.viaTiles);
      await tester.pump();
    }
    // The visible tiles are never evicted while they are in use, so the
    // limit only counts tiles that are not on screen: painting a small
    // region afterwards trims the rest.
    final r = ui.PictureRecorder();
    s.cache.paintPage(ui.Canvas(r), 0, const InkBounds(0, 0, 100, 100), scale);
    expect(s.cache.tileCount, lessThanOrEqualTo(2 + 1));
  });

  test(
    'the tile scale is a power of two that is not below the screen scale',
    () {
      expect(PageTileCache.tileScaleFor(1), 1);
      expect(PageTileCache.tileScaleFor(0.9), 1);
      expect(PageTileCache.tileScaleFor(0.5), 0.5);
      expect(PageTileCache.tileScaleFor(0.3), 0.5);
      expect(PageTileCache.tileScaleFor(0.04), 0.0625);
      expect(PageTileCache.tileScaleFor(2.5), 4);
    },
  );
}
