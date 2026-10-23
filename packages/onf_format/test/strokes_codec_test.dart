// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:onf_format/onf_format.dart';
import 'package:test/test.dart';

import 'helpers.dart';

/// Appendix C test vectors: complete chunks including the 6-byte frame.
const v1 =
    '01 00 1E 00 00 00 01 00 00 00 00 00 00 FF 00 00 64 00 0C 00 02 00 02 00 00 00 A0 9C 01 90 4E FE 03 08 06 00';
const v2 =
    '01 00 28 00 00 00 02 00 00 00 00 00 00 FF 01 00 64 00 10 00 01 00 02 00 00 00 00 88 B7 C5 9E 01 00 00 A0 9C 01 90 4E 90 03 00 08 06 04 08';
const v3 =
    '03 00 24 00 00 00 03 00 00 00 FF 00 00 FF 00 00 64 00 00 00 02 00 01 00 04 29 00 00 02 3A 00 00 B8 0B 00 00 DC 05 00 00 94 11';
const v4 =
    '03 00 2C 00 00 00 04 00 00 00 00 00 00 66 03 00 90 01 10 00 03 00 01 88 B7 C5 9E 01 00 00 02 00 04 29 00 00 02 3A 00 00 70 17 00 00 B8 0B 00 00 28 23';
const v5 =
    '03 00 22 00 00 00 05 00 00 00 00 00 00 FF 00 00 64 00 00 00 01 00 03 00 0C FE FF FF D0 07 00 00 E8 03 00 00 18 FC FF FF';
const v6 =
    '03 00 2A 00 00 00 06 00 00 00 00 00 00 FF 02 00 96 00 00 00 01 00 04 00 88 13 00 00 88 13 00 00 40 1F 00 00 88 13 00 00 64 19 00 00 4C 1D 00 00';
const v7 =
    '01 00 1D 00 00 00 07 00 00 00 00 00 00 FF 01 00 64 00 6C 00 01 00 02 00 00 00 D0 0F A0 1F FE 03 14 0A 00';

const black = OnfColor(0x000000FF);

final expected = <String, OnfInk>{
  v1: OnfStroke(
    strokeId: 1,
    color: black,
    toolType: 0,
    baseWidth: 100,
    layer: 2,
    noPressure: true,
    noTimestamp: true,
    samples: const [
      OnfSample(x: 10000, y: 5000, pressure: 255),
      OnfSample(x: 10004, y: 5003, pressure: 255),
    ],
  ),
  v2: OnfStroke(
    strokeId: 2,
    color: black,
    toolType: 1,
    baseWidth: 100,
    layer: 1,
    createdAt: 1781433600000,
    samples: const [
      OnfSample(x: 10000, y: 5000, pressure: 200, timestamp: 0),
      OnfSample(x: 10004, y: 5003, pressure: 202, timestamp: 8),
    ],
  ),
  v3: const OnfShape(
    strokeId: 3,
    color: OnfColor(0xFF0000FF),
    toolType: 0,
    baseWidth: 100,
    layer: 2,
    geometry: OnfEllipse(
      cx: 10500,
      cy: 14850,
      rx: 3000,
      ry: 1500,
      rotation: 4500,
    ),
  ),
  v4: const OnfShape(
    strokeId: 4,
    color: OnfColor(0x00000066),
    toolType: 3,
    baseWidth: 400,
    layer: 3,
    createdAt: 1781433600001,
    geometry: OnfRectangle(
      cx: 10500,
      cy: 14850,
      width: 6000,
      height: 3000,
      rotation: 9000,
    ),
  ),
  v5: const OnfShape(
    strokeId: 5,
    color: black,
    toolType: 0,
    baseWidth: 100,
    layer: 1,
    geometry: OnfLine(x1: -500, y1: 2000, x2: 1000, y2: -1000),
  ),
  v6: const OnfShape(
    strokeId: 6,
    color: black,
    toolType: 2,
    baseWidth: 150,
    layer: 1,
    geometry: OnfTriangle(
      x1: 5000,
      y1: 5000,
      x2: 8000,
      y2: 5000,
      x3: 6500,
      y3: 7500,
    ),
  ),
  v7: OnfStroke(
    strokeId: 7,
    color: black,
    toolType: 1,
    baseWidth: 100,
    layer: 1,
    noPressure: true,
    noTimestamp: true,
    noTaperStart: true,
    noTaperEnd: true,
    samples: const [
      OnfSample(x: 1000, y: 2000, pressure: 255),
      OnfSample(x: 1010, y: 2005, pressure: 255),
    ],
  ),
};

void main() {
  group('Appendix C vectors', () {
    expected.forEach((hex, ink) {
      final name = 'vector ${hex.substring(0, 8)} id ${ink.strokeId}';
      test('$name decodes', () {
        expect(decodeStrokes(strokesFile([hex])), [ink]);
      });
      test('$name encodes to the same bytes', () {
        final out = encodeStrokes([ink]);
        expect(out, strokesFile([hex, endChunk]));
      });
    });

    test('C.3: NO_TIMESTAMP saves one byte per sample', () {
      OnfStroke s({required bool noTime}) => OnfStroke(
        strokeId: 1,
        color: black,
        toolType: 0,
        baseWidth: 100,
        layer: 1,
        noTimestamp: noTime,
        samples: [
          for (var i = 0; i < 3; i++)
            OnfSample(x: i, y: i, pressure: 10, timestamp: noTime ? null : i),
        ],
      );
      final withTs = encodeStrokes([s(noTime: false)]).length;
      final without = encodeStrokes([s(noTime: true)]).length;
      expect(withTs - without, 3);
    });
  });

  group('tilt and azimuth round trip', () {
    test('delta coded and restored', () {
      final stroke = OnfStroke(
        strokeId: 9,
        color: black,
        toolType: 0,
        baseWidth: 50,
        layer: 4,
        hasTilt: true,
        hasAzimuth: true,
        samples: const [
          OnfSample(
            x: -5,
            y: 7,
            pressure: 0,
            timestamp: 0,
            tiltX: -90,
            tiltY: 90,
            azimuth: 35999,
          ),
          OnfSample(
            x: 2147483647,
            y: -2147483648,
            pressure: 255,
            timestamp: 4294967295,
            tiltX: 90,
            tiltY: -90,
            azimuth: 0,
          ),
        ],
      );
      expect(decodeStrokes(encodeStrokes([stroke])), [stroke]);
    });
  });

  group('chunk parsing rules (Section 7.3.2)', () {
    PageFormatException? failure(Uint8List data) {
      try {
        decodeStrokes(data);
        return null;
      } on PageFormatException catch (e) {
        return e;
      }
    }

    test('missing END chunk is valid', () {
      expect(decodeStrokes(strokesFile([v1])), hasLength(1));
    });

    test('empty body after header is valid', () {
      expect(decodeStrokes(strokesFile([])), isEmpty);
    });

    test('bytes after END are ignored', () {
      expect(
        decodeStrokes(strokesFile([v1, endChunk, 'DE AD BE EF'])),
        hasLength(1),
      );
    });

    test('END with a body is accepted', () {
      expect(
        decodeStrokes(strokesFile([v1, '02 00 02 00 00 00 AA BB'])),
        hasLength(1),
      );
    });

    test('unknown chunk types are skipped', () {
      final warnings = <String>[];
      final ink = decodeStrokes(
        strokesFile(['34 12 03 00 00 00 01 02 03', v1]),
        warn: (s, m) => warnings.add(s),
      );
      expect(ink, hasLength(1));
      expect(warnings, contains('10.5.2'));
    });

    test('incorrect magic', () {
      final d = strokesFile([v1]);
      d[0] = 0;
      expect(failure(d)?.section, '7.2');
    });

    test('version other than 2 and version 0', () {
      final d = strokesFile([v1]);
      d[4] = 1;
      expect(failure(d)?.message, contains('version mismatch'));
      d[4] = 0;
      expect(failure(d)?.message, contains('version 0'));
    });

    test('non-zero reserved bytes are ignored', () {
      final d = strokesFile([v1]);
      d[6] = 1;
      d[7] = 2;
      expect(decodeStrokes(d), hasLength(1));
    });

    test('1 to 5 trailing bytes', () {
      for (var n = 1; n <= 5; n++) {
        final d = strokesFile([v1, List.filled(n, '00').join(' ')]);
        expect(failure(d)?.section, '7.3.2', reason: '$n bytes');
      }
    });

    test('chunk_length beyond the data', () {
      expect(failure(strokesFile(['01 00 FF 00 00 00 00']))?.section, '7.3.2');
    });

    test('duplicate stroke_id across STROKE and SHAPE', () {
      // v1 has id 1; build a line shape with id 1.
      final dup = v5.replaceFirst('05 00 00 00', '01 00 00 00');
      expect(failure(strokesFile([v1, dup]))?.message, contains('duplicate'));
    });

    test('sample_count 0, base_width 0, layer 0', () {
      // sample_count at body offset 16 (frame 6 + 16 = index 22).
      expect(
        failure(
          strokesFile([
            _patch(v1, 22, [0, 0, 0, 0]),
          ]),
        ),
        isNotNull,
      );
      expect(
        failure(
          strokesFile([
            _patch(v1, 16, [0, 0]),
          ]),
        )?.message,
        contains('base_width'),
      );
      expect(
        failure(
          strokesFile([
            _patch(v1, 20, [0, 0]),
          ]),
        )?.section,
        '5.6',
      );
    });

    test('sample_count larger than the body can hold', () {
      expect(
        failure(
          strokesFile([
            _patch(v1, 22, [0xFF, 0xFF, 0xFF, 0x7F]),
          ]),
        )?.message,
        contains('sample_count'),
      );
    });

    test('samples running out of data', () {
      // Claim 3 samples but only 2 are present; length fits min-size check.
      final d = strokesFile([
        _patch(v1, 22, [3, 0, 0, 0]),
      ]);
      expect(failure(d), isNotNull);
    });

    test('bytes after the last sample are ignored', () {
      // Extend v1's chunk_length by one trailing byte.
      final longer = _patch('$v1 99', 2, [0x1F]);
      expect(decodeStrokes(strokesFile([longer])), hasLength(1));
    });

    test('STROKE body shorter than header', () {
      expect(
        failure(strokesFile(['01 00 04 00 00 00 00 00 00 00']))?.section,
        '7.3.2',
      );
    });

    test('tool type 4 is skipped but still checked', () {
      final removed = _patch(v1, 14, [4, 0]);
      expect(decodeStrokes(strokesFile([removed])), isEmpty);
      final broken = _patch(removed, 22, [0, 0, 0, 0]);
      expect(failure(strokesFile([broken])), isNotNull);
    });

    test('unknown tool type falls back with a warning', () {
      final warnings = <String>[];
      final unknown = _patch(v1, 14, [9, 0]);
      final ink = decodeStrokes(
        strokesFile([unknown]),
        warn: (s, m) => warnings.add(s),
      );
      expect(ink.single.toolType, 9);
      expect(warnings, contains('7.4.2'));
    });

    test('unknown shape type is skipped', () {
      // shape_type at body offset 16 -> frame 6 + 16.
      final unknown = _patch(v5, 22, [9, 0]);
      expect(decodeStrokes(strokesFile([unknown, v1])), hasLength(1));
    });

    test('shape rules: truncated params, zero radius, rotation', () {
      // chop the last 4 bytes of the line (and its chunk_length)
      final short = _patch(v5.split(' ').sublist(0, 36).join(' '), 2, [0x1E]);
      expect(failure(strokesFile([short]))?.section, '7.3.2');
      // ellipse rx = 0 (params start at 6 + 18 = 24; rx at +8)
      expect(
        failure(
          strokesFile([
            _patch(v3, 32, [0, 0, 0, 0]),
          ]),
        )?.section,
        '7.9.4',
      );
      // rotation 36000 = 0x8CA0 at params +16
      expect(
        failure(
          strokesFile([
            _patch(v3, 40, [0xA0, 0x8C]),
          ]),
        )?.section,
        '7.9.6',
      );
    });

    test('accumulated value out of range', () {
      // Tilt 91: stroke with HAS_TILT.
      final bad = OnfStroke(
        strokeId: 1,
        color: black,
        toolType: 0,
        baseWidth: 1,
        layer: 1,
        hasTilt: true,
        noTimestamp: true,
        samples: const [
          OnfSample(x: 0, y: 0, pressure: 0, tiltX: 90, tiltY: 0),
        ],
      );
      final bytes = encodeStrokes([bad]);
      // raise tilt_x delta: zigzag(91)=182 -> 0xB6 0x01 would change length,
      // so instead drive pressure above 255 using an accumulating pair.
      expect(decodeStrokes(bytes), hasLength(1));
      final overflow = strokesFile([
        '01 00 18 00 00 00 01 00 00 00 00 00 00 FF 00 00 01 00 08 00 01 00 01 00 00 00 '
            '00 00 FE 07', // pressure delta zigzag 1022 = +511 -> 511 > 255
      ]);
      expect(failure(overflow)?.section, '7.5.2');
    });

    test('non-canonical varint inside a sample', () {
      final bad = strokesFile([
        '01 00 18 00 00 00 01 00 00 00 00 00 00 FF 00 00 01 00 08 00 01 00 01 00 00 00 '
            '80 00 00 00',
      ]);
      expect(failure(bad)?.section, '2.3.2');
    });
  });
}

String _patch(String hex, int index, List<int> bytes) {
  final parts = hex.split(' ');
  for (var i = 0; i < bytes.length; i++) {
    parts[index + i] = bytes[i].toRadixString(16).toUpperCase().padLeft(2, '0');
  }
  return parts.join(' ');
}
