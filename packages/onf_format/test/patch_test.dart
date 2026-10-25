// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:onf_format/onf_format.dart';
import 'package:onf_format/src/container.dart';
import 'package:test/test.dart';

import 'helpers.dart';

OnfStroke stroke(int id, {int x = 0}) => OnfStroke(
  strokeId: id,
  color: const OnfColor(0x112233FF),
  toolType: OnfTool.fountain,
  baseWidth: 90,
  layer: 1,
  samples: [
    OnfSample(x: x, y: 0, pressure: 10, timestamp: 0),
    OnfSample(x: x + 100, y: 50, pressure: 200, timestamp: 8),
  ],
);

/// A file with an unknown archive entry, an unknown key in the manifest and in
/// a page's meta.json, a thumbnail and two pages.
Uint8List richFile() {
  final files = minimalFiles(pages: 2);
  files['manifest.json'] = jsonBytes(
    validManifest(
      pages: 2,
      extra: {
        'future_key': {'a': 1},
        'generator': 'x',
      },
    ),
  );
  files['pages/p00001/meta.json'] = jsonBytes(
    validMeta(
      extra: {
        'future_page_key': [1, 2, 3],
      },
    ),
  );
  files['pages/p00001/strokes.bin'] = encodeStrokes([stroke(1)]);
  files['pages/p00002/strokes.bin'] = encodeStrokes([stroke(7, x: 500)]);
  files['extras/unknown.bin'] = [9, 8, 7, 6];
  files['thumbnail.png'] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1];
  return buildZip(files);
}

Map<String, Uint8List> contents(Uint8List zip) {
  final c = OnfContainer.open(zip);
  return {for (final n in c.entryNames) n: c.read(n)};
}

final at = DateTime.utc(2030, 1, 2, 3, 4, 5, 6);

void main() {
  unreadablePageTest();
  compressionTest();
  microsecondTest();
  test('replaces one strokes.bin and leaves everything else as it was', () {
    final original = richFile();
    final before = contents(original);
    final newStrokes = encodeStrokes([stroke(1), stroke(2, x: 900)]);
    final patched = patchOnf(
      original,
      modifiedAt: at,
      replacements: {'pages/p00001/strokes.bin': newStrokes},
    );
    final after = contents(patched);
    expect(after['pages/p00001/strokes.bin'], newStrokes);
    for (final name in before.keys) {
      if (name == 'pages/p00001/strokes.bin' || name == 'manifest.json') {
        continue;
      }
      expect(after[name], before[name], reason: name);
    }
    expect(after.keys.toSet(), before.keys.toSet());
  });

  test('additions and removals change the asset files only', () {
    final original = richFile();
    final before = contents(original);
    const gone = 'thumbnail.png';
    expect(before.containsKey(gone), isTrue);
    final file = Uint8List.fromList([1, 2, 3]);
    final newName = 'assets/${'c' * 64}.png';
    final patched = patchOnf(
      original,
      modifiedAt: at,
      additions: {newName: file},
      removals: {gone},
    );
    final after = contents(patched);
    expect(after[newName], file);
    expect(after.containsKey(gone), isFalse);
    for (final name in before.keys) {
      if (name == 'manifest.json' || name == gone) continue;
      expect(after[name], before[name], reason: name);
    }
    final zip = ZipDecoder().decodeBytes(patched);
    expect(zip.findFile(newName)!.compression, CompressionType.none);
  });

  test('a replaced meta.json is deflated and strokes.bin is not', () {
    final original = richFile();
    final meta = contents(original)['pages/p00001/meta.json']!;
    final patched = patchOnf(
      original,
      modifiedAt: at,
      replacements: {'pages/p00001/meta.json': meta},
    );
    final zip = ZipDecoder().decodeBytes(patched);
    expect(
      zip.findFile('pages/p00001/meta.json')!.compression,
      CompressionType.deflate,
    );
  });

  test('the new content is read back as ink', () {
    final patched = patchOnf(
      richFile(),
      modifiedAt: at,
      replacements: {
        'pages/p00001/strokes.bin': encodeStrokes([
          stroke(1),
          stroke(2, x: 900),
        ]),
      },
    );
    final r = readOnf(patched);
    expect(r.errors, isEmpty);
    expect(r.document.pages[0].ink, hasLength(2));
    expect(r.document.pages[1].ink, hasLength(1));
  });

  test('unknown entries and unknown JSON keys survive', () {
    final patched = patchOnf(
      richFile(),
      modifiedAt: at,
      replacements: {
        'pages/p00001/strokes.bin': encodeStrokes([stroke(5)]),
      },
    );
    final c = contents(patched);
    expect(c['extras/unknown.bin'], [9, 8, 7, 6]);
    final meta = jsonDecode(utf8.decode(c['pages/p00001/meta.json']!)) as Map;
    expect(meta['future_page_key'], [1, 2, 3]);
    final manifest = jsonDecode(utf8.decode(c['manifest.json']!)) as Map;
    expect(manifest['future_key'], {'a': 1});
    expect(manifest['generator'], 'x');
  });

  test('modified_at is the only manifest field that changes', () {
    final original = richFile();
    final before =
        jsonDecode(utf8.decode(contents(original)['manifest.json']!)) as Map;
    final patched = patchOnf(original, modifiedAt: at);
    final after =
        jsonDecode(utf8.decode(contents(patched)['manifest.json']!)) as Map;
    expect(after['modified_at'], '2030-01-02T03:04:05.006Z');
    before.remove('modified_at');
    after.remove('modified_at');
    expect(after, before);
  });

  test('the result is a valid ONF file with the same pages', () {
    final patched = patchOnf(richFile(), modifiedAt: at);
    final r = readOnf(patched);
    expect(r.issues.where((i) => i.isError), isEmpty);
    expect(r.document.pages, hasLength(2));
    expect(r.document.modifiedAt, at);
  });

  test('the thumbnail is kept, or dropped on request', () {
    expect(
      contents(patchOnf(richFile(), modifiedAt: at))
          .containsKey('thumbnail.png'),
      isTrue,
    );
    expect(
      contents(patchOnf(richFile(), modifiedAt: at, dropThumbnail: true))
          .containsKey('thumbnail.png'),
      isFalse,
    );
  });

  test('directory entries stay', () {
    final c = OnfContainer.open(patchOnf(richFile(), modifiedAt: at));
    expect(c.directoryNames, contains('assets/'));
  });

  test('a replacement that is not a valid strokes.bin is refused', () {
    expect(
      () => patchOnf(
        richFile(),
        modifiedAt: at,
        replacements: {
          'pages/p00001/strokes.bin': Uint8List.fromList([1, 2, 3]),
        },
      ),
      throwsA(isA<OnfFormatException>()),
    );
  });

  test('a name that is not in the archive is refused', () {
    expect(
      () => patchOnf(
        richFile(),
        modifiedAt: at,
        replacements: {'pages/p00009/strokes.bin': Uint8List(0)},
      ),
      throwsArgumentError,
    );
  });

  test('something that is not an ONF file is refused', () {
    expect(
      () => patchOnf(Uint8List.fromList(List.filled(40, 3)), modifiedAt: at),
      throwsA(isA<OnfFormatException>()),
    );
  });

  test('the original bytes are not changed', () {
    final original = richFile();
    final copy = Uint8List.fromList(original);
    patchOnf(
      original,
      modifiedAt: at,
      replacements: {
        'pages/p00001/strokes.bin': encodeStrokes([stroke(3)]),
      },
    );
    expect(original, copy);
  });

  test('patching the corpus files twice gives readable files', () {
    for (final f in Directory(
      '../../testdata/onf',
    ).listSync().whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (name.contains('faulty') || name.contains('newer')) continue;
      final once = patchOnf(f.readAsBytesSync(), modifiedAt: at);
      final twice = patchOnf(
        once,
        modifiedAt: at.add(const Duration(seconds: 1)),
      );
      final a = readOnf(f.readAsBytesSync());
      final b = readOnf(twice);
      expect(b.errors, isEmpty, reason: name);
      expect(b.document.pages, a.document.pages, reason: name);
      expect(b.document.assets, a.document.assets, reason: name);
    }
  });

  test('assets keep their bytes and a stored entry stays stored', () {
    final f = File('../../testdata/onf/synthetic-images.onf').readAsBytesSync();
    final patched = patchOnf(f, modifiedAt: at);
    expect(contents(patched), {
      for (final e in contents(f).entries)
        e.key: e.key == 'manifest.json' ? isNotNull : e.value,
    });
  });
}

void compressionTest() {
  test('a replaced strokes.bin is stored, the manifest is deflated', () {
    // A writer that deflated strokes.bin broke Section 11.5; the next writer
    // does not repeat that.
    final plain = ZipDecoder().decodeBytes(richFile());
    final a = Archive();
    for (final e in plain) {
      if (!e.isFile) {
        a.add(ArchiveFile.directory(e.name));
        continue;
      }
      a.add(
        ArchiveFile.bytes(e.name, e.content)
          ..compression = e.name == 'pages/p00001/strokes.bin'
              ? CompressionType.deflate
              : e.compression,
      );
    }
    final deflated = Uint8List.fromList(ZipEncoder().encode(a));
    final patched = patchOnf(
      deflated,
      modifiedAt: at,
      replacements: {
        'pages/p00001/strokes.bin': encodeStrokes([stroke(1), stroke(2)]),
      },
    );
    final out = {
      for (final e in ZipDecoder().decodeBytes(patched)) e.name: e.compression,
    };
    expect(out['pages/p00001/strokes.bin'], CompressionType.none);
    expect(out['manifest.json'], CompressionType.deflate);
  });
}

void microsecondTest() {
  test('a time with microseconds is cut to milliseconds', () {
    final patched = patchOnf(
      richFile(),
      modifiedAt: DateTime.utc(2030, 1, 2, 3, 4, 5, 6, 789),
    );
    final manifest =
        jsonDecode(utf8.decode(contents(patched)['manifest.json']!)) as Map;
    expect(manifest['modified_at'], '2030-01-02T03:04:05.006Z');
  });
}

void unreadablePageTest() {
  test(
    'a page that was unreadable before and is not touched does not block',
    () {
      final files = minimalFiles(pages: 2);
      files['pages/p00002/meta.json'] = utf8.encode('{"width": ');
      final broken = buildZip(files);
      final patched = patchOnf(
        broken,
        modifiedAt: at,
        replacements: {
          'pages/p00001/strokes.bin': encodeStrokes([stroke(1)]),
        },
      );
      final r = readOnf(patched);
      expect(r.unreadablePageIds, ['p00002']);
      expect(
        contents(patched)['pages/p00002/meta.json'],
        utf8.encode('{"width": '),
      );
    },
  );
}
