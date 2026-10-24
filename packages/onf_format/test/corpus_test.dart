// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:onf_format/onf_format.dart';
import 'package:test/test.dart';

/// Directories scanned for `.onf` files: the committed synthetic corpus and,
/// if set, a private corpus kept outside the repository.
List<Directory> corpusDirs() => [
  Directory('../../testdata/onf'),
  if (Platform.environment['INKFLUX_PRIVATE_CORPUS'] case final p?
      when p.isNotEmpty)
    Directory(p),
];

void main() {
  final files = <File>[
    for (final d in corpusDirs())
      if (d.existsSync())
        ...d
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.onf')),
  ]..sort((a, b) => a.path.compareTo(b.path));

  test('the corpus is not empty', () {
    expect(files, isNotEmpty, reason: 'testdata/onf/ has no .onf files');
  });

  for (final file in files) {
    final name = file.uri.pathSegments.last;
    if (name.contains('-faulty-')) {
      // Deliberately damaged: must still open, with issues, never crash.
      test('$name: opens with issues', () {
        final result = readOnf(file.readAsBytesSync());
        expect(result.issues, isNotEmpty);
        if (name.contains('pages')) {
          expect(result.hasPageErrors, isTrue);
          expect(
            result.slots.length,
            greaterThan(result.document.pages.length),
          );
        }
      });
      continue;
    }
    if (name.contains('-newer-major')) {
      test('$name: needs confirmation, then opens', () {
        final bytes = file.readAsBytesSync();
        expect(() => readOnf(bytes), throwsA(isA<OnfVersionMismatch>()));
        final result = readOnf(
          bytes,
          options: const OnfReadOptions(confirmedNewerMajor: true),
        );
        expect(result.errors, isEmpty);
        expect(result.document.pages, hasLength(1));
      });
      continue;
    }
    test('$name: reads, validates, round-trips', () {
      final bytes = file.readAsBytesSync();
      final first = readOnf(bytes);
      expect(first.errors, isEmpty, reason: first.errors.join('\n'));
      expect(first.warnings, isEmpty, reason: first.warnings.join('\n'));

      final rewritten = writeOnf(first.document);
      final second = readOnf(rewritten);
      expect(second.issues, isEmpty);
      // The writer renumbers pages and stamps the supported version, so the
      // documents are compared field by field, not file bytes.
      expect(second.document, first.document);
      // Writing is a fixed point.
      expect(writeOnf(second.document), rewritten);
    });
  }
}
