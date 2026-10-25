// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/image_import.dart';

import 'image_helpers.dart';

/// The start of a JPEG with an EXIF block that has [orientation].
Uint8List jpegWithOrientation(int orientation, {bool little = false}) {
  Uint8List u16(int v) => little
      ? Uint8List.fromList([v & 255, v >> 8])
      : Uint8List.fromList([v >> 8, v & 255]);
  Uint8List u32(int v) => little
      ? Uint8List.fromList([v & 255, 0, 0, 0])
      : Uint8List.fromList([0, 0, 0, v]);
  final tiff = [
    ...(little ? [0x49, 0x49] : [0x4D, 0x4D]),
    ...u16(42),
    ...u32(8),
    ...u16(1),
    ...u16(0x0112),
    ...u16(3),
    ...u32(1),
    ...u16(orientation),
    0,
    0,
    ...u32(0),
  ];
  final body = [0x45, 0x78, 0x69, 0x66, 0, 0, ...tiff];
  final length = body.length + 2;
  return Uint8List.fromList([
    0xFF,
    0xD8,
    0xFF,
    0xE1,
    length >> 8,
    length & 255,
    ...body,
    0xFF,
    0xD9,
  ]);
}

/// A PNG header that claims a size, without any pixel data.
Uint8List pngHeader(int w, int h) {
  final d = ByteData(33);
  const sig = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  for (var i = 0; i < 8; i++) {
    d.setUint8(i, sig[i]);
  }
  d.setUint32(8, 13);
  for (var i = 0; i < 4; i++) {
    d.setUint8(12 + i, 'IHDR'.codeUnitAt(i));
  }
  d.setUint32(16, w);
  d.setUint32(20, h);
  d.setUint8(24, 8);
  d.setUint8(25, 6);
  return d.buffer.asUint8List();
}

final gif = base64Decode(
  'R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7',
);

void main() {
  test('the format comes from the first bytes, not the name', () {
    expect(sniffImageFormat(pngHeader(1, 1)), 'png');
    expect(sniffImageFormat(jpegWithOrientation(1)), 'jpg');
    expect(
      sniffImageFormat(
        Uint8List.fromList([
          ...'RIFF'.codeUnits,
          0,
          0,
          0,
          0,
          ...'WEBPVP8 '.codeUnits,
        ]),
      ),
      'webp',
    );
    expect(sniffImageFormat(gif), isNull);
    expect(sniffImageFormat(Uint8List(0)), isNull);
  });

  test('the EXIF orientation of a JPEG is read in both byte orders', () {
    for (final little in [false, true]) {
      for (var o = 1; o <= 8; o++) {
        expect(jpegExifOrientation(jpegWithOrientation(o, little: little)), o);
      }
    }
    expect(jpegExifOrientation(jpegWithOrientation(9)), 1);
    expect(jpegExifOrientation(Uint8List.fromList([1, 2, 3])), 1);
    expect(
      jpegExifOrientation(
        Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE1, 0, 9, 1]),
      ),
      1,
    );
  });

  test(
    'a new image is as large as it is, but fits the page and stays on it',
    () {
      // 200 x 100 pixels at 96 dpi: 5292 x 2646 coord units.
      final small = placeImage(
        pixelWidth: 200,
        pixelHeight: 100,
        pageWidth: 21000,
        pageHeight: 29700,
        centerX: 10500,
        centerY: 10000,
      );
      expect(small.width, closeTo(5292, 2));
      expect(small.height, closeTo(2646, 2));
      expect(small.x + small.width / 2, closeTo(10500, 2));
      // A big photo is scaled to 60% of the page width.
      final big = placeImage(
        pixelWidth: 4000,
        pixelHeight: 3000,
        pageWidth: 21000,
        pageHeight: 29700,
        centerX: 10500,
        centerY: 10000,
      );
      expect(big.width, closeTo(12600, 2));
      expect(big.width / big.height, closeTo(4 / 3, 0.001));
      // A tall one is limited by the height.
      final tall = placeImage(
        pixelWidth: 100,
        pixelHeight: 20000,
        pageWidth: 21000,
        pageHeight: 29700,
        centerX: 10500,
        centerY: 10000,
      );
      expect(tall.height, closeTo(17820, 2));
      // Centered at a corner, it is moved back onto the page.
      final corner = placeImage(
        pixelWidth: 200,
        pixelHeight: 100,
        pageWidth: 21000,
        pageHeight: 29700,
        centerX: 0,
        centerY: 29700,
      );
      expect(corner.x, 0);
      expect(corner.y + corner.height, 29700);
    },
  );

  group('prepareImage', () {
    testWidgets('a PNG is embedded as it is', (tester) async {
      final png = await makePng(tester, 40, 20);
      final r = await tester.runAsync(() => prepareImage(png));
      expect(r, isA<ImageReady>());
      final ready = r! as ImageReady;
      expect(ready.bytes, png);
      expect(ready.extension, 'png');
      expect([ready.width, ready.height], [40, 20]);
    });

    testWidgets('another format is converted to PNG', (tester) async {
      final r = await tester.runAsync(() => prepareImage(gif));
      expect(r, isA<ImageReady>());
      final ready = r! as ImageReady;
      expect(ready.extension, 'png');
      expect(sniffImageFormat(ready.bytes), 'png');
      expect([ready.width, ready.height], [1, 1]);
    });

    testWidgets('a file that is no image is refused', (tester) async {
      final r = await tester.runAsync(
        () => prepareImage(Uint8List.fromList(utf8.encode('hello world'))),
      );
      expect((r! as ImageRejected).problem, ImageProblem.unsupported);
      final empty = await tester.runAsync(() => prepareImage(Uint8List(0)));
      expect((empty! as ImageRejected).problem, ImageProblem.unreadable);
    });

    testWidgets('a damaged PNG is refused', (tester) async {
      final png = await makePng(tester, 10, 10);
      final cut = Uint8List.sublistView(png, 0, 40);
      final r = await tester.runAsync(() => prepareImage(cut));
      expect(r, isA<ImageRejected>());
    });

    testWidgets('the size limit is checked before decoding', (tester) async {
      final r = await tester.runAsync(
        () => prepareImage(pngHeader(20000, 20000)),
      );
      expect((r! as ImageRejected).problem, ImageProblem.tooLarge);
    });
  });
}
