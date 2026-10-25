// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/pdf/pdf_engine.dart';

import 'pdf_helpers.dart';

void main() {
  final hasPdfium = setUpPdfium();
  final skip = !hasPdfium;

  test('a length in points is 25.4/72 mm in coord units', () {
    expect(pointsToCoord(72), 2540);
    expect(pointsToCoord(595), 20990);
    expect(pointsToCoord(0), 1);
  });

  test('only a file that starts with the marker is a PDF', () {
    expect(looksLikePdf(makePdf([(100, 100)])), isTrue);
    expect(
      looksLikePdf(Uint8List.fromList([0x20, 0x25, 0x50, 0x44, 0x46, 0x2D])),
      isFalse,
    );
    expect(looksLikePdf(Uint8List(3)), isFalse);
  });

  testWidgets('the pages and their sizes are read', (tester) async {
    await tester.runAsync(() async {
      final info = await readPdf(
        makePdf([(595, 842), (300, 200)], rotate: [null, 90]),
      );
      expect(info.pageCount, 2);
      expect(info.pagePoints[0].width, closeTo(595, 0.5));
      expect(info.pagePoints[0].height, closeTo(842, 0.5));
      // The rotation of the page is applied (Section 9.4.4).
      expect(info.pagePoints[1].width, closeTo(200, 0.5));
      expect(info.pagePoints[1].height, closeTo(300, 0.5));
      expect(info.pageSizes[0].width, pointsToCoord(595));
    });
  }, skip: skip);

  testWidgets('the CropBox, inside the MediaBox, is the visible area', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final info = await readPdf(
        makePdf(
          [(600, 800), (600, 800)],
          cropBoxes: [
            [100, 100, 400, 500],
            // Reaching out of the MediaBox: cut to it.
            [-50, 0, 300, 900],
          ],
        ),
      );
      expect(info.pagePoints[0].width, closeTo(300, 0.5));
      expect(info.pagePoints[0].height, closeTo(400, 0.5));
      expect(info.pagePoints[1].width, closeTo(300, 0.5));
      expect(info.pagePoints[1].height, closeTo(800, 0.5));
    });
  }, skip: skip);

  testWidgets('files that are no PDF or are damaged are refused', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await expectLater(
        readPdf(Uint8List.fromList([1, 2, 3, 4, 5, 6])),
        throwsA(
          isA<PdfReadException>().having(
            (e) => e.problem,
            'problem',
            PdfProblem.notPdf,
          ),
        ),
      );
      final pdf = makePdf([(100, 100)]);
      await expectLater(
        readPdf(Uint8List.fromList([...pdf.sublist(0, 20)])),
        throwsA(
          isA<PdfReadException>().having(
            (e) => e.problem,
            'problem',
            PdfProblem.damaged,
          ),
        ),
      );
    });
  }, skip: skip);

  testWidgets('a page is drawn on white, scaled to the size asked for', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final pages = await PdfPages.open(makePdf([(200, 100)]));
      expect(pages, isNotNull);
      expect(pages!.pageCount, 1);
      final image = await pages.render(1, 400, 100);
      expect(image, isNotNull);
      expect([image!.width, image.height], [400, 100]);
      final data = (await image.toByteData())!;
      // A pixel at the top right is paper (white); the red box is at the
      // bottom left of the page.
      int pixel(int x, int y) {
        final o = (y * 400 + x) * 4;
        return (data.getUint8(o) << 16) |
            (data.getUint8(o + 1) << 8) |
            data.getUint8(o + 2);
      }

      expect(pixel(390, 5), 0xFFFFFF);
      // Not everything is white: the filled rectangle is drawn.
      var colored = 0;
      for (var y = 0; y < 100; y += 4) {
        for (var x = 0; x < 400; x += 4) {
          if (pixel(x, y) != 0xFFFFFF) colored++;
        }
      }
      expect(colored, greaterThan(50));
      expect(await pages.render(2, 10, 10), isNull);
      await pages.dispose();
    });
  }, skip: skip);
}
