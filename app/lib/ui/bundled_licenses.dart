// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The asset with the licenses of PDFium and the libraries built into it. It
/// is made by `tool/pdfium/make_licenses.py`.
const bundledLicensesAsset = 'assets/licenses/pdfium.txt';

/// Adds the licenses of the native libraries that ship with the app to the
/// licenses page. Flutter lists the Dart packages by itself; PDFium is a
/// binary and does not register its texts.
void registerBundledLicenses({AssetBundle? bundle}) {
  LicenseRegistry.addLicense(() => _bundledLicenses(bundle ?? rootBundle));
}

Stream<LicenseEntry> _bundledLicenses(AssetBundle bundle) async* {
  final text = await bundle.loadString(bundledLicensesAsset);
  for (final section in splitLicenseSections(text)) {
    yield LicenseEntryWithLineBreaks([section.name], section.text);
  }
}

/// Splits the asset at the lines `@@ Name`. What comes before the first such
/// line is a note and is not a license.
List<({String name, String text})> splitLicenseSections(String asset) {
  final sections = <({String name, String text})>[];
  String? name;
  final buffer = StringBuffer();
  void close() {
    final current = name;
    if (current != null) {
      sections.add((name: current, text: buffer.toString().trim()));
    }
    buffer.clear();
  }

  for (final line in asset.split('\n')) {
    if (line.startsWith('@@ ')) {
      close();
      name = line.substring(3).trim();
    } else if (name != null) {
      buffer.writeln(line);
    }
  }
  close();
  return sections;
}
