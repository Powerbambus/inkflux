// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:inkflux_core/inkflux_core.dart';
import 'package:test/test.dart';

import 'corpus.dart';

NoteEditor open(String name) {
  final bytes = corpusBytes(name);
  final doc = (loadDocument(
    bytes,
    confirmedNewerMajor: true,
  ) as LoadedDocument).document;
  return NoteEditor(doc, bytes);
}

/// Not a real PDF, but it starts like one (Section 9.2.3 checks this).
final pdf = Uint8List.fromList(utf8.encode('%PDF-1.4\n% test file\n%%EOF\n'));

Document reload(Uint8List bytes) =>
    (loadDocument(bytes) as LoadedDocument).document;

List<AssetElement> assetsOf(NoteEditor e, int page) => [
  for (final l in e.pages[page].layers) ...l.assets,
];

void main() {
  const sizes = [
    (width: 21000, height: 29700),
    (width: 29700, height: 21000),
    (width: 10000, height: 10000),
  ];

  test('each PDF page becomes a page with the PDF placed on all of it', () {
    final e = open('synthetic-minimal.onf');
    final first = e.addPdfPages(pdf, sizes);
    expect(first, 1);
    expect(e.pages, hasLength(4));
    for (var i = 0; i < 3; i++) {
      final page = e.pages[first + i];
      expect([page.width, page.height], [sizes[i].width, sizes[i].height]);
      final a = assetsOf(e, first + i).single;
      expect(a.kind, AssetKind.pdf);
      expect(a.pdfPage, i + 1);
      expect(
        [a.x, a.y, a.width, a.height],
        [0, 0, sizes[i].width, sizes[i].height],
      );
      expect(a.extension, 'pdf');
      expect(a.renderKey, '${a.assetPath}#${i + 1}');
    }
    // One file for all of them.
    expect({
      for (var i = 1; i < 4; i++) assetsOf(e, i).single.hash,
    }, hasLength(1));
  });

  test('the pages go in at the place that was asked for, as one step', () {
    final e = open('synthetic-minimal.onf');
    e.addPage();
    expect(e.addPdfPages(pdf, sizes, at: 1), 1);
    expect(e.pages, hasLength(5));
    expect(assetsOf(e, 1), hasLength(1));
    expect(assetsOf(e, 4), isEmpty);
    e.undo();
    expect(e.pages, hasLength(2));
    e.redo();
    expect(e.pages, hasLength(5));
  });

  test('the pages are saved with one PDF file and read back', () {
    final e = open('synthetic-minimal.onf');
    e.addPdfPages(pdf, sizes);
    final doc = reload(e.prepareSave(now: DateTime.utc(2026))!.bytes);
    expect(doc.pages, hasLength(4));
    expect(doc.assets.keys.where((k) => k.endsWith('.pdf')), hasLength(1));
    for (var i = 1; i < 4; i++) {
      final a = [for (final l in doc.pages[i].content!.layers) ...l.assets]
          .single;
      expect(a.kind, AssetKind.pdf);
      expect(a.pdfPage, i);
      expect(a.status, isA<AssetUsable>());
    }
    expect(doc.pages[1].content!.width, 21000);
    expect(doc.pages[2].content!.width, 29700);
  });

  test('a note made only of a PDF: pages added, the empty page removed', () {
    final e = open('synthetic-minimal.onf');
    e.addPdfPages(pdf, sizes);
    e.removePages([0]);
    final doc = reload(e.prepareSave()!.bytes);
    expect(doc.pages, hasLength(3));
    expect(doc.pages.first.content!.width, 21000);
    expect(doc.assets.keys.where((k) => k.endsWith('.pdf')), hasLength(1));
  });

  test('deleting the pages again drops the PDF from the file', () {
    final e = open('synthetic-minimal.onf');
    e.addPdfPages(pdf, sizes);
    e.markSaved(e.prepareSave()!);
    e.removePages([1, 2, 3]);
    final plan = e.prepareSave()!;
    expect(plan.removedAssets.where((p) => p.endsWith('.pdf')), hasLength(1));
    expect(
      reload(plan.bytes).assets.keys.where((k) => k.endsWith('.pdf')),
      isEmpty,
    );
  });

  test('bad input leaves nothing behind', () {
    final e = open('synthetic-minimal.onf');
    expect(() => e.addPdfPages(pdf, const []), throwsArgumentError);
    expect(
      () => e.addPdfPages(pdf, const [(width: 100, height: 0)]),
      throwsArgumentError,
    );
    expect(
      () => e.addPdfPages(pdf, const [
        (width: 100, height: 100),
        (width: 0, height: 100),
      ]),
      throwsArgumentError,
    );
    expect(e.pages, hasLength(1));
    expect(e.canUndo, isFalse);
  });
}
