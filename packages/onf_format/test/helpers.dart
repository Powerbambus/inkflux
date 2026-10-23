// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'package:onf_format/onf_format.dart';

// Not exported by the public library; used to assert section numbers.
export 'package:onf_format/src/issues.dart' show PageFormatException;

const endChunk = '02 00 00 00 00 00';

Uint8List hex(String s) => Uint8List.fromList([
  for (final p in s.split(RegExp(r'\s+')))
    if (p.isNotEmpty) int.parse(p, radix: 16),
]);

/// A `strokes.bin` made of the header and the given hex chunks.
Uint8List strokesFile(List<String> chunks) =>
    hex('4F 4E 46 53 02 00 00 00 ${chunks.join(' ')}');

OnfPage simplePage({List<OnfInk> ink = const []}) => OnfPage(
  width: 21000,
  height: 29700,
  background: const OnfBackground(
    type: 'dotted',
    color: OnfColor(0xFFFFFFFF),
    foregroundColor: OnfColor(0x000000FF),
    spacing: 500,
  ),
  ink: ink,
);

/// Builds a ZIP from [files] (name -> bytes). Names ending in `/` become
/// directory entries.
Uint8List buildZip(Map<String, List<int>> files) {
  final a = Archive();
  files.forEach((name, data) {
    if (name.endsWith('/')) {
      a.add(ArchiveFile.directory(name));
    } else {
      a.add(ArchiveFile.bytes(name, data));
    }
  });
  return Uint8List.fromList(ZipEncoder().encode(a));
}

List<int> jsonBytes(Object? v) => utf8.encode(jsonEncode(v));

Map<String, Object?> validManifest({
  int pages = 1,
  Map<String, Object?>? extra,
}) => {
  'onf_version': '0.5.0',
  'title': 'T',
  'created_at': '2026-06-14T10:32:00.000Z',
  'modified_at': '2026-06-14T12:15:00.000Z',
  'pages': [
    for (var i = 1; i <= pages; i++)
      {'id': 'p${i.toString().padLeft(5, '0')}', 'order': i},
  ],
  ...?extra,
};

Map<String, Object?> validMeta({Map<String, Object?>? extra}) => {
  'width': 21000,
  'height': 29700,
  'background': {'type': 'blank', 'color': '#FFFFFFFF'},
  'text_objects': <Object?>[],
  'assets': <Object?>[],
  ...?extra,
};

/// A minimal valid archive as a file map, ready to be modified.
Map<String, List<int>> minimalFiles({int pages = 1}) => {
  'manifest.json': jsonBytes(validManifest(pages: pages)),
  for (var i = 1; i <= pages; i++) ...{
    'pages/p${i.toString().padLeft(5, '0')}/meta.json': jsonBytes(validMeta()),
    'pages/p${i.toString().padLeft(5, '0')}/strokes.bin': encodeStrokes(
      const [],
    ),
  },
  'assets/': const <int>[],
};

/// Replaces every occurrence of ASCII [from] in [zip] by [to] (same length).
Uint8List renameInZip(Uint8List zip, String from, String to) {
  assert(from.length == to.length);
  final out = Uint8List.fromList(zip);
  final f = from.codeUnits, t = to.codeUnits;
  for (var i = 0; i <= out.length - f.length; i++) {
    var match = true;
    for (var j = 0; j < f.length; j++) {
      if (out[i + j] != f[j]) {
        match = false;
        break;
      }
    }
    if (match) out.setRange(i, i + f.length, t);
  }
  return out;
}
