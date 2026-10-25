// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/pdf/pdf_engine.dart';
import 'package:inkflux/pdf/pdf_note.dart';
import 'package:inkflux/render/image_store.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../editor/editor_screen_test.dart';
import '../editor/image_helpers.dart';
import '../editor/pages_test.dart' show chooseFromMenu, settleSave;
import '../library/helpers.dart';
import 'pdf_helpers.dart';

Document documentOf(Uint8List bytes) =>
    (loadDocument(bytes) as LoadedDocument).document;

List<AssetElement> assetsOf(Document d, int page) => [
  for (final l in d.pages[page].content!.layers) ...l.assets,
];

void main() {
  final hasPdfium = setUpPdfium();
  final skip = !hasPdfium;

  testWidgets('a note made from a PDF has its pages, sizes and the file', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final pdf = makePdf([(595, 842), (842, 595), (300, 300)]);
      final info = await readPdf(pdf);
      final bytes = buildNoteFromPdf(
        title: 'Übungsblatt',
        pdf: pdf,
        info: info,
        now: testNow,
      );
      final doc = documentOf(bytes);
      expect(doc.title, 'Übungsblatt');
      expect(doc.pages, hasLength(3));
      expect(doc.pages[0].content!.width, pointsToCoord(595));
      expect(doc.pages[1].content!.width, pointsToCoord(842));
      expect(doc.pages[2].content!.height, pointsToCoord(300));
      for (var i = 0; i < 3; i++) {
        final a = assetsOf(doc, i).single;
        expect(a.kind, AssetKind.pdf);
        expect(a.pdfPage, i + 1);
        expect(a.status, isA<AssetUsable>());
        expect(a.width, doc.pages[i].content!.width);
        expect(doc.assets[a.assetPath], pdf);
      }
      expect(doc.notices, isEmpty);
      // The PDF is stored once.
      expect(doc.assets, hasLength(1));
    });
  }, skip: skip);

  testWidgets('the pages of an imported note are drawn', (tester) async {
    await tester.runAsync(() async {
      final pdf = makePdf([(595, 842), (300, 200)]);
      final bytes = buildNoteFromPdf(
        title: 'T',
        pdf: pdf,
        info: await readPdf(pdf),
        now: testNow,
      );
      final doc = documentOf(bytes);
      final store = ImageStore(document: doc, onNotice: (_) {});
      await store.ensure(doc.pages[0].content!, doc.pages[0].id);
      final a = assetsOf(doc, 0).single;
      final image = store.images[a.renderKey];
      expect(image, isNotNull);
      // About 200 dpi, in the proportions of the placement.
      expect(image!.width, inInclusiveRange(400, 2400));
      expect(image.width / image.height, closeTo(595 / 842, 0.01));
      // Another page of the same file is another picture.
      await store.ensure(doc.pages[1].content!, doc.pages[1].id);
      final b = assetsOf(doc, 1).single;
      expect(b.renderKey, isNot(a.renderKey));
      expect(store.images[b.renderKey], isNotNull);
      expect(store.failed, isEmpty);
      store.dispose();
    });
  }, skip: skip);

  testWidgets('only a few full-size pages are kept, the rest comes again', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final pdf = makePdf([for (var i = 0; i < 14; i++) (200.0, 300.0)]);
      final bytes = buildNoteFromPdf(
        title: 'T',
        pdf: pdf,
        info: await readPdf(pdf),
        now: testNow,
      );
      final doc = documentOf(bytes);
      var updates = 0;
      final store = ImageStore(
        document: doc,
        onNotice: (_) {},
        onUpdated: () => updates++,
      );
      for (var i = 0; i < 14; i++) {
        store.requestPdfPages(assetsOf(doc, i), doc.pages[i].id);
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(updates, 14);
      expect(store.images.length, ImageStore.maxPdfPages);
      // The newest pages are the ones kept.
      expect(
        store.images.containsKey(assetsOf(doc, 13).single.renderKey),
        isTrue,
      );
      expect(
        store.images.containsKey(assetsOf(doc, 0).single.renderKey),
        isFalse,
      );
      // Small pictures for the thumbnails are made for all of them.
      for (var i = 0; i < 14; i++) {
        store.requestPdfThumbnails(assetsOf(doc, i), doc.pages[i].id);
      }
      await Future<void>.delayed(const Duration(milliseconds: 900));
      final thumbs = store.forThumbnails;
      expect(
        thumbs[assetsOf(doc, 0).single.renderKey]!.width,
        ImageStore.thumbnailWidth,
      );
      store.dispose();
    });
  }, skip: skip);

  testWidgets('a damaged PDF placement is a placeholder with a notice', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final good = makePdf([(100, 100)]);
      final bytes = buildNoteFromPdf(
        title: 'T',
        pdf: good,
        info: await readPdf(good),
        now: testNow,
      );
      final doc = documentOf(bytes);
      // The file keeps the right name but has other content: the store
      // opens what the document holds, so make one that holds rubbish.
      final a = assetsOf(doc, 0).single;
      final broken = Document(
        title: doc.title,
        createdAt: doc.createdAt,
        modifiedAt: doc.modifiedAt,
        formatVersion: doc.formatVersion,
        pages: doc.pages,
        notices: doc.notices,
        assets: {a.assetPath: Uint8List.fromList('%PDF-1.4 nothing'.codeUnits)},
      );
      final notices = <DocumentNotice>[];
      final store = ImageStore(document: broken, onNotice: notices.add);
      await store.ensure(broken.pages[0].content!, broken.pages[0].id);
      expect(store.images, isEmpty);
      expect(store.failed, contains(a.renderKey));
      expect(notices.single, isA<CorruptAssetNotice>());
      store.dispose();
    });
  }, skip: skip);

  group('in the library', () {
    late MemoryStorage storage;
    late FakeFileExchange exchange;

    setUp(() async {
      storage = newStorage();
      exchange = FakeFileExchange();
    });

    Future<void> openPdfCard(WidgetTester tester) async {
      await tester.tap(find.byKey(ValueKey(p('Übung.pdf'))));
      await settleAsync(tester);
    }

    testWidgets('a PDF of the library becomes a note, the PDF stays', (
      tester,
    ) async {
      await storage.write(p('Übung.pdf'), makePdf([(595, 842), (300, 200)]));
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openPdfCard(tester);
      expect(find.byKey(const Key('import-pdf-dialog')), findsOneWidget);
      expect(find.text('2 pages · 1 KB · /'), findsNothing);
      expect(find.textContaining('2 pages'), findsOneWidget);
      // The title starts as the file name.
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('import-pdf-title')))
            .controller!
            .text,
        'Übung',
      );
      await tester.enterText(
        find.byKey(const Key('import-pdf-title')),
        'Blatt 4',
      );
      await tester.tap(find.byKey(const Key('import-pdf-action')));
      await settleAsync(tester, rounds: 20);
      final note = await storage.read(p('Blatt 4.onf'));
      final doc = documentOf(note.bytes);
      expect(doc.title, 'Blatt 4');
      expect(doc.pages, hasLength(2));
      expect(assetsOf(doc, 1).single.pdfPage, 2);
      expect(await storage.stat(p('Übung.pdf')), isNotNull);
    });

    testWidgets('moving the PDF into the note deletes it after a question', (
      tester,
    ) async {
      await storage.write(p('Übung.pdf'), makePdf([(595, 842)]));
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openPdfCard(tester);
      await tester.tap(find.byKey(const Key('import-pdf-move')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('import-pdf-action')));
      await settleAsync(tester, rounds: 20);
      expect(find.text('Delete the original PDF?'), findsOneWidget);
      await tester.tap(find.text('Delete PDF'));
      await settleAsync(tester, rounds: 6);
      expect(await storage.stat(p('Übung.pdf')), isNull);
      expect(await storage.stat(p('Übung.onf')), isNotNull);
    });

    testWidgets('no is no: the PDF stays when the question is refused', (
      tester,
    ) async {
      await storage.write(p('Übung.pdf'), makePdf([(595, 842)]));
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openPdfCard(tester);
      await tester.tap(find.byKey(const Key('import-pdf-move')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('import-pdf-action')));
      await settleAsync(tester, rounds: 20);
      await tester.tap(find.text('Cancel'));
      await settleAsync(tester, rounds: 6);
      expect(await storage.stat(p('Übung.pdf')), isNotNull);
      expect(await storage.stat(p('Übung.onf')), isNotNull);
    });

    testWidgets('a name that is taken gets a free one, nothing is replaced', (
      tester,
    ) async {
      await storage.write(p('Übung.pdf'), makePdf([(595, 842)]));
      await addNote(storage, 'Übung.onf', title: 'alt');
      final before = (await storage.read(p('Übung.onf'))).bytes;
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openPdfCard(tester);
      await tester.tap(find.byKey(const Key('import-pdf-action')));
      await settleAsync(tester, rounds: 20);
      expect((await storage.read(p('Übung.onf'))).bytes, before);
      expect(await storage.stat(p('Übung 2.onf')), isNotNull);
    });

    testWidgets('a damaged PDF is refused with a message, nothing is made', (
      tester,
    ) async {
      final pdf = makePdf([(595, 842)]);
      await storage.write(
        p('Übung.pdf'),
        Uint8List.fromList(pdf.sublist(0, 20)),
      );
      await pumpApp(tester, storage: storage, exchange: exchange);
      await openPdfCard(tester);
      expect(find.text('This PDF could not be read.'), findsOneWidget);
      expect(find.byKey(const Key('import-pdf-dialog')), findsNothing);
      expect((await storage.list(StoragePath.root)).length, 1);
    });

    testWidgets('a PDF picked with the import button becomes a note', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage, exchange: exchange);
      exchange.nextPick = pickOf('Folien.pdf', makePdf([(595, 842)]));
      await tester.tap(find.text('Import note'));
      await settleAsync(tester);
      expect(find.byKey(const Key('import-pdf-dialog')), findsOneWidget);
      // There is no original in the library to move.
      expect(find.byKey(const Key('import-pdf-move')), findsNothing);
      await tester.tap(find.byKey(const Key('import-pdf-action')));
      await settleAsync(tester, rounds: 20);
      expect(await storage.stat(p('Folien.onf')), isNotNull);
    });
  }, skip: skip);

  group('in the editor', () {
    late Harness h;
    late FakeFileExchange exchange;

    setUp(() => exchange = FakeFileExchange());

    Future<void> start(WidgetTester tester) async {
      h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h, exchange: exchange);
    }

    testWidgets('the pages of a PDF are added after the page in view', (
      tester,
    ) async {
      await start(tester);
      exchange.nextPdf = pickOf(
        'Folien.pdf',
        makePdf([(595, 842), (300, 200)]),
      );
      await chooseFromMenu(tester, 'Insert PDF pages');
      await settleAsync(tester);
      expect(
        find.text('Add the 2 pages of “Folien.pdf” after page 1?'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('insert-pdf-action')));
      await settleAsync(tester, rounds: 4);
      await settleSave(tester);
      final read = await h.storage.read(notePath);
      final doc = documentOf(read.bytes);
      expect(doc.pages, hasLength(3));
      expect(assetsOf(doc, 1).single.pdfPage, 1);
      expect(assetsOf(doc, 2).single.pdfPage, 2);
      expect(doc.pages[1].content!.width, pointsToCoord(595));
      expect(doc.pages[2].content!.width, pointsToCoord(300));
      expect(assetsOf(doc, 0), isEmpty);
    });

    testWidgets('cancelling adds nothing', (tester) async {
      await start(tester);
      exchange.nextPdf = pickOf('Folien.pdf', makePdf([(595, 842)]));
      await chooseFromMenu(tester, 'Insert PDF pages');
      await settleAsync(tester);
      await tester.tap(find.text('Cancel'));
      await settleAsync(tester, rounds: 3);
      expect(undoEnabled(tester), isFalse);
    });

    testWidgets('a file that is no PDF is refused with a message', (
      tester,
    ) async {
      await start(tester);
      exchange.nextPdf = pickOf(
        'x.pdf',
        Uint8List.fromList([1, 2, 3, 4, 5, 6]),
      );
      await chooseFromMenu(tester, 'Insert PDF pages');
      await settleAsync(tester);
      expect(find.text('This file is not a PDF.'), findsOneWidget);
      expect(undoEnabled(tester), isFalse);
    });
  }, skip: skip);
}
