// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/settings/app_settings.dart';
import 'package:onf_format/onf_format.dart';

import '../library/helpers.dart';

void main() {
  Future<MemorySettingsStore> openSection(
    WidgetTester tester,
    String section, {
    AppSettings settings = configuredSettings,
  }) async {
    final store = await pumpApp(
      tester,
      storage: newStorage(),
      settings: settings,
    );
    await tester.tap(find.byTooltip('Settings').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(section));
    await tester.pumpAndSettle();
    return store;
  }

  testWidgets('new-note defaults are saved', (tester) async {
    final store = await openSection(tester, 'New notes');
    await tester.tap(find.text('A5'));
    await tester.tap(find.text('Landscape'));
    await tester.pumpAndSettle();
    expect(store.settings.newNotes.format, DefaultPageFormat.a5);
    expect(store.settings.newNotes.orientation, DefaultOrientation.landscape);

    await tester.tap(find.byType(DropdownButton<DefaultPaper>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Grid').last);
    await tester.pumpAndSettle();
    expect(store.settings.newNotes.paper, DefaultPaper.grid);
  });

  testWidgets('the new-note dialog starts with the defaults', (tester) async {
    final storage = newStorage();
    await pumpApp(
      tester,
      storage: storage,
      settings: configuredSettings.copyWith(
        newNotes: const NewNoteDefaults(
          paper: DefaultPaper.grid,
          format: DefaultPageFormat.letter,
          orientation: DefaultOrientation.landscape,
        ),
      ),
    );
    await tester.tap(find.text('New note'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();
    final doc = readOnf((await storage.read(p('Untitled note.onf'))).bytes);
    final page = doc.document.pages.single;
    expect(page.width, 27940);
    expect(page.height, 21590);
    expect(page.background.type, 'grid');
  });

  testWidgets('pen and input settings are saved', (tester) async {
    final store = await openSection(tester, 'Pen & input');
    await tester.tap(find.text('Only the pen draws'));
    await tester.tap(find.text('Part of a stroke'));
    await tester.pumpAndSettle();
    expect(store.settings.input.onlyPenDraws, isFalse);
    expect(store.settings.input.eraserMode, EraserMode.partialStroke);
  });

  testWidgets('a slider saves when released', (tester) async {
    final store = await openSection(tester, 'Pen & input');
    await tester.drag(find.byType(Slider), const Offset(400, 0));
    await tester.pumpAndSettle();
    expect(store.settings.input.smoothing, 10);
  });

  testWidgets('editor settings are saved', (tester) async {
    final store = await openSection(tester, 'Editor');
    await tester.tap(find.text('Remember the last tool'));
    await tester.pumpAndSettle();
    expect(store.settings.editor.rememberTool, isFalse);
    await tester.drag(find.byType(Slider), const Offset(-2000, 0));
    await tester.pumpAndSettle();
    expect(store.settings.editor.autosaveSeconds, 1);
  });

  testWidgets('gesture limits are saved', (tester) async {
    final store = await openSection(tester, 'Gestures');
    await tester.drag(find.byType(Slider).last, const Offset(-2000, 0));
    await tester.pumpAndSettle();
    expect(store.settings.gestures.zoomMax, 2.0);
  });
}
