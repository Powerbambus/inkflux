// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
// Generates the synthetic files of the viewer milestone in testdata/onf/:
// one file per rendering topic (backgrounds, tools, shapes, text, images,
// layers) and files with deliberate faults. Strokes are encoded with the
// library's encodeStrokes; all content is made up (no real notes).
// Run from packages/onf_format: dart run tool/make_viewer_corpus.dart
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:onf_format/onf_format.dart';

import 'make_synthetic_corpus.dart' show hex, json, manifest, write;

const black = OnfColor(0x000000FF);

typedef Pt = (int x, int y, int pressure);

List<int> strokesBin(List<OnfInk> ink) => encodeStrokes(ink);

OnfStroke stroke(
  int id,
  int tool,
  OnfColor color,
  int width,
  List<Pt> pts, {
  int layer = 1,
  bool noPressure = false,
  bool noTaperStart = false,
  bool noTaperEnd = false,
  bool tilt = false,
}) => OnfStroke(
  strokeId: id,
  color: color,
  toolType: tool,
  baseWidth: width,
  layer: layer,
  noPressure: noPressure,
  noTaperStart: noTaperStart,
  noTaperEnd: noTaperEnd,
  hasTilt: tilt,
  hasAzimuth: tilt,
  samples: [
    for (var i = 0; i < pts.length; i++)
      OnfSample(
        x: pts[i].$1,
        y: pts[i].$2,
        pressure: noPressure ? 255 : pts[i].$3,
        timestamp: i * 8,
        tiltX: tilt ? 20 : null,
        tiltY: tilt ? -10 : null,
        azimuth: tilt ? 9000 : null,
      ),
  ],
);

OnfShape shape(
  int id,
  int tool,
  OnfColor color,
  int width,
  OnfShapeGeometry g, {
  int layer = 1,
}) => OnfShape(
  strokeId: id,
  color: color,
  toolType: tool,
  baseWidth: width,
  layer: layer,
  geometry: g,
);

/// A sine wave from [x0] to [x1] around [y], pressure ramping 0 to 255.
List<Pt> wave(
  int x0,
  int x1,
  int y,
  int amp,
  int n, {
  int Function(double t)? pressure,
}) => [
  for (var i = 0; i < n; i++)
    (
      x0 + ((x1 - x0) * i / (n - 1)).round(),
      y + (amp * sin(i / (n - 1) * 2 * pi * 2)).round(),
      pressure?.call(i / (n - 1)) ?? (255 * i / (n - 1)).round(),
    ),
];

Map<String, Object?> page(
  int w,
  int h,
  Map<String, Object?> background, {
  List<Object?> texts = const [],
  List<Object?> assets = const [],
}) => {
  'width': w,
  'height': h,
  'background': background,
  'text_objects': texts,
  'assets': assets,
};

Map<String, Object?> text(
  String id,
  int x,
  int y,
  int w,
  int h,
  String content, {
  int layer = 1,
  String family = 'Helvetica',
  String generic = 'sans-serif',
  int size = 423,
  String color = '#000000FF',
  bool bold = false,
  bool italic = false,
  List<Object?>? spans,
}) => {
  'id': id,
  'layer': layer,
  'x': x,
  'y': y,
  'width': w,
  'height': h,
  'content': content,
  'font_family': family,
  'generic_family': generic,
  'font_size': size,
  'color': color,
  'bold': bold,
  'italic': italic,
  'spans': ?spans,
};

Map<String, Object?> asset(
  String id,
  String hash,
  String ext,
  int x,
  int y,
  int w,
  int h, {
  int layer = 1,
  Map<String, int>? crop,
  int? pdfPage,
}) => {
  'id': id,
  'layer': layer,
  'hash': hash,
  'extension': ext,
  'x': x,
  'y': y,
  'width': w,
  'height': h,
  'crop': ?crop,
  'pdf_page': ?pdfPage,
};

Map<String, Object?> bg(
  String type,
  String color, {
  String? fg,
  int? spacing,
  int? topMargin,
  int? lineWidth,
}) => {
  'type': type,
  'color': color,
  'foreground_color': ?fg,
  'spacing': ?spacing,
  'top_margin': ?topMargin,
  'line_width': ?lineWidth,
};

List<int> file(String path) => File('tool/fixtures/$path').readAsBytesSync();

Map<String, List<int>> files(
  String title,
  List<(Map<String, Object?> meta, List<int> strokes)> pages, {
  Map<String, List<int>> assets = const {},
  String version = '0.5.0',
}) {
  final m = manifest(title, [
    for (var i = 0; i < pages.length; i++)
      {'id': 'p${(i + 1).toString().padLeft(5, '0')}', 'order': i + 1},
  ]);
  m['onf_version'] = version;
  return {
    'manifest.json': json(m),
    for (var i = 0; i < pages.length; i++) ...{
      'pages/p${(i + 1).toString().padLeft(5, '0')}/meta.json': json(
        pages[i].$1,
      ),
      'pages/p${(i + 1).toString().padLeft(5, '0')}/strokes.bin': pages[i].$2,
    },
    'assets/': [],
    for (final e in assets.entries) 'assets/${e.key}': e.value,
  };
}

void backgrounds() {
  const w = 12000;
  const h = 8000;
  final pages = [
    bg('blank', '#FFF8E7FF'),
    bg('ruled', '#FFFFFFFF', fg: '#1C64D9FF', spacing: 800, topMargin: 2000),
    bg('ruled', '#FFFFFFFF', fg: '#D9382BFF', spacing: 1000, lineWidth: 40),
    bg('grid', '#F4FFF4FF', fg: '#2F9E44FF', spacing: 500, topMargin: 1500),
    bg('dotted', '#FFFFFFFF', fg: '#000000FF', spacing: 600, topMargin: 1000),
    bg('blank', '#33AAFF80'),
  ];
  write(
    'synthetic-backgrounds.onf',
    files('Backgrounds', [
      for (final b in pages) (page(w, h, b), strokesBin([])),
    ]),
  );
}

void tools() {
  const ink = OnfColor(0x1A237EFF);
  final yellow = const OnfColor(0xFFEB3B66);
  final strokes = <OnfInk>[
    stroke(1, 0, black, 120, wave(1000, 9000, 1500, 300, 60)),
    stroke(
      2,
      1,
      ink,
      200,
      wave(1000, 9000, 3300, 300, 80, pressure: (t) => 200),
    ),
    stroke(
      3,
      1,
      ink,
      200,
      wave(1000, 9000, 5100, 300, 80, pressure: (t) => 200),
      noTaperStart: true,
    ),
    stroke(
      4,
      2,
      const OnfColor(0x303030FF),
      160,
      wave(1000, 9000, 6900, 300, 60),
    ),
    // Highlighters over the text of row 8 and crossing each other.
    stroke(5, 3, yellow, 700, [(1000, 8800, 255), (9000, 8800, 255)], layer: 2),
    stroke(6, 3, const OnfColor(0xFF4081B3), 900, [
      (3000, 8200, 255),
      (3000, 9800, 255),
    ], layer: 2),
    stroke(7, 3, const OnfColor(0x00E5FFB3), 900, [
      (2300, 9300, 255),
      (4200, 9300, 255),
    ], layer: 2),
    // Single-sample strokes: a filled circle of base_width (Section 7.8).
    for (var i = 0; i < 4; i++)
      stroke(10 + i, i, i == 3 ? yellow : black, 500, [
        (11500, 1500 + i * 1500, i == 2 ? 100 : 255),
      ]),
    // No pressure, with taper but fixed width.
    stroke(
      20,
      1,
      black,
      220,
      wave(10500, 14500, 8000, 250, 40),
      noPressure: true,
    ),
    // A translucent loop that crosses itself: one object, no double blending.
    stroke(21, 0, const OnfColor(0xD9382B80), 500, [
      for (var i = 0; i <= 40; i++)
        (
          12500 + (1800 * sin(i / 40 * 2 * pi)).round(),
          10200 + (1200 * sin(i / 40 * 4 * pi)).round(),
          255,
        ),
    ]),
    stroke(
      22,
      2,
      const OnfColor(0x2F9E44FF),
      200,
      wave(10500, 14500, 6600, 250, 30),
      tilt: true,
    ),
  ];
  write(
    'synthetic-tools.onf',
    files('Tools', [
      (
        page(
          16000,
          12000,
          bg('grid', '#FFFFFFFF', fg: '#000000FF', spacing: 1000),
          texts: [
            text(
              't00001',
              1000,
              8000,
              8000,
              700,
              'Highlighter over text',
              size: 423,
            ),
          ],
        ),
        strokesBin(strokes),
      ),
    ]),
  );
}

void shapes() {
  const red = OnfColor(0xD9382BFF);
  const blue = OnfColor(0x1C64D9FF);
  final ink = <OnfInk>[
    shape(
      1,
      0,
      black,
      100,
      const OnfEllipse(cx: 2500, cy: 2000, rx: 1800, ry: 1000, rotation: 3000),
    ),
    shape(
      2,
      0,
      blue,
      200,
      const OnfEllipse(cx: 6500, cy: 2000, rx: 1200, ry: 1200, rotation: 0),
    ),
    shape(
      3,
      0,
      red,
      150,
      const OnfRectangle(
        cx: 10500,
        cy: 2000,
        width: 3000,
        height: 1600,
        rotation: 1500,
      ),
    ),
    shape(
      4,
      0,
      black,
      300,
      const OnfLine(x1: 1000, y1: 4500, x2: 4000, y2: 5500),
    ),
    shape(
      5,
      0,
      black,
      600,
      const OnfLine(x1: 6000, y1: 5000, x2: 6000, y2: 5000),
    ),
    shape(
      6,
      0,
      blue,
      200,
      const OnfTriangle(
        x1: 9000,
        y1: 5800,
        x2: 12000,
        y2: 5800,
        x3: 10500,
        y3: 3800,
      ),
    ),
    shape(
      7,
      0,
      red,
      100,
      const OnfTriangle(
        x1: 1000,
        y1: 8000,
        x2: 3000,
        y2: 7500,
        x3: 5000,
        y3: 7000,
      ),
    ),
    // Translucent outline with sharp corners: joins must not double up.
    shape(
      8,
      0,
      const OnfColor(0x2F9E4480),
      700,
      const OnfTriangle(
        x1: 6500,
        y1: 9000,
        x2: 9500,
        y2: 9000,
        x3: 8000,
        y3: 6800,
      ),
    ),
    shape(
      9,
      1,
      const OnfColor(0x1A237EFF),
      250,
      const OnfRectangle(
        cx: 12500,
        cy: 8000,
        width: 2400,
        height: 1800,
        rotation: 0,
      ),
    ),
    shape(
      10,
      2,
      const OnfColor(0x303030FF),
      250,
      const OnfEllipse(cx: 2500, cy: 10500, rx: 1800, ry: 800, rotation: 9000),
    ),
    shape(
      11,
      3,
      const OnfColor(0xFFEB3B66),
      800,
      const OnfLine(x1: 5500, y1: 10500, x2: 11000, y2: 10500),
      layer: 2,
    ),
  ];
  write(
    'synthetic-shapes.onf',
    files('Shapes', [
      (
        page(
          14000,
          12000,
          bg('dotted', '#FFFFFFFF', fg: '#000000FF', spacing: 1000),
          texts: [text('t00001', 5800, 10200, 4000, 700, 'Highlighter shape')],
        ),
        strokesBin(ink),
      ),
    ]),
  );
}

void texts() {
  final texts = [
    text('t00001', 800, 800, 8000, 1200, 'Plain default text'),
    text(
      't00002',
      800,
      2200,
      8000,
      1200,
      'Bold italic text',
      bold: true,
      italic: true,
      color: '#1C64D9FF',
    ),
    text(
      't00003',
      800,
      3600,
      9000,
      2000,
      'Spans: bold, red underline, struck, large, mono',
      spans: [
        {'start': 7, 'end': 11, 'bold': true},
        {'start': 13, 'end': 24, 'color': '#D9382BFF', 'underline': true},
        {'start': 26, 'end': 32, 'strikethrough': true},
        {'start': 34, 'end': 39, 'font_size': 706},
        {
          'start': 41,
          'end': 45,
          'font_family': 'Courier New',
          'generic_family': 'monospace',
        },
      ],
    ),
    text(
      't00004',
      800,
      6000,
      5000,
      2600,
      'This text is long enough to wrap onto several lines inside its box.',
    ),
    text(
      't00005',
      6200,
      6000,
      4000,
      900,
      'Clipped at the bottom of the box\nsecond line\nthird line',
    ),
    text(
      't00006',
      800,
      9000,
      5000,
      1800,
      'Serif font',
      family: 'Times New Roman',
      generic: 'serif',
      size: 529,
    ),
    text(
      't00007',
      6200,
      9000,
      5000,
      1800,
      'Line one\nLine two\n',
      family: 'No Such Font Family',
      size: 353,
    ),
    text(
      't00008',
      800,
      11500,
      5000,
      1800,
      'Supercalifragilisticexpialidocious',
      size: 423,
    ),
    text(
      't00009',
      6200,
      11500,
      5000,
      1800,
      'Colour at 50%',
      color: '#000000FF',
      spans: [
        {'start': 0, 'end': 6, 'color': '#D9382B80'},
      ],
    ),
  ];
  write(
    'synthetic-text.onf',
    files('Text', [
      (
        page(
          12000,
          14000,
          bg('ruled', '#FFFFFFFF', fg: '#000000FF', spacing: 900)
            ..['top_margin'] = 500,
          texts: texts,
        ),
        strokesBin([]),
      ),
    ]),
  );
}

void images() {
  final png = file('pattern.png');
  final jpg = file('pattern.jpg');
  final webp = file('pattern.webp');
  final pdf = utf8.encode(
    '%PDF-1.4\n1 0 obj<</Type/Catalog/Pages 2 0 R>>endobj\n'
    '2 0 obj<</Type/Pages/Kids[3 0 R]/Count 1>>endobj\n'
    '3 0 obj<</Type/Page/Parent 2 0 R/MediaBox[0 0 200 200]>>endobj\n'
    'trailer<</Root 1 0 R/Size 4>>\n%%EOF\n',
  );
  final hp = sha256Hex(png);
  final hj = sha256Hex(jpg);
  final hw = sha256Hex(webp);
  final hd = sha256Hex(pdf);
  write(
    'synthetic-images.onf',
    files(
      'Images',
      [
        (
          page(
            14000,
            9000,
            bg('blank', '#FFFFFFFF'),
            assets: [
              asset('a00001', hp, 'png', 500, 500, 3600, 2400),
              asset('a00002', hj, 'jpg', 4600, 500, 3600, 2400),
              asset('a00003', hw, 'webp', 8700, 500, 3600, 2400),
              // Top right quarter of the image, stretched to a square.
              asset(
                'a00004',
                hp,
                'png',
                500,
                3600,
                2400,
                2400,
                crop: {'x': 120, 'y': 0, 'width': 120, 'height': 80},
              ),
              // Layer 2 asset above the layer 1 text.
              asset('a00005', hp, 'png', 4800, 3800, 3000, 2000, layer: 2),
            ],
            texts: [
              text(
                't00001',
                3600,
                4100,
                3500,
                1200,
                'Text under the layer 2 image',
              ),
            ],
          ),
          strokesBin([
            stroke(
              1,
              0,
              const OnfColor(0xD9382BFF),
              150,
              wave(500, 13000, 7500, 400, 60, pressure: (t) => 255),
            ),
          ]),
        ),
        (
          page(
            12000,
            12000,
            bg('grid', '#FFFFFFFF', fg: '#000000FF', spacing: 1000),
            assets: [
              asset('a00001', hd, 'pdf', 0, 0, 12000, 12000, pdfPage: 1),
            ],
          ),
          strokesBin([
            stroke(
              1,
              1,
              const OnfColor(0x1A237EFF),
              200,
              wave(1000, 11000, 6000, 1500, 70, pressure: (t) => 220),
            ),
          ]),
        ),
      ],
      assets: {
        '$hp.png': png,
        '$hj.jpg': jpg,
        '$hw.webp': webp,
        '$hd.pdf': pdf,
      },
    ),
  );
}

void layers() {
  const red = OnfColor(0xD9382BFF);
  const blue = OnfColor(0x1C64D9FF);
  // Chunks of layer 3 come before layer 1 in the file: the layer number, not
  // the file order, decides.
  final ink = <OnfInk>[
    stroke(1, 0, red, 900, [(1500, 1500, 255), (6500, 3500, 255)], layer: 3),
    stroke(2, 0, blue, 900, [(1500, 3500, 255), (6500, 1500, 255)], layer: 1),
    stroke(3, 3, const OnfColor(0xFFEB3B99), 1200, [
      (3000, 500, 255),
      (3000, 4500, 255),
    ], layer: 4),
  ];
  final png = file('pattern.png');
  final hp = sha256Hex(png);
  write(
    'synthetic-layers.onf',
    files(
      'Layers',
      [
        (
          page(
            8000,
            6000,
            bg('blank', '#FFFFFFFF'),
            texts: [
              text(
                't00001',
                2000,
                2000,
                5000,
                900,
                'Text on layer 2',
                layer: 2,
                size: 529,
              ),
            ],
            assets: [
              asset('a00001', hp, 'png', 4800, 2200, 2800, 1900, layer: 2),
            ],
          ),
          strokesBin(ink),
        ),
      ],
      assets: {'$hp.png': png},
    ),
  );
}

void faultyPages() {
  const ok = {'type': 'blank', 'color': '#FFFFFFFF'};
  final good = strokesBin([
    stroke(1, 0, black, 120, wave(1000, 5000, 2000, 400, 30)),
  ]);
  final badLayer = page(
    8000,
    4000,
    ok,
    texts: [text('t00001', 100, 100, 3000, 700, 'layer zero', layer: 0)],
  );
  final f = files('Faulty pages', [
    (
      page(
        8000,
        4000,
        ok,
        texts: [text('t00001', 500, 500, 3000, 700, 'Page 1 is fine')],
      ),
      good,
    ),
    (page(8000, 4000, ok), good), // replaced below: invalid JSON
    (page(8000, 4000, ok), good), // replaced below: wrong magic
    (
      page(
        8000,
        4000,
        ok,
        texts: [text('t00001', 500, 500, 3000, 700, 'Page 4 is fine')],
      ),
      good,
    ),
    (badLayer, good),
  ]);
  f['pages/p00002/meta.json'] = utf8.encode('{"width": 8000, "height": ');
  f['pages/p00003/strokes.bin'] = hex(
    '4F 4E 46 58 02 00 00 00 02 00 00 00 00 00',
  );
  write('synthetic-faulty-pages.onf', f);
}

void faultyAssets() {
  final png = file('pattern.png');
  final jpg = file('pattern.jpg');
  final hp = sha256Hex(png);
  // A PNG header declaring 20000 x 20000 pixels (400 million, over the limit).
  final huge = [
    ...hex('89 50 4E 47 0D 0A 1A 0A 00 00 00 0D 49 48 44 52'),
    ...hex('00 00 4E 20 00 00 4E 20 08 06 00 00 00'),
  ];
  final hh = sha256Hex(huge);
  // A JPEG stored under a .png name.
  final hjAsPng = sha256Hex(jpg);
  final gif = utf8.encode('GIF89a not really an image');
  final hg = sha256Hex(gif);
  final encPdf = utf8.encode('%PDF-1.4\ntrailer<</Encrypt 5 0 R>>\n%%EOF\n');
  final he = sha256Hex(encPdf);
  final missing = sha256Hex(utf8.encode('this file is not in the archive'));
  final wrongHash = 'f' * 64;
  write(
    'synthetic-faulty-assets.onf',
    files(
      'Faulty assets',
      [
        (
          page(
            16000,
            6000,
            bg('blank', '#FFFFFFFF'),
            assets: [
              asset('a00001', hp, 'png', 300, 300, 1800, 1200),
              asset('a00002', missing, 'png', 2300, 300, 1800, 1200),
              asset('a00003', hg, 'gif', 4300, 300, 1800, 1200),
              asset('a00004', wrongHash, 'png', 6300, 300, 1800, 1200),
              asset('a00005', hjAsPng, 'png', 8300, 300, 1800, 1200),
              asset('a00006', hh, 'png', 10300, 300, 1800, 1200),
              asset(
                'a00007',
                hp,
                'png',
                12300,
                300,
                1800,
                1200,
                crop: {'x': 200, 'y': 100, 'width': 100, 'height': 100},
              ),
              asset('a00008', he, 'pdf', 300, 2000, 1800, 1800, pdfPage: 1),
            ],
          ),
          strokesBin([
            stroke(1, 7, black, 150, wave(500, 8000, 4800, 300, 30)),
          ]),
        ),
      ],
      assets: {
        '$hp.png': png,
        '$hg.gif': gif,
        // Content does not match the hash in the name.
        '$wrongHash.png': png,
        '$hjAsPng.png': jpg,
        '$hh.png': huge,
        '$he.pdf': encPdf,
      },
    ),
  );
}

/// Values a reader must accept and replace by a fallback (Section 10.5.3).
void unknownValues() {
  write(
    'synthetic-faulty-unknown-types.onf',
    files('Unknown values', [
      (
        page(
          8000,
          4000,
          bg('hexagon', '#DCE8FFFF'),
          texts: [
            text(
              't00001',
              500,
              500,
              6000,
              700,
              'Unknown generic family',
              generic: 'cursive',
            ),
          ],
        ),
        strokesBin([stroke(1, 7, black, 150, wave(500, 7500, 2800, 300, 30))]),
      ),
    ]),
  );
}

void newerMajor() {
  write(
    'synthetic-newer-major.onf',
    files('Newer major version', [
      (
        page(
          8000,
          4000,
          {'type': 'blank', 'color': '#FFFFFFFF'},
          texts: [text('t00001', 500, 500, 6000, 700, 'Written as ONF 1.0.0')],
        ),
        strokesBin([]),
      ),
    ], version: '1.0.0'),
  );
}

void main() {
  backgrounds();
  tools();
  shapes();
  texts();
  images();
  layers();
  faultyPages();
  faultyAssets();
  unknownValues();
  newerMajor();
}
