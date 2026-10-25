// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/editor_viewport.dart';
import 'package:inkflux/editor/tool_store.dart';
import 'package:inkflux/library/new_note.dart';
import 'package:inkflux/settings/app_settings.dart';

import '../editor/editor_screen_test.dart';

void main() {
  test('the new-note defaults map to the dialog start', () {
    var c = newNoteChoiceFor(const NewNoteDefaults());
    expect(c.paper, Paper.blank);
    expect(c.paperColor, PaperColorMode.auto);
    expect(c.size.id, 'a4');
    expect(c.landscape, isFalse);

    c = newNoteChoiceFor(
      const NewNoteDefaults(
        paper: DefaultPaper.dark,
        format: DefaultPageFormat.letter,
        orientation: DefaultOrientation.landscape,
      ),
    );
    expect(c.paper, Paper.blank);
    expect(c.paperColor, PaperColorMode.dark);
    expect(c.size.id, 'letter');
    expect(c.landscape, isTrue);

    expect(
      newNoteChoiceFor(const NewNoteDefaults(paper: DefaultPaper.lined)).paper,
      Paper.ruled,
    );
    expect(
      newNoteChoiceFor(const NewNoteDefaults(paper: DefaultPaper.dotted)).paper,
      Paper.dots,
    );
    expect(
      newNoteChoiceFor(const NewNoteDefaults(paper: DefaultPaper.grid)).paper,
      Paper.grid,
    );
  });

  testWidgets('the autosave delay comes from the settings', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(
      tester,
      h,
      settings: const AppSettings(editor: EditorSettings(autosaveSeconds: 10)),
    );
    await drag(tester);
    await tester.pump(const Duration(seconds: 5));
    expect(saveText(tester), 'Unsaved changes');
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    expect(saveText(tester), 'Saved');
  });

  testWidgets('the default autosave delay is five seconds', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h, settings: const AppSettings());
    await drag(tester);
    await tester.pump(const Duration(seconds: 3));
    expect(saveText(tester), 'Unsaved changes');
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(saveText(tester), 'Saved');
  });

  testWidgets('"only the pen draws" off lets a finger draw', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(
      tester,
      h,
      settings: const AppSettings(input: InputSettings(onlyPenDraws: false)),
    );
    final tools = tester
        .widget<EditorViewport>(find.byType(EditorViewport))
        .tools;
    expect(tools.fingerDraws, isTrue);
  });

  testWidgets('"only the pen draws" on keeps fingers for the page', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h, settings: const AppSettings());
    final tools = tester
        .widget<EditorViewport>(find.byType(EditorViewport))
        .tools;
    expect(tools.fingerDraws, isFalse);
  });

  testWidgets('without "remember the last tool" nothing is saved', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    final store = MemoryToolStore();
    await pumpEditor(
      tester,
      h,
      toolStore: store,
      settings: const AppSettings(editor: EditorSettings(rememberTool: false)),
    );
    await pickTool(tester, 'highlighter');
    await tester.pump(const Duration(seconds: 2));
    expect(store.saves, 0);
  });

  testWidgets('with "remember the last tool" the tool is saved', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    final store = MemoryToolStore();
    await pumpEditor(
      tester,
      h,
      toolStore: store,
      settings: const AppSettings(),
    );
    await pickTool(tester, 'highlighter');
    await tester.pump(const Duration(seconds: 2));
    expect(store.saves, greaterThan(0));
  });

  /// Pinches with two fingers from [from] to [to] pixels apart and returns
  /// the zoom before and after.
  Future<(double, double)> pinch(
    WidgetTester tester,
    GestureSettings g, {
    required double from,
    required double to,
  }) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h, settings: AppSettings(gestures: g));
    await pickTool(tester, 'select');
    final state = tester.state<EditorViewportState>(
      find.byType(EditorViewport),
    );
    final before = state.zoom;
    final center = tester.getCenter(find.byType(EditorViewport));
    Future<TestGesture> f(Offset at) =>
        tester.startGesture(at, kind: PointerDeviceKind.touch);
    final a = await f(center - Offset(from / 2, 0));
    final b = await f(center + Offset(from / 2, 0));
    await a.moveTo(center - Offset(to / 2, 0));
    await b.moveTo(center + Offset(to / 2, 0));
    await a.up();
    await b.up();
    await tester.pump();
    return (before, state.zoom);
  }

  testWidgets('the largest zoom comes from the settings', (tester) async {
    final (_, zoom) = await pinch(
      tester,
      const GestureSettings(zoomMax: 2.0),
      from: 40,
      to: 900,
    );
    expect(zoom, closeTo(2.0, 0.001));
  });

  testWidgets('the default largest zoom is 8', (tester) async {
    final (_, zoom) = await pinch(
      tester,
      const GestureSettings(),
      from: 20,
      to: 900,
    );
    expect(zoom, closeTo(8.0, 0.001));
  });

  testWidgets('the smallest zoom comes from the settings', (tester) async {
    final (fit, zoom) = await pinch(
      tester,
      const GestureSettings(zoomMin: 0.9),
      from: 400,
      to: 10,
    );
    expect(zoom, closeTo(fit * 0.9, 0.001));
  });

  testWidgets('the default smallest zoom is half the fit zoom', (tester) async {
    final (fit, zoom) = await pinch(
      tester,
      const GestureSettings(),
      from: 400,
      to: 10,
    );
    expect(zoom, closeTo(fit * 0.5, 0.001));
  });
}
