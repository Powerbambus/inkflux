// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:onf_format/onf_format.dart';
import 'package:test/test.dart';

void main() {
  group('zigzag + varint test vectors (Appendix A.3, Example 6)', () {
    // signed delta, zigzag value, LEB128 bytes
    final zigzagVectors = <(int, int, List<int>)>[
      (0, 0, [0x00]),
      (-1, 1, [0x01]),
      (1, 2, [0x02]),
      (-2, 3, [0x03]),
      (2, 4, [0x04]),
      (-64, 127, [0x7F]),
      (64, 128, [0x80, 0x01]),
      (-128, 255, [0xFF, 0x01]),
      (128, 256, [0x80, 0x02]),
      (10000, 20000, [0xA0, 0x9C, 0x01]),
      (-500, 999, [0xE7, 0x07]),
      (2147483647, 4294967294, [0xFE, 0xFF, 0xFF, 0xFF, 0x0F]),
      (-2147483648, 4294967295, [0xFF, 0xFF, 0xFF, 0xFF, 0x0F]),
      (4294967295, 8589934590, [0xFE, 0xFF, 0xFF, 0xFF, 0x1F]),
      (-4294967295, 8589934589, [0xFD, 0xFF, 0xFF, 0xFF, 0x1F]),
    ];
    for (final (signed, zz, bytes) in zigzagVectors) {
      test('delta $signed', () {
        expect(zigzagEncode(signed), zz);
        expect(zigzagDecode(zz), signed);
        final out = <int>[];
        encodeVarint(zz, out);
        expect(out, bytes);
        final r = decodeVarint(bytes, 0);
        expect(r.value, zz);
        expect(r.next, bytes.length);
      });
    }

    test('mapping table of A.1', () {
      const table = {0: 0, -1: 1, 1: 2, -2: 3, 2: 4, -3: 5, 3: 6};
      table.forEach((s, u) {
        expect(zigzagEncode(s), u);
        expect(zigzagDecode(u), s);
      });
    });

    final plainVectors = <(int, List<int>)>[
      (0, [0x00]),
      (1, [0x01]),
      (127, [0x7F]),
      (128, [0x80, 0x01]),
      (255, [0xFF, 0x01]),
      (10000, [0x90, 0x4E]),
      (20000, [0xA0, 0x9C, 0x01]),
      (4294967295, [0xFF, 0xFF, 0xFF, 0xFF, 0x0F]),
    ];
    for (final (value, bytes) in plainVectors) {
      test('plain varint $value', () {
        final out = <int>[];
        encodeVarint(value, out, max: varintMaxTimestamp);
        expect(out, bytes);
        expect(decodeVarint(bytes, 0, max: varintMaxTimestamp).value, value);
      });
    }
  });

  group('malformed varints (Appendix A.3)', () {
    final malformed = <(String, List<int>, int)>[
      ('non-canonical zero', [0x80, 0x00], varintMax),
      ('non-canonical one', [0x81, 0x80, 0x00], varintMax),
      ('2^33', [0x80, 0x80, 0x80, 0x80, 0x20], varintMax),
      ('2^32 as timestamp', [0x80, 0x80, 0x80, 0x80, 0x10], varintMaxTimestamp),
      ('continuation on fifth byte', [0x80, 0x80, 0x80, 0x80, 0x80], varintMax),
      ('data ends inside varint', [0x80], varintMax),
      ('empty data', <int>[], varintMax),
    ];
    for (final (name, bytes, max) in malformed) {
      test(name, () {
        expect(
          () => decodeVarint(bytes, 0, max: max),
          throwsA(isA<VarintException>()),
        );
      });
    }

    test('largest legal full-range value is accepted', () {
      final r = decodeVarint([0xFF, 0xFF, 0xFF, 0xFF, 0x1F], 0);
      expect(r.value, varintMax);
    });
  });

  test('encodeVarint rejects out-of-range values', () {
    expect(() => encodeVarint(-1, <int>[]), throwsRangeError);
    expect(() => encodeVarint(varintMax + 1, <int>[]), throwsRangeError);
    expect(
      () => encodeVarint(
        varintMaxTimestamp + 1,
        <int>[],
        max: varintMaxTimestamp,
      ),
      throwsRangeError,
    );
  });
}
