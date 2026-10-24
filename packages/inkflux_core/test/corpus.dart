// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:inkflux_core/inkflux_core.dart';

Uint8List corpusBytes(String name) =>
    File('../../testdata/onf/$name').readAsBytesSync();

Document loadCorpus(String name) {
  final outcome = loadDocument(corpusBytes(name));
  return (outcome as LoadedDocument).document;
}

PageContent contentOf(Document d, int index) => d.pages[index].content!;
