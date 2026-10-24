// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:inkflux_core/inkflux_core.dart';
import 'package:test/test.dart';

import 'corpus.dart';

void main() {
  test('document fields are mapped', () {
    final doc = loadCorpus('synthetic-vectors.onf');
    expect(doc.title, 'Spec vectors');
    expect(doc.formatVersion, '0.5.0');
    expect(doc.createdAt.toUtc().year, 2026);
    expect(doc.generator, isNotNull);
    expect(doc.pageCount, 2);
  });

  test('pages follow the manifest order, not the directory names', () {
    final doc = loadCorpus('synthetic-vectors.onf');
    // p00002 has order 1 in the file.
    expect(doc.pages.map((p) => p.id), ['p00002', 'p00001']);
    expect(contentOf(doc, 0).background.kind, BackgroundKind.dotted);
    expect(contentOf(doc, 1).background.kind, BackgroundKind.ruled);
  });

  group('background', () {
    test('all kinds with their fields', () {
      final doc = loadCorpus('synthetic-backgrounds.onf');
      final bgs = [
        for (var i = 0; i < doc.pageCount; i++) contentOf(doc, i).background,
      ];
      expect(bgs.map((b) => b.kind), [
        BackgroundKind.blank,
        BackgroundKind.ruled,
        BackgroundKind.ruled,
        BackgroundKind.grid,
        BackgroundKind.dotted,
        BackgroundKind.blank,
      ]);
      expect(bgs[1].topMargin, 2000);
      expect(bgs[1].lineWidth, isNull);
      expect(bgs[2].lineWidth, 40);
      expect(bgs[2].spacing, 1000);
      expect(bgs[2].patternColor, const InkColor(0xD9, 0x38, 0x2B, 255));
      expect(bgs[0].topMargin, 0);
      expect(bgs[5].surfaceColor.alpha, 0x80);
    });

    test('an unknown type is a plain surface that keeps its name', () {
      final doc = loadCorpus('synthetic-faulty-unknown-types.onf');
      final b = contentOf(doc, 0).background;
      expect(b.kind, BackgroundKind.blank);
      expect(b.sourceType, 'hexagon');
      expect(b.surfaceColor, const InkColor(0xDC, 0xE8, 0xFF, 255));
    });
  });

  group('ink', () {
    late List<Ink> ink;
    setUpAll(() {
      ink = contentOf(
        loadCorpus('synthetic-tools.onf'),
        0,
      ).layers.expand((l) => l.ink).toList();
    });

    Stroke byId(int id) =>
        ink.whereType<Stroke>().firstWhere((s) => s.id == id);

    test('tools, widths and colours', () {
      expect(byId(1).tool, PenTool.ballpoint);
      expect(byId(2).tool, PenTool.fountain);
      expect(byId(4).tool, PenTool.pencil);
      expect(byId(5).tool, PenTool.highlighter);
      expect(byId(5).color, const InkColor(0xFF, 0xEB, 0x3B, 0x66));
      expect(byId(1).baseWidth, 120);
    });

    test('flags and optional fields survive', () {
      expect(byId(3).noTaperStart, isTrue);
      expect(byId(3).noTaperEnd, isFalse);
      expect(byId(20).noPressure, isTrue);
      expect(byId(22).points.first.tiltX, 20);
      expect(byId(22).points.first.tiltY, -10);
      expect(byId(22).points.first.azimuth, 9000);
      expect(byId(1).points.first.tiltX, isNull);
      expect(byId(1).points[3].timestamp, 24);
      expect(byId(1).points, hasLength(60));
    });

    test('single-sample strokes are kept as strokes', () {
      expect(byId(10).points, hasLength(1));
    });

    test('an unknown tool type draws as ballpoint and keeps its value', () {
      final doc = loadCorpus('synthetic-faulty-unknown-types.onf');
      final s = contentOf(doc, 0).layers.single.ink.single as Stroke;
      expect(s.tool, PenTool.ballpoint);
      expect(s.sourceToolType, 7);
    });
  });

  test('shapes keep their geometry', () {
    final ink = contentOf(
      loadCorpus('synthetic-shapes.onf'),
      0,
    ).layers.expand((l) => l.ink).whereType<ShapeElement>().toList();
    expect(ink, hasLength(11));
    final e = ink[0].geometry as EllipseGeometry;
    expect(
      (e.cx, e.cy, e.rx, e.ry, e.rotation),
      (2500, 2000, 1800, 1000, 3000),
    );
    expect(ink[2].geometry, isA<RectangleGeometry>());
    expect(ink[3].geometry, isA<LineGeometry>());
    expect(ink[5].geometry, isA<TriangleGeometry>());
    expect(ink[10].tool, PenTool.highlighter);
  });

  group('layers', () {
    test('are sorted by number and exist only where used', () {
      final c = contentOf(loadCorpus('synthetic-layers.onf'), 0);
      expect(c.layers.map((l) => l.number), [1, 2, 3, 4]);
      expect(c.layers[0].ink.single.id, 2);
      expect(c.layers[1].texts.single.content, 'Text on layer 2');
      expect(c.layers[1].assets, hasLength(1));
      expect(c.layers[2].ink.single.id, 1);
      expect((c.layers[3].ink.single).tool, PenTool.highlighter);
    });
  });

  group('text', () {
    late List<TextElement> texts;
    setUpAll(() {
      texts = contentOf(
        loadCorpus('synthetic-text.onf'),
        0,
      ).layers.single.texts;
    });

    test('defaults and fonts', () {
      expect(texts[0].font.family, 'Helvetica');
      expect(texts[0].font.generic, GenericFamily.sansSerif);
      expect(texts[0].fontSize, 423);
      expect(texts[5].font.generic, GenericFamily.serif);
      expect(texts[1].bold && texts[1].italic, isTrue);
      expect(texts[0].hadSpansKey, isFalse);
    });

    test('spans keep their overrides', () {
      final spans = texts[2].spans;
      expect(spans, hasLength(5));
      expect(spans[0].style.bold, isTrue);
      expect(spans[0].style.italic, isNull);
      expect(spans[1].style.underline, isTrue);
      expect(spans[1].style.color, const InkColor(0xD9, 0x38, 0x2B, 255));
      expect(spans[3].style.fontSize, 706);
      expect(spans[4].style.font!.generic, GenericFamily.monospace);
      expect(texts[2].hadSpansKey, isTrue);
    });

    test('an unknown generic family falls back to sans-serif', () {
      final doc = loadCorpus('synthetic-faulty-unknown-types.onf');
      final t = contentOf(doc, 0).layers.single.texts.single;
      expect(t.font.generic, GenericFamily.sansSerif);
    });

    test('creation time is kept', () {
      final doc = loadCorpus('synthetic-vectors.onf');
      final t = contentOf(doc, 1).layers.expand((l) => l.texts).single;
      expect(t.createdAt, 1781433600000);
    });
  });

  group('assets', () {
    test('placements, crop and kinds', () {
      final doc = loadCorpus('synthetic-images.onf');
      final a = contentOf(doc, 0).layers.first.assets;
      expect(a.map((e) => e.extension), ['png', 'jpg', 'webp', 'png']);
      expect(a.every((e) => e.kind == AssetKind.image), isTrue);
      expect(a.every((e) => e.status is AssetUsable), isTrue);
      expect(a[3].crop!.x, 120);
      expect(a[3].crop!.width, 120);
      expect(contentOf(doc, 0).layers[1].assets.single.id, 'a00005');
    });

    test('every embedded file and the thumbnail are kept', () {
      final doc = loadCorpus('synthetic-asset.onf');
      expect(doc.assets.keys.where((k) => k.endsWith('.png')), hasLength(1));
      expect(doc.thumbnail, isNotNull);
      final bad = loadCorpus('synthetic-faulty-assets.onf');
      // Unsupported and corrupt files are kept as they are.
      expect(bad.assets.keys.any((k) => k.endsWith('.gif')), isTrue);
      expect(bad.assets.keys.any((k) => k.endsWith('.pdf')), isTrue);
    });
  });
}
