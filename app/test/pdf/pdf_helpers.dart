// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pdfrx/pdfrx.dart';

/// A small valid PDF for tests: one page for each entry of [sizes] (width and
/// height in points), each with a filled rectangle and a line of text.
/// [rotate] gives `/Rotate` per page, [cropBoxes] a CropBox per page
/// (`[l, b, r, t]`) or null.
Uint8List makePdf(
  List<(double, double)> sizes, {
  List<int?>? rotate,
  List<List<double>?>? cropBoxes,
}) {
  final objects = <String>[];
  // 1: catalog, 2: pages; then per page: page object and content stream.
  final kids = [for (var i = 0; i < sizes.length; i++) '${3 + i * 2} 0 R'];
  objects.add('<< /Type /Catalog /Pages 2 0 R >>');
  objects.add(
    '<< /Type /Pages /Kids [${kids.join(' ')}] /Count ${sizes.length} >>',
  );
  for (var i = 0; i < sizes.length; i++) {
    final (w, h) = sizes[i];
    final content =
        '0.9 0.2 0.2 rg 20 20 ${w / 3} ${h / 4} re f '
        'BT /F1 24 Tf 30 ${h - 50} Td (Page ${i + 1}) Tj ET';
    final r = rotate?[i];
    final c = cropBoxes?[i];
    objects.add(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 $w $h] '
      '${r != null ? '/Rotate $r ' : ''}'
      '${c != null ? '/CropBox [${c.join(' ')}] ' : ''}'
      '/Contents ${4 + i * 2} 0 R '
      '/Resources << /Font << /F1 << /Type /Font /Subtype /Type1 '
      '/BaseFont /Helvetica >> >> >> >>',
    );
    objects.add('<< /Length ${content.length} >>\nstream\n$content\nendstream');
  }
  final out = BytesBuilder();
  final offsets = <int>[];
  void write(String s) => out.add(latin1.encode(s));
  write('%PDF-1.4\n');
  for (var i = 0; i < objects.length; i++) {
    offsets.add(out.length);
    write('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = out.length;
  write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final o in offsets) {
    write('${o.toString().padLeft(10, '0')} 00000 n \n');
  }
  write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xref\n%%EOF\n',
  );
  return out.takeBytes();
}

/// Points the PDF library at the PDFium that the build downloaded, and gives
/// it a cache directory. Returns false if there is no PDFium (the tests that
/// need it are skipped).
bool setUpPdfium() {
  Pdfrx.cacheDirectoryPath ??= Directory.systemTemp.path;
  if (Pdfrx.pdfiumModulePath != null) return true;
  final env = Platform.environment['INKFLUX_PDFIUM'];
  if (env != null && File(env).existsSync()) {
    Pdfrx.pdfiumModulePath = env;
    return true;
  }
  var dir = Directory.current;
  for (var i = 0; i < 4; i++) {
    final shared = Directory(
      '${dir.path}/.dart_tool/hooks_runner/shared/pdfium_dart/build',
    );
    if (shared.existsSync()) {
      for (final f in shared.listSync(recursive: true)) {
        if (f is File &&
            (f.path.endsWith('/libpdfium.so') ||
                f.path.endsWith('/libpdfium.dylib') ||
                f.path.endsWith('/pdfium.dll'))) {
          Pdfrx.pdfiumModulePath = f.path;
          return true;
        }
      }
    }
    dir = dir.parent;
  }
  return false;
}
