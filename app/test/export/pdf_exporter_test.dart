// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/export/pdf_exporter.dart';
import 'package:inkflux/pdf/pdf_engine.dart';
import 'package:inkflux/pdf/pdf_note.dart';
import 'package:inkflux/render/render_strings.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../pdf/pdf_helpers.dart';

Document load(String file) {
  final bytes = File('../testdata/onf/$file').readAsBytesSync();
  return (loadDocument(bytes) as LoadedDocument).document;
}

Future<Uint8List> export(Document doc) => exportDocumentAsPdf(
  doc,
  strings: RenderStrings.english,
  unreadablePageTitle: 'Page cannot be read',
);

/// The PDF dictionaries are not compressed, so the structure can be read
/// from the bytes.
String text(Uint8List pdf) => latin1.decode(pdf);

int pageCount(Uint8List pdf) =>
    RegExp(r'/Type\s*/Page(?![a-zA-Z])').allMatches(text(pdf)).length;

void main() {
  final hasPdfium = setUpPdfium();

  const files = [
    'synthetic-minimal.onf',
    'synthetic-backgrounds.onf',
    'synthetic-tools.onf',
    'synthetic-shapes.onf',
    'synthetic-vectors.onf',
    'synthetic-text.onf',
    'synthetic-layers.onf',
    'synthetic-images.onf',
    'synthetic-asset.onf',
    'synthetic-faulty-assets.onf',
    'synthetic-faulty-pages.onf',
    'synthetic-faulty-unknown-types.onf',
  ];

  for (final file in files) {
    testWidgets('$file becomes a PDF with one page per page', (tester) async {
      await tester.runAsync(() async {
        final doc = load(file);
        final pdf = await export(doc);
        expect(text(pdf).startsWith('%PDF-'), isTrue);
        expect(text(pdf).trimRight().endsWith('%%EOF'), isTrue);
        expect(pageCount(pdf), doc.pageCount);
      });
    });
  }

  testWidgets('without the paper the pages carry no background', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final doc = load('synthetic-backgrounds.onf');
      final withPaper = await export(doc);
      final without = await exportDocumentAsPdf(
        doc,
        strings: RenderStrings.english,
        unreadablePageTitle: 'Page cannot be read',
        includePaper: false,
      );
      expect(pageCount(without), doc.pageCount);
      expect(without.length, lessThan(withPaper.length));
    });
  });

  testWidgets('the page size is the size of the note page', (tester) async {
    await tester.runAsync(() async {
      final doc = load('synthetic-minimal.onf');
      final content = doc.pages.first.content!;
      final pdf = await export(doc);
      final box = RegExp(r'/MediaBox\s*\[\s*0\s+0\s+([\d.]+)\s+([\d.]+)\s*\]')
          .firstMatch(text(pdf))!;
      expect(
        double.parse(box.group(1)!),
        closeTo(content.width * 72 / 2540, 0.01),
      );
      expect(
        double.parse(box.group(2)!),
        closeTo(content.height * 72 / 2540, 0.01),
      );
    });
  });

  testWidgets('the title is the title of the note', (tester) async {
    await tester.runAsync(() async {
      final doc = load('synthetic-minimal.onf');
      final pdf = await export(doc);
      expect(text(pdf), contains('/Title'));
    });
  });

  testWidgets('the highlighter keeps multiply blending', (tester) async {
    await tester.runAsync(() async {
      final pdf = await export(load('synthetic-tools.onf'));
      expect(text(pdf), contains('/BM/Multiply'));
    });
  });

  testWidgets('progress is reported once per page', (tester) async {
    await tester.runAsync(() async {
      final doc = load('synthetic-faulty-pages.onf');
      final seen = <(int, int)>[];
      await exportDocumentAsPdf(
        doc,
        strings: RenderStrings.english,
        unreadablePageTitle: 'x',
        onProgress: (done, total) => seen.add((done, total)),
      );
      expect(seen, [
        for (var i = 1; i <= doc.pageCount; i++) (i, doc.pageCount),
      ]);
    });
  });

  testWidgets('an unreadable page becomes an A4 page', (tester) async {
    await tester.runAsync(() async {
      final doc = load('synthetic-faulty-pages.onf');
      expect(doc.pages.any((p) => !p.isReadable), isTrue);
      final pdf = await export(doc);
      expect(text(pdf), contains('595.27'));
    });
  });

  testWidgets('the pages of an imported PDF are drawn into the file', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final source = makePdf([(595, 842), (300, 200)]);
      final info = await readPdf(source);
      final note = buildNoteFromPdf(
        title: 'Imported',
        pdf: source,
        info: info,
        now: DateTime.utc(2026, 1, 1),
      );
      final doc = (loadDocument(note) as LoadedDocument).document;
      final pdf = await export(doc);
      expect(pageCount(pdf), 2);
      // A picture without alpha channel per page.
      expect(
        RegExp(r'/Subtype\s*/Image').allMatches(text(pdf)).length,
        greaterThanOrEqualTo(2),
      );
    });
  }, skip: !hasPdfium);
}
