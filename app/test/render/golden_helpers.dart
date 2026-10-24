// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/render/asset_renderer.dart';
import 'package:inkflux/render/page_render_cache.dart';
import 'package:inkflux/render/page_renderer.dart';
import 'package:inkflux/render/render_strings.dart';
import 'package:inkflux_core/inkflux_core.dart';

Document loadCorpus(String name) {
  final bytes = File('../testdata/onf/$name').readAsBytesSync();
  final outcome = loadDocument(bytes);
  return (outcome as LoadedDocument).document;
}

/// Waits (in real time) until the cache has recorded page [index].
Future<ui.Picture> recordedPicture(PageRenderCache cache, int index) async {
  final done = Completer<ui.Picture>();
  void check() {
    final p = cache.pictureFor(index);
    if (p != null && !done.isCompleted) done.complete(p);
  }

  cache.addListener(check);
  check();
  final picture = await done.future.timeout(const Duration(seconds: 20));
  cache.removeListener(check);
  return picture;
}

class _PagePainter extends CustomPainter {
  _PagePainter(this.page, this.picture, this.scale, this.unreadable);

  final NotePage page;
  final ui.Picture? picture;

  /// Logical pixels per coord unit.
  final double scale;
  final bool unreadable;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(scale);
    final content = page.content;
    if (content != null) {
      paintPage(canvas, content, picture, 1 / scale);
    } else {
      final state = page.state as PageUnreadable;
      paintUnreadablePage(
        canvas,
        Size(size.width / scale, size.height / scale),
        'Page cannot be read',
        'Spec section ${state.section}: ${state.reason}',
      );
    }
  }

  @override
  bool shouldRepaint(_PagePainter old) => true;
}

/// Renders page [index] of [doc] about [width] pixels wide and compares it
/// with the golden file [golden].
Future<void> expectPageGolden(
  WidgetTester tester,
  Document doc,
  int index,
  String golden, {
  double width = 400,
}) async {
  final cache = PageRenderCache(
    document: doc,
    strings: RenderStrings.english,
    onNotice: (_) {},
  );
  addTearDown(cache.dispose);
  final page = doc.pages[index];
  ui.Picture? picture;
  if (page.content != null) {
    picture = (await tester.runAsync(() => recordedPicture(cache, index)))!;
  }
  final w = (page.content?.width ?? 21000).toDouble();
  final h = (page.content?.height ?? 29700).toDouble();
  final scale = width / w;
  final size = Size(width, h * scale);

  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        child: CustomPaint(
          size: size,
          painter: _PagePainter(page, picture, scale, picture == null),
        ),
      ),
    ),
  );
  await expectLater(
    find.byType(RepaintBoundary).first,
    matchesGoldenFile('goldens/$golden.png'),
  );
}
