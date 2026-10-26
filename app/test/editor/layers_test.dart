// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux_core/inkflux_core.dart';

import 'editor_screen_test.dart';
import 'pages_test.dart';

Future<List<int>> layerNumbersWithInk(Harness h) async {
  final read = await h.storage.read(notePath);
  final doc = (loadDocument(read.bytes) as LoadedDocument).document;
  return [
    for (final l in doc.pages.first.content!.layers)
      if (l.ink.isNotEmpty) l.number,
  ];
}

void main() {
  group('layers in the editor', () {
    testWidgets('the sheet lists the layers of the page', (tester) async {
      final h = await Harness.create('synthetic-layers.onf');
      await pumpEditor(tester, h);
      await tester.tap(find.byKey(const Key('layers-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('layers-sheet')), findsOneWidget);
      expect(find.textContaining('Active'), findsOneWidget);
    });

    testWidgets('ink goes to a new layer above and is saved there', (
      tester,
    ) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await tester.tap(find.byKey(const Key('layers-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('layer-add-above')));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await drag(tester);
      await settleSave(tester);
      expect(await layerNumbersWithInk(h), [greaterThan(1)]);
    });
  });
}
