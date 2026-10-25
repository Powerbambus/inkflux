// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../editor/editor_screen_test.dart';
import '../library/helpers.dart';

/// Chooses "Export as PDF" and lets the export run: its pictures are made
/// outside of the fake clock, the pause between pages is on it.
Future<void> exportPdf(WidgetTester tester, FakeFileExchange exchange) async {
  exchange.saved.clear();
  await tester.tap(find.byKey(const Key('more-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Export as PDF'));
  for (var i = 0; i < 20 && exchange.saved.isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the editor exports the note with its unsaved changes', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    final exchange = FakeFileExchange();
    await pumpEditor(tester, h, exchange: exchange);

    await exportPdf(tester, exchange);
    expect(exchange.saved, hasLength(1));
    expect(exchange.saved.single.$1, 'Note.pdf');
    final without = exchange.saved.single.$2;
    expect(String.fromCharCodes(without.take(5)), '%PDF-');

    await drag(tester);
    expect(saveText(tester), 'Unsaved changes');
    await exportPdf(tester, exchange);
    expect(exchange.saved, hasLength(1));
    // The stroke is in the file: the page has more to draw.
    expect(exchange.saved.single.$2.length, greaterThan(without.length));
    // Exporting does not save the note.
    expect(saveText(tester), 'Unsaved changes');
    expect(await h.inkInStorage(), 0);
    // Let the pending save run before the test ends.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
  });
}
