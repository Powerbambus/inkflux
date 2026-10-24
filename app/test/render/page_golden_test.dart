// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter_test/flutter_test.dart';

import 'golden_helpers.dart';

// Goldens are drawn from the synthetic files in testdata/onf/. Text is set in
// the test font (Ahem), so glyphs are plain boxes; layout, clipping and
// styles are still checked. Update with: flutter test --update-goldens
void main() {
  group('backgrounds', () {
    const names = [
      'blank',
      'ruled_top_margin',
      'ruled_thick_lines',
      'grid_top_margin',
      'dotted_top_margin',
      'translucent_surface',
    ];
    for (var i = 0; i < names.length; i++) {
      testWidgets(names[i], (tester) async {
        final doc = loadCorpus('synthetic-backgrounds.onf');
        await expectPageGolden(tester, doc, i, 'background_${names[i]}');
      });
    }

    testWidgets('an unknown type is a plain surface', (tester) async {
      final doc = loadCorpus('synthetic-faulty-unknown-types.onf');
      await expectPageGolden(tester, doc, 0, 'background_unknown_type');
    });
  });

  testWidgets('all four tools, taper, single samples, highlighter', (
    tester,
  ) async {
    final doc = loadCorpus('synthetic-tools.onf');
    await expectPageGolden(tester, doc, 0, 'tools', width: 640);
  });

  testWidgets('all four shapes with rotation and tools', (tester) async {
    final doc = loadCorpus('synthetic-shapes.onf');
    await expectPageGolden(tester, doc, 0, 'shapes', width: 560);
  });

  testWidgets('text: styles, spans, wrapping, clipping', (tester) async {
    final doc = loadCorpus('synthetic-text.onf');
    await expectPageGolden(tester, doc, 0, 'text', width: 480);
  });

  group('images', () {
    testWidgets('png, jpeg, webp, crop and layer order', (tester) async {
      final doc = loadCorpus('synthetic-images.onf');
      await expectPageGolden(tester, doc, 0, 'images', width: 560);
    });

    testWidgets('a PDF page is a marked placeholder with ink on top', (
      tester,
    ) async {
      final doc = loadCorpus('synthetic-images.onf');
      await expectPageGolden(tester, doc, 1, 'pdf_placeholder');
    });

    testWidgets('missing, unsupported and damaged assets', (tester) async {
      final doc = loadCorpus('synthetic-faulty-assets.onf');
      await expectPageGolden(tester, doc, 0, 'faulty_assets', width: 640);
    });
  });

  testWidgets('layer order decides, not file order', (tester) async {
    final doc = loadCorpus('synthetic-layers.onf');
    await expectPageGolden(tester, doc, 0, 'layers');
  });

  group('unreadable pages', () {
    testWidgets('a broken page is a placeholder', (tester) async {
      final doc = loadCorpus('synthetic-faulty-pages.onf');
      await expectPageGolden(tester, doc, 1, 'unreadable_page', width: 300);
    });

    testWidgets('its neighbours render normally', (tester) async {
      final doc = loadCorpus('synthetic-faulty-pages.onf');
      await expectPageGolden(tester, doc, 0, 'page_next_to_unreadable');
    });
  });
}
