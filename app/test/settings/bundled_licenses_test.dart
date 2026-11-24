// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/ui/bundled_licenses.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the asset is split at the marker lines and the note is dropped', () {
    final sections = splitLicenseSections(
      'A note.\n\n@@ One\nfirst\ntext\n\n@@ Two\nsecond\n',
    );
    expect(sections.map((s) => s.name), ['One', 'Two']);
    expect(sections[0].text, 'first\ntext');
    expect(sections[1].text, 'second');
  });

  test('the shipped asset has the licenses that the binaries need', () async {
    final text = await rootBundle.loadString(bundledLicensesAsset);
    final sections = splitLicenseSections(text);
    final names = sections.map((s) => s.name).toSet();
    expect(
      names,
      containsAll(<String>[
        'PDFium',
        'pdfium-binaries',
        'FreeType',
        'ICU',
        'libjpeg-turbo',
        'OpenJPEG',
        'zlib',
      ]),
    );
    for (final section in sections) {
      expect(section.text.length, greaterThan(200), reason: section.name);
    }
  });
}
