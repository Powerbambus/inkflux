// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:onf_format/onf_format.dart';
import 'package:onf_format/onf_format_io.dart';
import 'package:test/test.dart';

import 'helpers.dart';

Uint8List fakeAsset(int seed, {bool pdf = false}) => Uint8List.fromList([
  if (pdf) ...'%PDF-1.7\n'.codeUnits else ...[0x89, 0x50, 0x4E, 0x47],
  for (var i = 0; i < 64; i++) (i * 7 + seed) & 0xFF,
]);

OnfDocument fullDocument() {
  final png = fakeAsset(1);
  final pdf = fakeAsset(2, pdf: true);
  final pngHash = sha256Hex(png);
  final pdfHash = sha256Hex(pdf);
  return OnfDocument(
    onfVersion: '0.5.0',
    title: 'Vorlesung \u00fcber \u{1F600}',
    createdAt: DateTime.utc(2026, 6, 14, 10, 32),
    modifiedAt: DateTime.utc(2026, 6, 14, 12, 15, 0, 123),
    generator: 'inkflux test',
    pages: [
      OnfPage(
        width: 21000,
        height: 29700,
        background: const OnfBackground(
          type: 'ruled',
          color: OnfColor(0xFFFFFFFF),
          foregroundColor: OnfColor(0x336699FF),
          spacing: 800,
          topMargin: 2000,
          lineWidth: 10,
        ),
        textObjects: const [
          OnfTextObject(
            id: 't00001',
            layer: 2,
            x: 5000,
            y: 3000,
            width: 8000,
            height: 4000,
            content: 'This is a text object.\nSecond line \u{1F600}.',
            fontFamily: 'Helvetica',
            genericFamily: 'sans-serif',
            fontSize: 423,
            color: OnfColor(0x000000FF),
            bold: false,
            italic: false,
            spans: [
              OnfTextSpan(start: 0, end: 4, bold: true),
              OnfTextSpan(
                start: 10,
                end: 21,
                color: OnfColor(0xFF0000FF),
                underline: true,
                fontFamily: 'Courier',
                genericFamily: 'monospace',
                fontSize: 353,
              ),
            ],
            createdAt: 1781433600000,
          ),
        ],
        assets: [
          OnfAssetRef(
            id: 'a00001',
            layer: 1,
            hash: pngHash,
            extension: 'png',
            x: 100,
            y: -200,
            width: 5000,
            height: 4000,
            crop: const OnfCrop(x: 1, y: 2, width: 3, height: 4),
          ),
          OnfAssetRef(
            id: 'a00002',
            layer: 1,
            hash: pdfHash,
            extension: 'pdf',
            pdfPage: 3,
            x: 0,
            y: 0,
            width: 21000,
            height: 29700,
          ),
        ],
        ink: [
          OnfStroke(
            strokeId: 1,
            color: const OnfColor(0x000000FF),
            toolType: 1,
            baseWidth: 100,
            layer: 2,
            createdAt: 1781433600000,
            hasTilt: true,
            hasAzimuth: true,
            samples: const [
              OnfSample(
                x: 10000,
                y: 5000,
                pressure: 200,
                timestamp: 0,
                tiltX: 5,
                tiltY: -5,
                azimuth: 100,
              ),
              OnfSample(
                x: 10004,
                y: 5003,
                pressure: 202,
                timestamp: 8,
                tiltX: 6,
                tiltY: -4,
                azimuth: 120,
              ),
            ],
          ),
          const OnfShape(
            strokeId: 2,
            color: OnfColor(0xFF000066),
            toolType: 3,
            baseWidth: 400,
            layer: 3,
            geometry: OnfEllipse(cx: 1, cy: 2, rx: 3, ry: 4, rotation: 35999),
          ),
        ],
      ),
      simplePage(),
    ],
    assets: {'assets/$pngHash.png': png, 'assets/$pdfHash.pdf': pdf},
    thumbnail: Uint8List.fromList([
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      1,
      2,
    ]),
  );
}

void main() {
  summaryTests();
  group('write and read', () {
    test('full document round trip is equal', () {
      final doc = fullDocument();
      final result = readOnf(writeOnf(doc));
      expect(result.issues, isEmpty);
      expect(result.document, doc);
    });

    test('write is deterministic', () {
      final doc = fullDocument();
      expect(writeOnf(doc), writeOnf(doc));
    });

    test('compression and structure follow Section 4', () {
      final bytes = writeOnf(fullDocument());
      final names = <String, bool>{
        for (final f in ZipDecoder().decodeBytes(bytes))
          f.name: f.compression == CompressionType.deflate,
      };
      expect(names['assets/'], isNotNull);
      expect(names['manifest.json'], isTrue);
      expect(names['pages/p00001/meta.json'], isTrue);
      expect(names['pages/p00001/strokes.bin'], isFalse);
      expect(names['pages/p00002/strokes.bin'], isFalse);
      expect(names['thumbnail.png'], isFalse);
    });

    test('writer stamps the supported version', () {
      final doc = fullDocument();
      final older = OnfDocument(
        onfVersion: '0.4.0',
        title: doc.title,
        createdAt: doc.createdAt,
        modifiedAt: doc.modifiedAt,
        pages: doc.pages,
        assets: doc.assets,
      );
      expect(readOnf(writeOnf(older)).document.onfVersion, '0.5.0');
    });

    test('pages are sorted by manifest order', () {
      final files = minimalFiles(pages: 2);
      files['manifest.json'] = jsonBytes({
        ...validManifest(pages: 2),
        'pages': [
          {'id': 'p00001', 'order': 2},
          {'id': 'p00002', 'order': 1},
        ],
      });
      files['pages/p00001/meta.json'] = jsonBytes(
        validMeta(extra: {'width': 111}),
      );
      files['pages/p00002/meta.json'] = jsonBytes(
        validMeta(extra: {'width': 222}),
      );
      final doc = readOnf(buildZip(files)).document;
      expect(doc.pages.map((p) => p.width), [222, 111]);
    });

    test('unknown keys, entries and chunks are ignored', () {
      final files = minimalFiles();
      files['manifest.json'] = jsonBytes(
        validManifest(
          extra: {
            'future': {'a': 1.5},
          },
        ),
      );
      files['pages/p00001/meta.json'] = jsonBytes(
        validMeta(
          extra: {
            'x_new': [1, 2],
          },
        ),
      );
      files['extra/readme.txt'] = [1, 2, 3];
      files['pages/p00099/meta.json'] = [0xFF]; // orphan page directory
      final r = readOnf(buildZip(files));
      expect(r.issues.where((i) => i.isError), isEmpty);
      expect(r.document.pages, hasLength(1));
    });

    test('unknown background type: plain colour and a warning', () {
      final files = minimalFiles();
      files['pages/p00001/meta.json'] = jsonBytes(
        validMeta(
          extra: {
            'background': {'type': 'isometric', 'color': '#ff000080'},
          },
        ),
      );
      final r = readOnf(buildZip(files));
      expect(r.document.pages.single.background.type, 'isometric');
      expect(
        r.document.pages.single.background.color,
        const OnfColor(0xFF000080),
      );
      expect(r.warnings.map((w) => w.section), contains('6.3.3'));
    });

    test('missing assets/ entry is only a warning', () {
      final files = minimalFiles()..remove('assets/');
      final r = readOnf(buildZip(files));
      expect(r.errors, isEmpty);
      expect(r.warnings.map((w) => w.section), contains('4.2'));
    });

    test('asset problems are warnings, not errors', () {
      final png = fakeAsset(5);
      final hash = sha256Hex(png);
      ({String ext, String hash}) ref(String ext, String h) =>
          (ext: ext, hash: h);
      Map<String, Object?> asset(String id, ({String ext, String hash}) r) => {
        'id': id,
        'layer': 1,
        'hash': r.hash,
        'extension': r.ext,
        'x': 0,
        'y': 0,
        'width': 10,
        'height': 10,
        if (r.ext == 'pdf') 'pdf_page': 1,
      };
      final files = minimalFiles();
      files['pages/p00001/meta.json'] = jsonBytes(
        validMeta(
          extra: {
            'assets': [
              asset('a1', ref('png', 'a' * 64)), // missing file
              asset('a2', ref('gif', hash)), // unsupported format
              asset('a3', ref('png', hash)), // present but wrong content below
            ],
          },
        ),
      );
      files['assets/$hash.png'] = [...png, 0]; // hash mismatch
      final r = readOnf(buildZip(files));
      expect(r.errors, isEmpty);
      final msgs = r.warnings.map((w) => w.message).join('\n');
      expect(msgs, contains('is missing from the archive'));
      expect(msgs, contains('unsupported asset extension'));
      expect(msgs, contains('does not match its hash'));
    });
  });

  group('file-level errors', () {
    void expectFileError(
      Uint8List zip,
      String section, {
      OnfReadOptions? options,
    }) {
      try {
        readOnf(zip, options: options ?? const OnfReadOptions());
        fail('expected OnfFormatException');
      } on OnfFormatException catch (e) {
        expect(e.issue.section, section, reason: e.issue.message);
        expect(e.issue.scope, OnfScope.file);
        expect(e.issue.isError, isTrue);
      }
    }

    test('not a ZIP', () {
      expectFileError(Uint8List.fromList(List.filled(100, 7)), '4.1');
      expectFileError(Uint8List(0), '4.1');
    });

    test('truncated ZIP', () {
      final zip = buildZip(minimalFiles());
      expectFileError(zip.sublist(0, zip.length ~/ 2), '4.1');
    });

    test('path traversal and unsafe names (4.6)', () {
      for (final bad in ['../ab', '/abcd', r'a\bcd', 'C:/xy', 'a/../b']) {
        final files = minimalFiles();
        final marker = 'z' * bad.length;
        files[marker] = [1];
        expectFileError(renameInZip(buildZip(files), marker, bad), '4.6');
      }
    });

    test('a name merely containing two dots is accepted', () {
      final files = minimalFiles();
      files['zzzz.zzzz'] = [1];
      final zip = renameInZip(buildZip(files), 'zzzz.zzzz', 'a..b.c.de');
      expect(readOnf(zip).errors, isEmpty);
    });

    test('duplicate entry names (4.1)', () {
      final files = minimalFiles();
      files['dupA'] = [1];
      files['dupB'] = [2];
      expectFileError(renameInZip(buildZip(files), 'dupB', 'dupA'), '4.1');
    });

    test('encrypted entry flag (4.1)', () {
      final zip = buildZip(minimalFiles());
      final patched = Uint8List.fromList(zip);
      // central directory header: signature 50 4B 01 02, flags at +8
      for (var i = 0; i < patched.length - 10; i++) {
        if (patched[i] == 0x50 &&
            patched[i + 1] == 0x4B &&
            patched[i + 2] == 1 &&
            patched[i + 3] == 2) {
          patched[i + 8] |= 1;
          break;
        }
      }
      expectFileError(patched, '4.1');
    });

    test('symbolic link entry (4.1)', () {
      final zip = buildZip(minimalFiles());
      final p = Uint8List.fromList(zip);
      for (var i = 0; i < p.length - 46; i++) {
        if (p[i] == 0x50 &&
            p[i + 1] == 0x4B &&
            p[i + 2] == 1 &&
            p[i + 3] == 2) {
          p[i + 5] = 3; // made by Unix
          p[i + 40] = 0; // external attributes: S_IFLNK << 16
          p[i + 41] = 0;
          p[i + 42] = 0xFF;
          p[i + 43] = 0xA1;
          break;
        }
      }
      expectFileError(p, '4.1');
    });

    test('compression ratio above 100:1 (4.7)', () {
      final files = minimalFiles();
      files['big.txt'] = List.filled(1000000, 0x61);
      expectFileError(buildZip(files), '4.7');
    });

    test('entry and total size limits (4.7)', () {
      final files = minimalFiles();
      files['pages/p00001/strokes.bin'] = List.generate(
        2000,
        (i) => (i * 31) & 0xFF,
      );
      final zip = buildZip(files);
      expectFileError(
        zip,
        '4.7',
        options: const OnfReadOptions(limits: OnfLimits(maxEntryBytes: 1000)),
      );
      expectFileError(
        zip,
        '4.7',
        options: const OnfReadOptions(limits: OnfLimits(maxTotalBytes: 1000)),
      );
    });

    test('falsified declared size is caught while decompressing (4.7)', () {
      final files = minimalFiles();
      final content = List.generate(5000, (i) => (i % 13) + 65);
      files['manifest.json'] = jsonBytes({
        ...validManifest(),
        'title': String.fromCharCodes(content),
      });
      final zip = Uint8List.fromList(buildZip(files));
      var patched = 0;
      for (var i = 0; i < zip.length - 30; i++) {
        final isCentral =
            zip[i] == 0x50 &&
            zip[i + 1] == 0x4B &&
            zip[i + 2] == 1 &&
            zip[i + 3] == 2;
        final isLocal =
            zip[i] == 0x50 &&
            zip[i + 1] == 0x4B &&
            zip[i + 2] == 3 &&
            zip[i + 3] == 4;
        if (isCentral || isLocal) {
          final at = i + (isCentral ? 24 : 22);
          final size = ByteData.sublistView(zip).getUint32(at, Endian.little);
          if (size > 4000) {
            ByteData.sublistView(zip).setUint32(at, 100, Endian.little);
            patched++;
          }
        }
      }
      expect(patched, greaterThan(0));
      expectFileError(zip, '4.7');
    });

    test('missing manifest', () {
      final files = minimalFiles()..remove('manifest.json');
      expectFileError(buildZip(files), '6.1');
    });

    test('missing page directory', () {
      final files = minimalFiles(pages: 2)
        ..remove('pages/p00002/meta.json')
        ..remove('pages/p00002/strokes.bin');
      expectFileError(buildZip(files), '6.1.2');
    });

    Map<String, List<int>> withManifest(List<int> bytes) =>
        minimalFiles()..['manifest.json'] = bytes;

    test('manifest: BOM, bad JSON, wrong type', () {
      expectFileError(
        buildZip(
          withManifest([0xEF, 0xBB, 0xBF, ...jsonBytes(validManifest())]),
        ),
        '2.3.5',
      );
      expectFileError(buildZip(withManifest(utf8Bytes('{"a":'))), '2.3.5');
      expectFileError(buildZip(withManifest(utf8Bytes('[]'))), '2.3.5');
    });

    test('manifest: invalid fields', () {
      void bad(Map<String, Object?> m, String section) =>
          expectFileError(buildZip(withManifest(jsonBytes(m))), section);
      bad({...validManifest()}..remove('title'), '6.1.2');
      bad({...validManifest(), 'onf_version': '0.5'}, '10.1');
      bad({...validManifest(), 'onf_version': '0.5.0-draft'}, '10.1');
      bad({...validManifest(), 'created_at': '2026-06-14T10:32:00Z'}, '6.1.2');
      bad({
        ...validManifest(),
        'created_at': '2026-02-30T10:32:00.000Z',
      }, '6.1.2');
      bad({...validManifest(), 'modified_at': 5}, '6.1.2');
      bad({...validManifest(), 'pages': <Object?>[]}, '6.1.2');
      bad({
        ...validManifest(),
        'pages': [
          {'id': 'p1', 'order': 1},
        ],
      }, '4.6.1');
      bad({
        ...validManifest(),
        'pages': [
          {'id': 'p00001', 'order': 2},
        ],
      }, '6.1.2');
      bad({
        ...validManifest(),
        'pages': [
          {'id': 'p00002', 'order': 1},
        ],
      }, '6.1.2');
      bad({
        ...validManifest(),
        'pages': [
          {'id': 'p00001', 'order': 1},
          {'id': 'p00001', 'order': 2},
        ],
      }, '6.1.2');
      bad({...validManifest(), 'title': noise(65536)}, '12.6');
    });

    test('manifest: unpaired surrogate escape', () {
      final text =
          '{"onf_version":"0.5.0","title":"\\ud800","created_at":"2026-06-14T10:32:00.000Z",'
          '"modified_at":"2026-06-14T10:32:00.000Z","pages":[{"id":"p00001","order":1}]}';
      expectFileError(buildZip(withManifest(utf8Bytes(text))), '2.3.5');
    });

    test('manifest: nesting deeper than 32 levels', () {
      final deep = '[' * 40 + ']' * 40;
      final text =
          '{"onf_version":"0.5.0","title":"x","created_at":"2026-06-14T10:32:00.000Z",'
          '"modified_at":"2026-06-14T10:32:00.000Z","pages":[{"id":"p00001","order":1}],"x":$deep}';
      expectFileError(buildZip(withManifest(utf8Bytes(text))), '12.6');
    });

    test('newer MAJOR version needs confirmation (10.3)', () {
      final files = minimalFiles()
        ..['manifest.json'] = jsonBytes({
          ...validManifest(),
          'onf_version': '1.0.0',
        });
      final zip = buildZip(files);
      expect(() => readOnf(zip), throwsA(isA<OnfVersionMismatch>()));
      final r = readOnf(
        zip,
        options: const OnfReadOptions(confirmedNewerMajor: true),
      );
      expect(r.document.pages, hasLength(1));
      expect(r.warnings.map((w) => w.section), contains('10.3'));
    });

    test('other 0.x.y versions are read with a warning (10.2)', () {
      final files = minimalFiles()
        ..['manifest.json'] = jsonBytes({
          ...validManifest(),
          'onf_version': '0.4.0',
        });
      final r = readOnf(buildZip(files));
      expect(r.errors, isEmpty);
      expect(r.warnings.map((w) => w.section), contains('10.2'));
    });
  });

  group('page-level errors', () {
    OnfReadResult readWithMeta(Object? meta, {List<int>? strokes}) {
      final files = minimalFiles(pages: 3);
      files['pages/p00002/meta.json'] = jsonBytes(meta);
      if (strokes != null) files['pages/p00002/strokes.bin'] = strokes;
      return readOnf(buildZip(files));
    }

    void expectPageError(OnfReadResult r, String section) {
      expect(r.unreadablePageIds, ['p00002']);
      final e = r.errors.single;
      expect(e.scope, OnfScope.page);
      expect(e.section, section, reason: e.message);
      expect(
        r.document.pages,
        hasLength(2),
        reason: 'other pages stay readable',
      );
    }

    test('missing meta.json or strokes.bin', () {
      final files = minimalFiles(pages: 3)..remove('pages/p00002/meta.json');
      expectPageError(readOnf(buildZip(files)), '12.3.1');
      final files2 = minimalFiles(pages: 3)..remove('pages/p00002/strokes.bin');
      expectPageError(readOnf(buildZip(files2)), '12.3.1');
    });

    test('bad strokes.bin', () {
      expectPageError(readWithMeta(validMeta(), strokes: [1, 2, 3]), '7.2');
    });

    test('meta.json: BOM and invalid JSON', () {
      final files = minimalFiles(pages: 3);
      files['pages/p00002/meta.json'] = [
        0xEF,
        0xBB,
        0xBF,
        ...jsonBytes(validMeta()),
      ];
      expectPageError(readOnf(buildZip(files)), '2.3.5');
      files['pages/p00002/meta.json'] = utf8Bytes('{');
      expectPageError(readOnf(buildZip(files)), '2.3.5');
    });

    test('meta.json: field violations', () {
      expectPageError(readWithMeta({...validMeta(), 'width': 0}), '6.2.2');
      expectPageError(
        readWithMeta({...validMeta(), 'width': 21000.0}),
        '6.2.2',
      );
      expectPageError(
        readWithMeta({...validMeta(), 'width': 2147483648}),
        '6.2.2',
      );
      expectPageError(
        readWithMeta({...validMeta(), 'height': 9007199254740993}),
        '2.3.5',
      );
      expectPageError(
        readWithMeta({...validMeta()}..remove('assets')),
        '6.2.2',
      );
      expectPageError(
        readWithMeta(
          validMeta(
            extra: {
              'background': {'type': 'grid', 'color': '#FFFFFFFF'},
            },
          ),
        ),
        '6.3.1',
      );
      expectPageError(
        readWithMeta(
          validMeta(
            extra: {
              'background': {'type': 'blank', 'color': 'white'},
            },
          ),
        ),
        '6.3.1',
      );
      expectPageError(
        readWithMeta(
          validMeta(
            extra: {
              'background': {
                'type': 'ruled',
                'color': '#FFFFFFFF',
                'foreground_color': '#000000FF',
                'spacing': 0,
              },
            },
          ),
        ),
        '6.3.1',
      );
    });

    Map<String, Object?> text({Map<String, Object?>? extra}) => {
      'id': 't1',
      'layer': 1,
      'x': 0,
      'y': 0,
      'width': 10,
      'height': 10,
      'content': 'hello',
      'font_family': 'Helvetica',
      'generic_family': 'sans-serif',
      'font_size': 423,
      'color': '#000000FF',
      'bold': false,
      'italic': false,
      ...?extra,
    };

    test('text objects: layer, spans, surrogates, duplicates', () {
      OnfReadResult withText(List<Map<String, Object?>> t) =>
          readWithMeta(validMeta(extra: {'text_objects': t}));
      expectPageError(
        withText([
          text(extra: {'layer': 0}),
        ]),
        '5.6',
      );
      expectPageError(
        withText([
          text(extra: {'layer': 65536}),
        ]),
        '5.6',
      );
      expectPageError(withText([text(), text()]), '8.3');
      expectPageError(
        withText([
          text(
            extra: {
              'spans': [
                {'start': 0, 'end': 3},
                {'start': 2, 'end': 4},
              ],
            },
          ),
        ]),
        '8.3.1',
      );
      expectPageError(
        withText([
          text(
            extra: {
              'spans': [
                {'start': 0, 'end': 6},
              ],
            },
          ),
        ]),
        '8.3.1',
      );
      expectPageError(
        withText([
          text(
            extra: {
              'spans': [
                {'start': 3, 'end': 3},
              ],
            },
          ),
        ]),
        '8.3.1',
      );
      expectPageError(
        withText([
          text(
            extra: {
              'spans': [
                {'start': 0, 'end': 1, 'font_family': 'X'},
              ],
            },
          ),
        ]),
        '8.3.1',
      );
      final files = minimalFiles(pages: 3);
      files['pages/p00002/meta.json'] = utf8Bytes(
        '{"width":1,"height":1,"background":{"type":"blank","color":"#00000000"},'
        '"text_objects":[],"assets":[],"note":"\\udc00"}',
      );
      expectPageError(readOnf(buildZip(files)), '2.3.5');
    });

    test('spans count positions in code points, not UTF-16 units', () {
      final r = readWithMeta(
        validMeta(
          extra: {
            'text_objects': [
              text(
                extra: {
                  'content': '\u{1F600}\u{1F600}',
                  'spans': [
                    {'start': 1, 'end': 2, 'bold': true},
                  ],
                },
              ),
            ],
          },
        ),
      );
      expect(r.errors, isEmpty);
      expect(r.document.pages[1].textObjects.single.spans, hasLength(1));
    });

    test('content may exceed 65535 code points but not 1048576', () {
      final ok = readWithMeta(
        validMeta(
          extra: {
            'text_objects': [
              text(extra: {'content': noise(70000)}),
            ],
          },
        ),
      );
      expect(ok.errors, isEmpty);
      expectPageError(
        readWithMeta(
          validMeta(
            extra: {
              'text_objects': [
                text(extra: {'content': noise(1048577)}),
              ],
            },
          ),
        ),
        '12.6',
      );
      expectPageError(
        readWithMeta(validMeta(extra: {'x_other': noise(65536)})),
        '12.6',
      );
    });

    test('assets: hash rule and crop rules', () {
      Map<String, Object?> asset({Map<String, Object?>? extra}) => {
        'id': 'a1',
        'layer': 1,
        'hash': 'a' * 64,
        'extension': 'png',
        'x': 0,
        'y': 0,
        'width': 10,
        'height': 10,
        ...?extra,
      };
      OnfReadResult withAsset(Map<String, Object?> a) => readWithMeta(
        validMeta(
          extra: {
            'assets': [a],
          },
        ),
      );
      expectPageError(withAsset(asset(extra: {'hash': 'A' * 64})), '4.6.1');
      expectPageError(withAsset(asset(extra: {'hash': '../x'})), '4.6.1');
      expectPageError(withAsset(asset(extra: {'crop': 5})), '9.3.2');
      expectPageError(
        withAsset(
          asset(
            extra: {
              'crop': {'x': -1, 'y': 0, 'width': 1, 'height': 1},
            },
          ),
        ),
        '9.3.2',
      );
      expectPageError(
        withAsset(
          asset(
            extra: {
              'crop': {'x': 0, 'y': 0, 'width': 0, 'height': 1},
            },
          ),
        ),
        '9.3.2',
      );
      expectPageError(
        withAsset(asset(extra: {'extension': 'pdf'})),
        '9.3.2',
      ); // pdf_page missing
      expectPageError(withAsset(asset(extra: {'layer': 0})), '5.6');
    });

    test('pdf: crop ignored, unknown extension keeps page readable', () {
      final r = readWithMeta(
        validMeta(
          extra: {
            'assets': [
              {
                'id': 'a1',
                'layer': 1,
                'hash': 'b' * 64,
                'extension': 'pdf',
                'pdf_page': 1,
                'x': 0,
                'y': 0,
                'width': 10,
                'height': 10,
                'crop': 'ignored',
              },
              {
                'id': 'a2',
                'layer': 1,
                'hash': 'c' * 64,
                'extension': 'jpeg',
                'x': 0,
                'y': 0,
                'width': 10,
                'height': 10,
              },
            ],
          },
        ),
      );
      expect(r.errors, isEmpty);
      expect(r.document.pages[1].assets.first.crop, isNull);
    });
  });

  group('writer validation', () {
    OnfDocument docWith(OnfPage page, {Map<String, Uint8List>? assets}) =>
        OnfDocument(
          onfVersion: '0.5.0',
          title: 't',
          createdAt: DateTime.utc(2026),
          modifiedAt: DateTime.utc(2026),
          pages: [page],
          assets: assets ?? const {},
        );

    OnfStroke stroke({
      int id = 1,
      int tool = 0,
      int layer = 1,
      int width = 10,
      List<OnfSample>? samples,
    }) => OnfStroke(
      strokeId: id,
      color: const OnfColor(0xFF),
      toolType: tool,
      baseWidth: width,
      layer: layer,
      noTimestamp: true,
      samples: samples ?? const [OnfSample(x: 1, y: 1, pressure: 10)],
    );

    void expectInvalid(OnfDocument doc, String section) {
      try {
        writeOnf(doc);
        fail('expected OnfFormatException');
      } on OnfFormatException catch (e) {
        expect(e.issue.section, section, reason: e.issue.message);
      }
    }

    test('rejects what Section 11.5 forbids', () {
      expectInvalid(docWith(simplePage(ink: [stroke(layer: 0)])), '5.6');
      expectInvalid(docWith(simplePage(ink: [stroke(layer: 70000)])), '5.6');
      expectInvalid(docWith(simplePage(ink: [stroke(width: 0)])), '7.4.1');
      expectInvalid(docWith(simplePage(ink: [stroke(tool: 4)])), '7.4.2');
      expectInvalid(docWith(simplePage(ink: [stroke(tool: 5)])), '7.4.2');
      expectInvalid(docWith(simplePage(ink: [stroke(), stroke()])), '7.4.1');
      expectInvalid(
        docWith(simplePage(ink: [stroke(samples: const [])])),
        '7.4.1',
      );
      expectInvalid(
        docWith(
          simplePage(
            ink: [
              stroke(samples: const [OnfSample(x: 1, y: 1, pressure: 300)]),
            ],
          ),
        ),
        '7.5.2',
      );
      expectInvalid(
        docWith(
          simplePage(
            ink: [
              stroke(
                samples: const [
                  OnfSample(x: 1, y: 1, pressure: 1, timestamp: 4),
                ],
              ),
            ],
          ),
        ),
        '7.5.1',
      );
      expectInvalid(
        docWith(
          simplePage(
            ink: [
              const OnfShape(
                strokeId: 1,
                color: OnfColor(0),
                toolType: 0,
                baseWidth: 1,
                layer: 1,
                geometry: OnfEllipse(cx: 0, cy: 0, rx: 0, ry: 1, rotation: 0),
              ),
            ],
          ),
        ),
        '7.9.4',
      );
    });

    test('rejects decreasing timestamps and NO_PRESSURE with other values', () {
      final s = OnfStroke(
        strokeId: 1,
        color: const OnfColor(0),
        toolType: 0,
        baseWidth: 1,
        layer: 1,
        samples: const [
          OnfSample(x: 0, y: 0, pressure: 1, timestamp: 5),
          OnfSample(x: 0, y: 0, pressure: 1, timestamp: 4),
        ],
      );
      expectInvalid(docWith(simplePage(ink: [s])), '5.3');
      final np = OnfStroke(
        strokeId: 1,
        color: const OnfColor(0),
        toolType: 0,
        baseWidth: 1,
        layer: 1,
        noPressure: true,
        noTimestamp: true,
        samples: const [OnfSample(x: 0, y: 0, pressure: 1)],
      );
      expectInvalid(docWith(simplePage(ink: [np])), '7.5.4');
    });

    test('rejects bad assets, backgrounds, text and metadata', () {
      final png = fakeAsset(9);
      final hash = sha256Hex(png);
      OnfAssetRef ref({String ext = 'png', String? h}) => OnfAssetRef(
        id: 'a1',
        layer: 1,
        hash: h ?? hash,
        extension: ext,
        x: 0,
        y: 0,
        width: 1,
        height: 1,
      );
      OnfPage withAssets(List<OnfAssetRef> a) => OnfPage(
        width: 1,
        height: 1,
        background: const OnfBackground(type: 'blank', color: OnfColor(0)),
        assets: a,
      );
      expectInvalid(docWith(withAssets([ref()])), '9.5'); // not embedded
      expectInvalid(
        docWith(
          withAssets([ref(ext: 'gif')]),
          assets: {'assets/$hash.png': png},
        ),
        '9.2.2',
      );
      expectInvalid(
        docWith(withAssets([]), assets: {'assets/${'0' * 64}.png': png}),
        '9.2.1',
      );
      expectInvalid(
        docWith(
          OnfPage(
            width: 1,
            height: 1,
            background: const OnfBackground(type: 'ruled', color: OnfColor(0)),
          ),
        ),
        '6.3.1',
      );
      expectInvalid(
        docWith(
          OnfPage(
            width: 1,
            height: 1,
            background: const OnfBackground(type: 'x', color: OnfColor(0)),
          ),
        ),
        '6.3.1',
      );
      expectInvalid(
        docWith(
          OnfPage(
            width: 0,
            height: 1,
            background: const OnfBackground(type: 'blank', color: OnfColor(0)),
          ),
        ),
        '6.2.2',
      );
      final bad = OnfDocument(
        onfVersion: '0.5.0',
        title: String.fromCharCode(0xD800),
        createdAt: DateTime.utc(2026),
        modifiedAt: DateTime.utc(2026),
        pages: [simplePage()],
      );
      expectInvalid(bad, '2.3.5');
      expectInvalid(
        OnfDocument(
          onfVersion: '0.5.0',
          title: 't',
          createdAt: DateTime.utc(2026),
          modifiedAt: DateTime.utc(2026),
          pages: const [],
        ),
        '6.1.2',
      );
    });

    test(
      'rejects text objects with an unknown generic family or bad spans',
      () {
        OnfTextObject t({
          String generic = 'sans-serif',
          List<OnfTextSpan>? spans,
        }) => OnfTextObject(
          id: 't',
          layer: 1,
          x: 0,
          y: 0,
          width: 1,
          height: 1,
          content: 'abc',
          fontFamily: 'F',
          genericFamily: generic,
          fontSize: 1,
          color: const OnfColor(0),
          bold: false,
          italic: false,
          spans: spans,
        );
        OnfPage page(OnfTextObject o) => OnfPage(
          width: 1,
          height: 1,
          background: const OnfBackground(type: 'blank', color: OnfColor(0)),
          textObjects: [o],
        );
        expectInvalid(docWith(page(t(generic: 'cursive'))), '8.4.1');
        expectInvalid(
          docWith(page(t(spans: const [OnfTextSpan(start: 0, end: 9)]))),
          '8.3.1',
        );
      },
    );
  });

  group('atomic file writing', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('onf_test'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('writes, replaces and leaves no temporary files', () async {
      final path = '${dir.path}/note.onf';
      final doc = fullDocument();
      await writeOnfFile(path, doc);
      expect((await readOnfFile(path)).document, doc);
      await writeOnfFile(path, doc);
      expect(dir.listSync().map((e) => e.path), [path]);
    });

    test('an invalid document does not touch an existing file', () async {
      final path = '${dir.path}/note.onf';
      await writeOnfFile(path, fullDocument());
      final before = File(path).readAsBytesSync();
      final broken = OnfDocument(
        onfVersion: '0.5.0',
        title: 't',
        createdAt: DateTime.utc(2026),
        modifiedAt: DateTime.utc(2026),
        pages: const [],
      );
      await expectLater(
        writeOnfFile(path, broken),
        throwsA(isA<OnfFormatException>()),
      );
      expect(File(path).readAsBytesSync(), before);
      expect(dir.listSync(), hasLength(1));
    });

    test('a failing write cleans up its temporary file', () async {
      await expectLater(
        writeFileAtomic('${dir.path}/missing/note.onf', Uint8List(3)),
        throwsA(isA<FileSystemException>()),
      );
      expect(dir.listSync(), isEmpty);
    });
  });
}

List<int> utf8Bytes(String s) => s.codeUnits;

/// Incompressible-enough ASCII text (the 100:1 ratio limit of Section 4.7
/// rejects long runs of repeated text).
String noise(int length) {
  var x = 12345;
  return String.fromCharCodes([
    for (var i = 0; i < length; i++)
      33 + (x = (x * 1103515245 + 12345) & 0x7FFFFFFF) % 90,
  ]);
}

void summaryTests() {
  group('readOnfSummary', () {
    test('reads title, page count, times and the thumbnail', () {
      final bytes = File('../../testdata/onf/synthetic-asset.onf')
          .readAsBytesSync();
      final s = readOnfSummary(bytes);
      expect(s.title, 'With image');
      expect(s.pageCount, 1);
      expect(s.createdAt.isUtc, isTrue);
      expect(s.thumbnail, isNotNull);
    });

    test('a note without thumbnail has none', () {
      final bytes = File('../../testdata/onf/synthetic-vectors.onf')
          .readAsBytesSync();
      final s = readOnfSummary(bytes);
      expect(s.pageCount, 2);
      expect(s.thumbnail, isNull);
    });

    test('does not read pages: a broken page does not matter', () {
      final bytes = File('../../testdata/onf/synthetic-faulty-pages.onf')
          .readAsBytesSync();
      expect(readOnfSummary(bytes).pageCount, 5);
    });

    test('a newer major version still gives a summary', () {
      final bytes = File('../../testdata/onf/synthetic-newer-major.onf')
          .readAsBytesSync();
      expect(readOnfSummary(bytes).pageCount, 1);
    });

    test('garbage is a file-level error', () {
      expect(
        () => readOnfSummary(Uint8List.fromList(List.filled(50, 3))),
        throwsA(isA<OnfFormatException>()),
      );
    });
  });
}
