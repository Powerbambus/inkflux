// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:ui' as ui;

import 'package:inkflux_core/inkflux_core.dart';

import 'asset_renderer.dart';
import 'background_renderer.dart';
import 'ink_renderer.dart';
import 'render_strings.dart';
import 'text_renderer.dart';

/// Records the content of a page (all layers, no background) as a picture in
/// page coordinates.
///
/// Order (spec Section 3.4): layers ascending; in a layer assets, then text,
/// then ink, each in source order. The picture is clipped to the page
/// (Section 6.5). Highlighter ink uses multiply blending and so combines with
/// whatever is already on the canvas when the picture is drawn: the
/// background and everything recorded before it.
ui.Picture recordPageContent(
  PageContent content,
  Map<String, ui.Image> images,
  RenderStrings strings,
) {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  // SPEC-AMBIGUITY: Section 6.5 says readers SHOULD clip content to the page,
  // Section 8.6.5 says text MUST be clipped to its box. Everything is clipped
  // to the page.
  canvas.clipRect(
    ui.Rect.fromLTWH(0, 0, content.width.toDouble(), content.height.toDouble()),
  );
  for (final layer in content.layers) {
    for (final a in layer.assets) {
      paintAsset(canvas, a, images[a.assetPath], strings);
    }
    for (final t in layer.texts) {
      paintText(canvas, t);
    }
    for (final ink in layer.ink) {
      // Tool type 4 never reaches the model; nothing else is skipped.
      paintInk(canvas, ink);
    }
  }
  return recorder.endRecording();
}

/// Paints a page in page coordinates: backdrop, background, then the
/// recorded [content] (null while it is still being prepared).
///
/// [pixelInCoord] is the size of one physical pixel in coord units.
void paintPage(
  ui.Canvas canvas,
  PageContent page,
  ui.Picture? content,
  double pixelInCoord,
) {
  paintBackground(
    canvas,
    page.background,
    page.width,
    page.height,
    pixelInCoord,
  );
  if (content != null) canvas.drawPicture(content);
}
