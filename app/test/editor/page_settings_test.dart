// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux_core/inkflux_core.dart';

import 'editor_screen_test.dart';
import 'pages_test.dart' show chooseFromMenu, counter, settleSave;

Future<Document> savedDocument(Harness h) async {
  final read = await h.storage.read(notePath);
  return (loadDocument(read.bytes) as LoadedDocument).document;
}

void main() {
  group('page settings', () {
    testWidgets('change the background of the page and save it', (
      tester,
    ) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Page settings');
      expect(find.byKey(const Key('page-settings-sheet')), findsOneWidget);
      await tester.tap(find.text('Ruled'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('paper-#FFF9C4')));
      await tester.pump();
      expect(find.byKey(const Key('page-spacing')), findsOneWidget);
      await tester.tap(find.byKey(const Key('page-apply')));
      await tester.pumpAndSettle();
      await settleSave(tester);
      final bg = (await savedDocument(h)).pages[0].content!.background;
      expect(bg.kind, BackgroundKind.ruled);
      expect(bg.surfaceColor, const InkColor(255, 249, 196, 255));
      expect(bg.spacing, 800);
    });

    testWidgets('can be taken back with undo', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Page settings');
      await tester.tap(find.text('Grid'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('page-apply')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      await settleSave(tester);
      expect(
        (await savedDocument(h)).pages[0].content!.background.kind,
        BackgroundKind.blank,
      );
    });

    testWidgets('a save puts a thumbnail of the first page in the file', (
      tester,
    ) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h, thumbnail: true);
      await chooseFromMenu(tester, 'Page settings');
      await tester.tap(find.text('Grid'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('page-apply')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.runAsync(() async {
        for (var i = 0; i < 100; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          if ((await savedDocument(h)).thumbnail != null) break;
        }
      });
      final png = (await savedDocument(h)).thumbnail;
      expect(png, isNotNull);
      // PNG signature; the longest side is 256 pixels (Section 4.3).
      expect(png!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      final data = ByteData.sublistView(png);
      final w = data.getUint32(16);
      final hh = data.getUint32(20);
      expect(w > hh ? w : hh, 256);
    });

    testWidgets('can apply to all pages', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Add page');
      expect(counter(tester), '2 / 2');
      await chooseFromMenu(tester, 'Page settings');
      await tester.tap(find.text('Dots'));
      await tester.pump();
      await tester.tap(find.text('All pages'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('page-apply')));
      await tester.pumpAndSettle();
      await settleSave(tester);
      final doc = await savedDocument(h);
      expect(
        doc.pages.map((p) => p.content!.background.kind),
        everyElement(BackgroundKind.dotted),
      );
    });

    testWidgets('can apply to new pages only', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Page settings');
      await tester.tap(find.text('Dots'));
      await tester.pump();
      await tester.tap(find.text('New pages'));
      await tester.pump();
      await tester.tap(find.byKey(const Key('page-apply')));
      await tester.pumpAndSettle();
      await chooseFromMenu(tester, 'Add page');
      await settleSave(tester);
      final doc = await savedDocument(h);
      expect(
        doc.pages[0].content!.background.kind,
        isNot(BackgroundKind.dotted),
      );
      expect(doc.pages[1].content!.background.kind, BackgroundKind.dotted);
    });
  });
}
