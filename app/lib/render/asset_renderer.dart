// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:inkflux_core/inkflux_core.dart';

import 'render_strings.dart';

/// Draws a placed asset in page coordinates (spec Section 9.4).
///
/// [image] is the decoded image for a usable asset (for a PDF the picture of
/// the page, which fills the placement, Section 9.4.4), or null if decoding
/// is pending or failed; an image that is not there shows the damaged-file
/// placeholder. A PDF page that is still being drawn shows white paper;
/// [failed] says it could not be drawn at all.
void paintAsset(
  ui.Canvas canvas,
  AssetElement a,
  ui.Image? image,
  RenderStrings strings, {
  bool failed = false,
}) {
  final dst = ui.Rect.fromLTWH(
    a.x.toDouble(),
    a.y.toDouble(),
    a.width.toDouble(),
    a.height.toDouble(),
  );
  switch (a.status) {
    case AssetUsable():
      if (a.kind == AssetKind.pdf) {
        if (image != null) {
          canvas.drawImageRect(
            image,
            ui.Rect.fromLTWH(
              0,
              0,
              image.width.toDouble(),
              image.height.toDouble(),
            ),
            dst,
            ui.Paint()..filterQuality = ui.FilterQuality.medium,
          );
        } else if (failed) {
          _placeholder(canvas, dst, strings.corruptAsset, error: true);
        } else {
          // Opaque white paper (Section 9.4.4) until the page is drawn.
          canvas.drawRect(dst, ui.Paint()..color = const ui.Color(0xFFFFFFFF));
        }
        return;
      }
      if (a.kind != AssetKind.image || image == null) {
        _placeholder(canvas, dst, strings.corruptAsset, error: true);
        return;
      }
      final crop = a.crop;
      // SPEC-AMBIGUITY: Sections 9.4.3 and 9.4.5 define the region and that it
      // fills the placement, not the resampling filter or the handling of the
      // image edge at fractional pixel positions; medium-quality filtering of
      // the engine is used. The engine's decoder may also apply EXIF
      // orientation, which Section 9.2.3 forbids; this is not checked.
      // The region (or the whole image) fills the placement; the aspect ratio
      // is not kept (Section 9.4.3).
      final src = crop == null
          ? ui.Rect.fromLTWH(
              0,
              0,
              image.width.toDouble(),
              image.height.toDouble(),
            )
          : ui.Rect.fromLTWH(
              crop.x.toDouble(),
              crop.y.toDouble(),
              crop.width.toDouble(),
              crop.height.toDouble(),
            );
      canvas.drawImageRect(
        image,
        src,
        dst,
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
    case AssetMissing():
      _placeholder(canvas, dst, strings.missingAsset, error: true);
    case AssetCorrupt():
      _placeholder(canvas, dst, strings.corruptAsset, error: true);
    case AssetUnsupported():
      if (a.kind == AssetKind.pdf) {
        _placeholder(canvas, dst, strings.pdfNotSupported, error: false);
      } else {
        _placeholder(canvas, dst, strings.unsupportedAsset, error: true);
      }
  }
}

/// A framed box with a cross and a label. Errors are red; the PDF marker is
/// neutral because the file itself is fine.
void _placeholder(
  ui.Canvas canvas,
  ui.Rect r,
  String label, {
  required bool error,
}) {
  final accent = error
      ? const ui.Color(0xFFC62828)
      : const ui.Color(0xFF616161);
  final line = math.max(8.0, math.min(r.width, r.height) / 80);
  canvas
    ..drawRect(r, ui.Paint()..color = const ui.Color(0xFFFFFFFF))
    ..save()
    ..clipRect(r);
  final hatch = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = line / 2
    ..color = accent.withAlpha(error ? 90 : 60);
  canvas
    ..drawLine(r.topLeft, r.bottomRight, hatch)
    ..drawLine(r.topRight, r.bottomLeft, hatch);
  canvas.restore();
  canvas.drawRect(
    r.deflate(line / 2),
    ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = line
      ..color = accent,
  );

  final size = math.max(
    10.0,
    math.min(math.min(r.width / 12, r.height / 4), 600.0),
  );
  final builder =
      ui.ParagraphBuilder(
          ui.ParagraphStyle(
            textDirection: ui.TextDirection.ltr,
            textAlign: ui.TextAlign.center,
            fontSize: size,
          ),
        )
        ..pushStyle(
          ui.TextStyle(
            color: accent,
            fontSize: size,
            background: ui.Paint()..color = const ui.Color(0xE6FFFFFF),
          ),
        )
        ..addText(label);
  final p = builder.build()
    ..layout(ui.ParagraphConstraints(width: math.max(1.0, r.width - 4 * line)));
  canvas.drawParagraph(
    p,
    ui.Offset(r.left + 2 * line, r.center.dy - p.height / 2),
  );
  p.dispose();
}

/// Draws the placeholder of a page that could not be read.
void paintUnreadablePage(
  ui.Canvas canvas,
  ui.Size size,
  String title,
  String detail,
) {
  final r = ui.Offset.zero & size;
  canvas.drawRect(r, ui.Paint()..color = const ui.Color(0xFFF5F5F5));
  final line = size.width / 150;
  canvas.drawRect(
    r.deflate(line),
    ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = line * 2
      ..color = const ui.Color(0xFFC62828),
  );
  final titleSize = size.width / 14;
  final builder =
      ui.ParagraphBuilder(
          ui.ParagraphStyle(
            textDirection: ui.TextDirection.ltr,
            fontSize: titleSize,
          ),
        )
        ..pushStyle(
          ui.TextStyle(
            color: const ui.Color(0xFFC62828),
            fontSize: titleSize,
            fontWeight: ui.FontWeight.w700,
          ),
        )
        ..addText('$title\n')
        ..pop()
        ..pushStyle(
          ui.TextStyle(
            color: const ui.Color(0xFF424242),
            fontSize: titleSize * 0.6,
          ),
        )
        ..addText(detail);
  final p = builder.build()
    ..layout(ui.ParagraphConstraints(width: size.width * 0.84));
  canvas.drawParagraph(p, ui.Offset(size.width * 0.08, size.height * 0.08));
  p.dispose();
}
