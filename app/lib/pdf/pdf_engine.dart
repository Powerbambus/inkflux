// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdfrx/pdfrx.dart';

/// Why a file cannot be used as a PDF (spec Section 9.2.3).
enum PdfProblem {
  /// Does not start with `%PDF-`.
  notPdf,

  /// Encrypted (also with an empty user password): a PDF that is encrypted
  /// must not be embedded.
  encrypted,

  /// The PDF library cannot read it.
  damaged,
}

class PdfReadException implements Exception {
  const PdfReadException(this.problem);

  final PdfProblem problem;

  @override
  String toString() => 'PdfReadException($problem)';
}

/// What a PDF file is made of, as far as an import needs it.
class PdfInfo {
  const PdfInfo(this.pagePoints);

  /// The visible area of each page in points (1/72 inch): the CropBox
  /// intersected with the MediaBox, with the page rotation applied (Section
  /// 9.4.4).
  final List<({double width, double height})> pagePoints;

  int get pageCount => pagePoints.length;

  /// The page sizes in coord units (1/100 mm), at least 1.
  List<({int width, int height})> get pageSizes => [
    for (final p in pagePoints)
      (width: pointsToCoord(p.width), height: pointsToCoord(p.height)),
  ];
}

/// A length in points as coord units: 1 pt is 25.4 / 72 mm.
int pointsToCoord(double points) =>
    (points * 2540 / 72).round().clamp(1, 2147483647);

var _initialized = false;

/// Prepares the PDF library; safe to call again. Tests set
/// `Pdfrx.pdfiumModulePath` and `Pdfrx.cacheDirectoryPath` first.
Future<void> initPdfEngine() async {
  if (_initialized) return;
  await pdfrxFlutterInitialize();
  _initialized = true;
}

/// Whether [bytes] start with the PDF marker (Section 9.2.3).
bool looksLikePdf(Uint8List bytes) =>
    bytes.length >= 5 &&
    bytes[0] == 0x25 &&
    bytes[1] == 0x50 &&
    bytes[2] == 0x44 &&
    bytes[3] == 0x46 &&
    bytes[4] == 0x2D;

/// Reads the page count and sizes of [bytes]. Throws [PdfReadException] for
/// a file that must not be embedded or cannot be read.
Future<PdfInfo> readPdf(Uint8List bytes) async {
  if (!looksLikePdf(bytes)) throw const PdfReadException(PdfProblem.notPdf);
  await initPdfEngine();
  PdfDocument? doc;
  try {
    // A password is never asked for: a PDF that needs one is refused.
    doc = await PdfDocument.openData(bytes, passwordProvider: () => null);
    if (doc.isEncrypted) throw const PdfReadException(PdfProblem.encrypted);
    final pages = doc.pages;
    if (pages.isEmpty || pages.length > 99999) {
      throw const PdfReadException(PdfProblem.damaged);
    }
    return PdfInfo([
      for (final p in pages)
        if (p.width > 0 && p.height > 0)
          (width: p.width, height: p.height)
        else
          (width: 595.0, height: 842.0),
    ]);
  } on PdfPasswordException {
    throw const PdfReadException(PdfProblem.encrypted);
  } on PdfException {
    throw const PdfReadException(PdfProblem.damaged);
  } finally {
    await doc?.dispose();
  }
}

/// An open PDF for drawing pages.
class PdfPages {
  PdfPages._(this._doc);

  final PdfDocument _doc;

  /// Opens [bytes]; null if the library cannot read them.
  static Future<PdfPages?> open(Uint8List bytes) async {
    try {
      await initPdfEngine();
      final doc = await PdfDocument.openData(
        bytes,
        passwordProvider: () => null,
      );
      if (doc.isEncrypted) {
        await doc.dispose();
        return null;
      }
      return PdfPages._(doc);
    } on Exception {
      return null;
    }
  }

  int get pageCount => _doc.pages.length;

  /// Page [number] (from 1) drawn on white, [width] by [height] pixels, with
  /// the annotations that have an appearance (the library skips links and
  /// pop-ups). Null if the page does not exist or cannot be drawn. The page
  /// is scaled to fill the picture (Section 9.4.3).
  Future<ui.Image?> render(int number, int width, int height) async {
    if (number < 1 || number > _doc.pages.length) return null;
    try {
      final image = await _doc.pages[number - 1].render(
        fullWidth: width.toDouble(),
        fullHeight: height.toDouble(),
        backgroundColor: 0xFFFFFFFF,
        annotationRenderingMode: PdfAnnotationRenderingMode.annotation,
      );
      if (image == null) return null;
      try {
        return await image.createImage();
      } finally {
        image.dispose();
      }
    } on Exception {
      return null;
    }
  }

  Future<void> dispose() => _doc.dispose();
}
