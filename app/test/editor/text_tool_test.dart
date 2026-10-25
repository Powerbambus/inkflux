// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/editor_viewport.dart';
import 'package:inkflux_core/inkflux_core.dart';

import 'editor_screen_test.dart';
import 'pages_test.dart' show penPaletteRed, settleSave;

NoteEditor editorOf(WidgetTester tester) =>
    tester.widget<EditorViewport>(find.byType(EditorViewport)).editor;

List<TextElement> textsOnPage(WidgetTester tester) => [
  for (final l in editorOf(tester).pages[0].layers) ...l.texts,
];

Future<void> tapAt(WidgetTester tester, Offset at) async {
  final g = await tester.startGesture(at, kind: PointerDeviceKind.stylus);
  await g.up();
  await tester.pump();
  await tester.pump();
}

Future<void> dragFrom(WidgetTester tester, Offset from, Offset to) async {
  final g = await tester.startGesture(from, kind: PointerDeviceKind.stylus);
  for (var i = 1; i <= 5; i++) {
    await g.moveTo(Offset.lerp(from, to, i / 5)!);
  }
  await g.up();
  await tester.pump();
  await tester.pump();
}

/// Where the point ([fx], [fy]) of the box of [t] (0 to 1) is on the screen.
Offset onScreen(WidgetTester tester, TextElement t, double fx, double fy) {
  final state = tester.state<EditorViewportState>(find.byType(EditorViewport));
  return tester.getTopLeft(find.byType(EditorViewport)) +
      state.pageToScreen(0, Offset(t.x + t.width * fx, t.y + t.height * fy));
}

Future<Document> savedDocument(Harness h) async {
  final read = await h.storage.read(notePath);
  return (loadDocument(read.bytes) as LoadedDocument).document;
}

TextEditingController fieldController(WidgetTester tester) =>
    tester.widget<TextField>(find.byKey(const Key('text-field'))).controller!;

Future<void> undo(WidgetTester tester) async {
  await tester.tap(
    find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Undo'),
  );
  await tester.pump();
}

void main() {
  late Harness h;

  Future<void> start(WidgetTester tester) async {
    h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await pickTool(tester, 'text');
  }

  /// Writes [content] in a new text box, and leaves the field open.
  Future<void> write(
    WidgetTester tester,
    String content, {
    Offset at = const Offset(150, 200),
  }) async {
    await tapAt(tester, onPage(tester, at.dx, at.dy));
    expect(find.byKey(const Key('text-field')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('text-field')), content);
    await tester.pump();
  }

  testWidgets('a tap starts a text, typing fills it, done keeps it', (
    tester,
  ) async {
    await start(tester);
    await write(tester, 'Hello');
    expect(textsOnPage(tester).single.content, 'Hello');
    expect(find.byKey(const Key('text-bar')), findsOneWidget);
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    expect(find.byKey(const Key('text-field')), findsNothing);
    await settleSave(tester);
    final saved = [
      for (final l in (await savedDocument(h)).pages[0].content!.layers)
        ...l.texts,
    ].single;
    expect(saved.content, 'Hello');
    expect(saved.fontSize, 423);
    expect(saved.color, const InkColor(20, 24, 43, 255));
    expect(saved.font.family, 'sans-serif');
    expect(saved.width, greaterThan(0));
  });

  testWidgets('a text that stays empty leaves nothing, not even a step', (
    tester,
  ) async {
    await start(tester);
    await tapAt(tester, onPage(tester, 150, 200));
    expect(find.byKey(const Key('text-field')), findsOneWidget);
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    expect(textsOnPage(tester), isEmpty);
    expect(undoEnabled(tester), isFalse);
  });

  testWidgets('a drag makes a box of that size', (tester) async {
    await start(tester);
    await dragFrom(tester, onPage(tester, 100, 100), onPage(tester, 400, 220));
    await tester.enterText(find.byKey(const Key('text-field')), 'Box');
    await tester.pump();
    final t = textsOnPage(tester).single;
    // The box is about 300 x 120 screen pixels, so it is wider than high.
    expect(t.width / t.height, closeTo(300 / 120, 0.4));
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    expect(textsOnPage(tester).single.width, t.width);
  });

  testWidgets('the whole edit is one undo step', (tester) async {
    await start(tester);
    await write(tester, 'Hello');
    await tester.enterText(find.byKey(const Key('text-field')), 'Hello world');
    await tester.pump();
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    await undo(tester);
    expect(textsOnPage(tester), isEmpty);
  });

  testWidgets('a tap on a text edits it, and undo goes back to what it was', (
    tester,
  ) async {
    await start(tester);
    await write(tester, 'One');
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    final t = textsOnPage(tester).single;
    await tapAt(tester, onScreen(tester, t, 0.3, 0.3));
    expect(find.byKey(const Key('text-field')), findsOneWidget);
    expect(fieldController(tester).text, 'One');
    await tester.enterText(find.byKey(const Key('text-field')), 'One two');
    await tester.pump();
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    expect(textsOnPage(tester).single.content, 'One two');
    await undo(tester);
    expect(textsOnPage(tester).single.content, 'One');
  });

  testWidgets('the style buttons act on the selection, else on everything', (
    tester,
  ) async {
    await start(tester);
    await write(tester, 'Hello world');
    fieldController(tester).selection = const TextSelection(
      baseOffset: 0,
      extentOffset: 5,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('text-bold')));
    await tester.pump();
    var t = textsOnPage(tester).single;
    expect(t.bold, isFalse);
    expect((t.spans.single.start, t.spans.single.end), (0, 5));
    expect(t.spans.single.style.bold, isTrue);
    // The button shows that the selection is bold, and a second tap undoes it.
    await tester.tap(find.byKey(const Key('text-bold')));
    await tester.pump();
    expect(textsOnPage(tester).single.spans, isEmpty);

    await tester.tap(find.byKey(const Key('text-underline')));
    await tester.pump();
    t = textsOnPage(tester).single;
    expect(t.spans.single.style.underline, isTrue);
    expect((t.spans.single.start, t.spans.single.end), (0, 5));

    // Nothing selected: the whole text.
    fieldController(tester).selection = const TextSelection.collapsed(
      offset: 3,
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('text-italic')));
    await tester.pump();
    expect(textsOnPage(tester).single.italic, isTrue);
    await tester.tap(find.byKey(const Key('text-family')));
    await tester.pump();
    expect(textsOnPage(tester).single.font.generic, GenericFamily.serif);
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    await settleSave(tester);
    final saved = [
      for (final l in (await savedDocument(h)).pages[0].content!.layers)
        ...l.texts,
    ].single;
    expect(saved.italic, isTrue);
    expect(saved.font.generic, GenericFamily.serif);
    expect(saved.spans.single.style.underline, isTrue);
  });

  testWidgets('the colour and size of the toolbar apply to the text', (
    tester,
  ) async {
    await start(tester);
    await write(tester, 'Hello');
    await tester.tap(find.byKey(const Key('width-2')));
    await tester.pump();
    await tester.pump();
    expect(textsOnPage(tester).single.fontSize, 706);
    await tester.tap(find.byKey(Key('swatch-${penPaletteRed()}')));
    await tester.pump();
    await tester.pump();
    expect(textsOnPage(tester).single.color.red, 229);
  });

  testWidgets('with the select tool a text is selected, moved and deleted', (
    tester,
  ) async {
    await start(tester);
    await write(tester, 'Move me');
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    final t = textsOnPage(tester).single;
    await pickTool(tester, 'select');
    await tapAt(tester, onScreen(tester, t, 0.5, 0.5));
    expect(find.text('1 element selected'), findsOneWidget);
    expect(find.byKey(const Key('selection-edit')), findsOneWidget);
    final c = onScreen(tester, t, 0.5, 0.5);
    await dragFrom(tester, c, c + const Offset(60, 40));
    final moved = textsOnPage(tester).single;
    expect(moved.x, greaterThan(t.x));
    expect(moved.y, greaterThan(t.y));
    expect(moved.content, 'Move me');
    await tester.tap(find.byKey(const Key('selection-delete')));
    await tester.pump();
    expect(textsOnPage(tester), isEmpty);
    await undo(tester);
    expect(textsOnPage(tester), hasLength(1));
  });

  testWidgets('a handle stretches the text box, the text wraps again', (
    tester,
  ) async {
    await start(tester);
    await dragFrom(tester, onPage(tester, 100, 100), onPage(tester, 400, 220));
    await tester.enterText(find.byKey(const Key('text-field')), 'Box');
    await tester.pump();
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    final t = textsOnPage(tester).single;
    await pickTool(tester, 'select');
    await tapAt(tester, onScreen(tester, t, 0.5, 0.5));
    final corner = onScreen(tester, t, 1, 1);
    await dragFrom(tester, corner, corner + const Offset(-60, 30));
    final r = textsOnPage(tester).single;
    expect(r.width, lessThan(t.width));
    expect(r.height, greaterThan(t.height));
    expect(r.x, t.x);
    expect(r.y, t.y);
  });

  testWidgets('the edit button of the selection opens the field', (
    tester,
  ) async {
    await start(tester);
    await write(tester, 'Again');
    await tester.tap(find.byKey(const Key('text-done')));
    await tester.pump();
    final t = textsOnPage(tester).single;
    await pickTool(tester, 'select');
    await tapAt(tester, onScreen(tester, t, 0.5, 0.5));
    await tester.tap(find.byKey(const Key('selection-edit')));
    await tester.pump();
    await tester.pump();
    expect(fieldController(tester).text, 'Again');
  });

  testWidgets('another tool ends the edit and keeps the text', (tester) async {
    await start(tester);
    await write(tester, 'Stay');
    await pickTool(tester, 'pen');
    expect(find.byKey(const Key('text-field')), findsNothing);
    expect(textsOnPage(tester).single.content, 'Stay');
  });
}
