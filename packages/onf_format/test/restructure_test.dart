// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:onf_format/onf_format.dart';
import 'package:onf_format/src/container.dart';
import 'package:test/test.dart';

import 'helpers.dart';

OnfStroke stroke(int id, int x) => OnfStroke(
  strokeId: id,
  color: const OnfColor(0x112233FF),
  toolType: OnfTool.ballpoint,
  baseWidth: 40,
  layer: 1,
  samples: [OnfSample(x: x, y: 0, pressure: 255, timestamp: 0)],
);

final at = DateTime.utc(2030, 1, 2, 3, 4, 5, 6);
final hashA = 'a' * 64;
final hashB = 'b' * 64;

Map<String, Object?> assetRef(String hash) => {
  'id': 'a$hash'.substring(0, 5),
  'layer': 1,
  'hash': hash,
  'extension': 'png',
  'x': 0,
  'y': 0,
  'width': 100,
  'height': 100,
};

/// Three pages with one stroke each (x = 100, 200, 300), an unknown entry in
/// page 2, unknown manifest key, a thumbnail, and assets: page 1 uses A, page
/// 2 uses A and B, page 3 uses none.
Uint8List threePages() {
  final files = minimalFiles(pages: 3);
  files['manifest.json'] = jsonBytes(
    validManifest(pages: 3, extra: {'future': 1}),
  );
  for (var i = 1; i <= 3; i++) {
    files['pages/p0000$i/strokes.bin'] = encodeStrokes([stroke(1, i * 100)]);
  }
  files['pages/p00001/meta.json'] = jsonBytes(
    validMeta(
      extra: {
        'assets': [assetRef(hashA)],
      },
    ),
  );
  files['pages/p00002/meta.json'] = jsonBytes(
    validMeta(
      extra: {
        'assets': [assetRef(hashA), assetRef(hashB)],
      },
    ),
  );
  files['pages/p00002/note.txt'] = utf8.encode('keep me');
  files['assets/$hashA.png'] = [1, 2, 3];
  files['assets/$hashB.png'] = [4, 5, 6];
  files['extras/x.bin'] = [9];
  files['thumbnail.png'] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1];
  return buildZip(files);
}

List<int> xs(Uint8List file) => [
  for (final p in readOnf(file).document.pages)
    (p.ink.single as OnfStroke).samples.single.x,
];

Map<String, Uint8List> contents(Uint8List zip) {
  final c = OnfContainer.open(zip);
  return {for (final n in c.entryNames) n: c.read(n)};
}

void main() {
  test('pages can be put in another order', () {
    final out = restructureOnf(
      threePages(),
      modifiedAt: at,
      pages: const [
        PageSource.existing('p00003'),
        PageSource.existing('p00001'),
        PageSource.existing('p00002'),
      ],
    );
    expect(readOnf(out).errors, isEmpty);
    expect(xs(out), [300, 100, 200]);
  });

  test('a removed page is gone and the rest is numbered again', () {
    final out = restructureOnf(
      threePages(),
      modifiedAt: at,
      pages: const [
        PageSource.existing('p00001'),
        PageSource.existing('p00003'),
      ],
    );
    expect(xs(out), [100, 300]);
    final names = contents(out).keys;
    expect(names, isNot(contains('pages/p00003/meta.json')));
    expect(names, contains('pages/p00002/meta.json'));
  });

  test('unknown entries of a page move with it', () {
    final out = restructureOnf(
      threePages(),
      modifiedAt: at,
      pages: const [
        PageSource.existing('p00002'),
        PageSource.existing('p00001'),
      ],
    );
    expect(utf8.decode(contents(out)['pages/p00001/note.txt']!), 'keep me');
    expect(contents(out), isNot(contains('pages/p00002/note.txt')));
  });

  test('a page can be used twice (duplicate) with its own strokes', () {
    final out = restructureOnf(
      threePages(),
      modifiedAt: at,
      pages: [
        const PageSource.existing('p00001'),
        PageSource.existing('p00001', strokes: encodeStrokes([stroke(1, 777)])),
      ],
    );
    expect(xs(out), [100, 777]);
    expect(
      contents(out)['pages/p00002/meta.json'],
      contents(out)['pages/p00001/meta.json'],
    );
  });

  test('a new page is written from its meta and strokes', () {
    final meta = validMeta();
    final out = restructureOnf(
      threePages(),
      modifiedAt: at,
      pages: [
        const PageSource.existing('p00001'),
        PageSource.created(
          meta: meta,
          strokes: encodeStrokes([stroke(1, 555)]),
        ),
      ],
    );
    expect(readOnf(out).errors, isEmpty);
    expect(xs(out), [100, 555]);
  });

  test('manifest keys survive; only pages and modified_at change', () {
    final out = restructureOnf(
      threePages(),
      modifiedAt: at,
      pages: const [PageSource.existing('p00002')],
    );
    final m = jsonDecode(utf8.decode(contents(out)['manifest.json']!)) as Map;
    expect(m['future'], 1);
    expect(m['modified_at'], '2030-01-02T03:04:05.006Z');
    expect(m['pages'], [
      {'id': 'p00001', 'order': 1},
    ]);
    expect(m['title'], 'T');
  });

  test('the thumbnail is dropped, other entries stay', () {
    final out = restructureOnf(
      threePages(),
      modifiedAt: at,
      pages: const [PageSource.existing('p00001')],
    );
    final c = contents(out);
    expect(c, isNot(contains('thumbnail.png')));
    expect(c['extras/x.bin'], [9]);
  });

  group('assets', () {
    test('an asset only a removed page used is removed', () {
      final out = restructureOnf(
        threePages(),
        modifiedAt: at,
        pages: const [PageSource.existing('p00001')],
      );
      final c = contents(out);
      expect(c, contains('assets/$hashA.png'));
      expect(c, isNot(contains('assets/$hashB.png')));
    });

    test('an asset that a remaining page uses stays', () {
      final out = restructureOnf(
        threePages(),
        modifiedAt: at,
        pages: const [PageSource.existing('p00002')],
      );
      final c = contents(out);
      expect(c, contains('assets/$hashA.png'));
      expect(c, contains('assets/$hashB.png'));
    });

    test('removing a page that used no asset removes none', () {
      final out = restructureOnf(
        threePages(),
        modifiedAt: at,
        pages: const [
          PageSource.existing('p00001'),
          PageSource.existing('p00002'),
        ],
      );
      expect(contents(out), contains('assets/$hashB.png'));
    });

    test('a removed page that cannot be understood keeps the assets', () {
      final files = minimalFiles(pages: 2);
      files['pages/p00002/meta.json'] = utf8.encode('{"width": ');
      files['assets/$hashB.png'] = [4];
      final out = restructureOnf(
        buildZip(files),
        modifiedAt: at,
        pages: const [PageSource.existing('p00001')],
      );
      expect(contents(out), contains('assets/$hashB.png'));
    });

    test('an asset used by a duplicate stays when the original goes', () {
      final out = restructureOnf(
        threePages(),
        modifiedAt: at,
        pages: [
          PageSource.existing('p00002', strokes: encodeStrokes([stroke(1, 1)])),
        ],
      );
      expect(contents(out), contains('assets/$hashB.png'));
    });
  });

  test('a page that is not in the file is refused', () {
    expect(
      () => restructureOnf(
        threePages(),
        modifiedAt: at,
        pages: const [PageSource.existing('p00009')],
      ),
      throwsArgumentError,
    );
  });

  test('no pages are refused', () {
    expect(
      () => restructureOnf(threePages(), modifiedAt: at, pages: const []),
      throwsArgumentError,
    );
  });

  test('a new strokes.bin that is invalid is refused', () {
    expect(
      () => restructureOnf(
        threePages(),
        modifiedAt: at,
        pages: [
          PageSource.existing('p00001', strokes: Uint8List.fromList([1, 2, 3])),
        ],
      ),
      throwsA(isA<OnfFormatException>()),
    );
  });

  test('a page that was unreadable and is only moved does not block', () {
    final files = minimalFiles(pages: 2);
    files['pages/p00002/meta.json'] = utf8.encode('{"width": ');
    final out = restructureOnf(
      buildZip(files),
      modifiedAt: at,
      pages: const [
        PageSource.existing('p00002'),
        PageSource.existing('p00001'),
      ],
    );
    expect(readOnf(out).unreadablePageIds, ['p00001']);
  });

  test('the corpus can be reordered and keeps its pages', () {
    for (final f in Directory(
      '../../testdata/onf',
    ).listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (name.contains('faulty') || name.contains('newer')) continue;
      final original = readOnf(f.readAsBytesSync());
      // The display order is the manifest's, not the numbering.
      final manifest = jsonDecode(
        utf8.decode(
          OnfContainer.open(f.readAsBytesSync()).read('manifest.json'),
        ),
      ) as Map;
      final ids = [
        for (final p
            in (manifest['pages'] as List)..sort(
              (a, b) => (a['order'] as int).compareTo(b['order'] as int),
            ))
          (p as Map)['id'] as String,
      ];
      final out = restructureOnf(
        f.readAsBytesSync(),
        modifiedAt: at,
        pages: [for (final id in ids.reversed) PageSource.existing(id)],
      );
      final back = readOnf(out);
      expect(back.errors, isEmpty, reason: name);
      expect(
        back.document.pages,
        original.document.pages.reversed.toList(),
        reason: name,
      );
    }
  });

  test(
    'the strokes.bin of a written page is stored, the manifest deflated',
    () {
      final out = restructureOnf(
        threePages(),
        modifiedAt: at,
        pages: [
          PageSource.created(
            meta: validMeta(),
            strokes: encodeStrokes([stroke(1, 1)]),
          ),
        ],
      );
      final c = contents(out);
      expect(c, contains('pages/p00001/strokes.bin'));
    },
  );
}
