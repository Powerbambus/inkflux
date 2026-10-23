// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
// Generates the synthetic files in testdata/onf/ by assembling the ZIP parts
// by hand from the spec's Appendix C vectors, independently of the writer in
// lib/. Run from packages/onf_format: dart run tool/make_synthetic_corpus.dart
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:onf_format/onf_format.dart' show sha256Hex;

const endChunk = '02 00 00 00 00 00';
const vectors = [
  '01 00 1E 00 00 00 01 00 00 00 00 00 00 FF 00 00 64 00 0C 00 02 00 02 00 00 00 A0 9C 01 90 4E FE 03 08 06 00',
  '01 00 28 00 00 00 02 00 00 00 00 00 00 FF 01 00 64 00 10 00 01 00 02 00 00 00 00 88 B7 C5 9E 01 00 00 A0 9C 01 90 4E 90 03 00 08 06 04 08',
  '03 00 24 00 00 00 03 00 00 00 FF 00 00 FF 00 00 64 00 00 00 02 00 01 00 04 29 00 00 02 3A 00 00 B8 0B 00 00 DC 05 00 00 94 11',
  '03 00 2C 00 00 00 04 00 00 00 00 00 00 66 03 00 90 01 10 00 03 00 01 88 B7 C5 9E 01 00 00 02 00 04 29 00 00 02 3A 00 00 70 17 00 00 B8 0B 00 00 28 23',
  '03 00 22 00 00 00 05 00 00 00 00 00 00 FF 00 00 64 00 00 00 01 00 03 00 0C FE FF FF D0 07 00 00 E8 03 00 00 18 FC FF FF',
  '03 00 2A 00 00 00 06 00 00 00 00 00 00 FF 02 00 96 00 00 00 01 00 04 00 88 13 00 00 88 13 00 00 40 1F 00 00 88 13 00 00 64 19 00 00 4C 1D 00 00',
  '01 00 1D 00 00 00 07 00 00 00 00 00 00 FF 01 00 64 00 6C 00 01 00 02 00 00 00 D0 0F A0 1F FE 03 14 0A 00',
];

// A 1x1 pixel PNG image.
const tinyPng =
    '89 50 4E 47 0D 0A 1A 0A 00 00 00 0D 49 48 44 52 00 00 00 01 00 00 00 01 08 06 00 00 00 1F 15 C4 89 00 00 00 0D 49 44 41 54 78 9C 63 F8 CF C0 F0 1F 00 05 00 01 FF 89 99 3D 1D 00 00 00 00 49 45 4E 44 AE 42 60 82';

List<int> hex(String s) => [
  for (final p in s.split(RegExp(r'\s+')))
    if (p.isNotEmpty) int.parse(p, radix: 16),
];

List<int> strokes(List<String> chunks) =>
    hex('4F 4E 46 53 02 00 00 00 ${chunks.join(' ')} $endChunk');

List<int> json(Object? v) => utf8.encode(jsonEncode(v));

Map<String, Object?> manifest(String title, List<Map<String, Object?>> pages) =>
    {
      'onf_version': '0.5.0',
      'generator': 'inkflux synthetic corpus',
      'title': title,
      'created_at': '2026-06-14T10:32:00.000Z',
      'modified_at': '2026-06-14T12:15:00.000Z',
      'pages': pages,
    };

Map<String, Object?> meta(
  Map<String, Object?> background, {
  List<Object?> texts = const [],
  List<Object?> assets = const [],
}) => {
  'width': 21000,
  'height': 29700,
  'background': background,
  'text_objects': texts,
  'assets': assets,
};

void write(String name, Map<String, List<int>> files) {
  final a = Archive();
  final modified = DateTime.utc(2026, 6, 14, 12, 15);
  files.forEach((n, data) {
    final f = n.endsWith('/')
        ? ArchiveFile.directory(n)
        : ArchiveFile.bytes(n, data);
    f.lastModTime = modified.millisecondsSinceEpoch ~/ 1000;
    if (n.endsWith('.bin') || n.startsWith('assets/')) {
      f.compression = CompressionType.none;
    }
    a.add(f);
  });
  File('../../testdata/onf/$name')
      .writeAsBytesSync(ZipEncoder().encode(a, modified: modified));
}

void main() {
  const blank = {'type': 'blank', 'color': '#FFFFFFFF'};
  write('synthetic-minimal.onf', {
    'manifest.json': json(
      manifest('Minimal', [
        {'id': 'p00001', 'order': 1},
      ]),
    ),
    'pages/p00001/meta.json': json(meta(blank)),
    'pages/p00001/strokes.bin': strokes([]),
    'assets/': [],
  });

  write('synthetic-vectors.onf', {
    'manifest.json': json(
      manifest('Spec vectors', [
        {'id': 'p00001', 'order': 2},
        {'id': 'p00002', 'order': 1},
      ]),
    ),
    'pages/p00001/meta.json': json(
      meta(
        {
          'type': 'ruled',
          'color': '#FFFFFFFF',
          'foreground_color': '#336699FF',
          'spacing': 800,
          'top_margin': 2000,
          'line_width': 10,
        },
        texts: [
          {
            'id': 't00001',
            'layer': 2,
            'x': 5000,
            'y': 3000,
            'width': 8000,
            'height': 4000,
            'content': 'This is a text object.\nThis is a second line.',
            'font_family': 'Helvetica',
            'generic_family': 'sans-serif',
            'font_size': 423,
            'color': '#000000FF',
            'bold': false,
            'italic': false,
            'spans': [
              {'start': 0, 'end': 4, 'bold': true},
              {'start': 10, 'end': 21, 'color': '#FF0000FF', 'underline': true},
            ],
            'created_at': 1781433600000,
          },
        ],
      ),
    ),
    'pages/p00001/strokes.bin': strokes(vectors),
    'pages/p00002/meta.json': json(
      meta({
        'type': 'dotted',
        'color': '#FFFFFFFF',
        'foreground_color': '#000000FF',
        'spacing': 500,
      }),
    ),
    'pages/p00002/strokes.bin': strokes([]),
    'assets/': [],
  });

  final png = hex(tinyPng);
  final hash = sha256Hex(png);
  write('synthetic-asset.onf', {
    'manifest.json': json(
      manifest('With image', [
        {'id': 'p00001', 'order': 1},
      ]),
    ),
    'pages/p00001/meta.json': json(
      meta(
        {
          'type': 'grid',
          'color': '#FFFFF0FF',
          'foreground_color': '#000000FF',
          'spacing': 500,
        },
        assets: [
          {
            'id': 'a00001',
            'layer': 1,
            'hash': hash,
            'extension': 'png',
            'x': 1000,
            'y': 1000,
            'width': 4000,
            'height': 4000,
            'crop': {'x': 0, 'y': 0, 'width': 1, 'height': 1},
          },
        ],
      ),
    ),
    'pages/p00001/strokes.bin': strokes([vectors[1]]),
    'assets/': [],
    'assets/$hash.png': png,
    'thumbnail.png': png,
  });
}
