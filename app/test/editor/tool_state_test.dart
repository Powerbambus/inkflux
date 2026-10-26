// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/tool_state.dart';
import 'package:inkflux/editor/tool_store.dart';

void main() {
  test('the state survives a round trip through JSON', () {
    final a = ToolState()
      ..tool = EditorTool.pencil
      ..fingerDraws = true
      ..shapeSnap = false
      ..eraserMode = EraserMode.partialStroke
      ..setColor(EditorTool.pencil, penPalette[2])
      ..setWidth(EditorTool.highlighter, 600)
      ..tool = EditorTool.eraser;
    final b = ToolState()..restore(a.toJson());
    expect(b.tool, EditorTool.eraser);
    expect(b.lastBrush, EditorTool.pencil);
    expect(b.fingerDraws, isTrue);
    expect(b.shapeSnap, isFalse);
    expect(b.eraserMode, EraserMode.partialStroke);
    expect(ToolState().eraserMode, EraserMode.wholeStroke);
    expect(ToolState().shapeSnap, isTrue);
    expect(b.colorOf(EditorTool.pencil), penPalette[2]);
    expect(b.widthOf(EditorTool.highlighter), 600);
  });

  test('the eraser and the selection keep showing the last drawing tool', () {
    final s = ToolState()..tool = EditorTool.highlighter;
    expect(s.styleTool, EditorTool.highlighter);
    expect(s.styleActive, isTrue);
    s.tool = EditorTool.select;
    expect(s.styleTool, EditorTool.highlighter);
    expect(s.styleActive, isFalse);
    s.tool = EditorTool.eraser;
    expect(s.styleTool, EditorTool.highlighter);
    final b = ToolState()..restore(s.toJson());
    expect(b.tool, EditorTool.eraser);
    expect(b.styleTool, EditorTool.highlighter);
  });

  test('damaged settings keep the defaults and widths stay in range', () {
    final s = ToolState()
      ..restore({
        'tool': 'chisel',
        'last_brush': 'eraser',
        'finger_draws': 'yes',
        'colors': {'ballpoint': 'red', 'highlighter': 0x00FF0000},
        'widths': {'ballpoint': 100000, 'pencil': 1, 'fountain': 2.5},
      });
    expect(s.tool, EditorTool.ballpoint);
    expect(s.lastBrush, EditorTool.ballpoint);
    expect(s.fingerDraws, isFalse);
    expect(s.colorOf(EditorTool.ballpoint), penPalette[0]);
    // The highlighter keeps its own alpha.
    expect(s.colorOf(EditorTool.highlighter)!.alpha, highlighterAlpha);
    expect(s.widthOf(EditorTool.ballpoint), penWidthRange.max);
    expect(s.widthOf(EditorTool.pencil), penWidthRange.min);
    expect(s.widthOf(EditorTool.fountain), 70);
    ToolState().restore('not a map');
  });

  test('changes are saved after a moment, and at once on dispose', () async {
    final store = MemoryToolStore();
    final state = ToolState();
    final saver = ToolStatePersistence(
      state,
      store,
      delay: const Duration(milliseconds: 20),
    );
    await Future<void>.delayed(Duration.zero);
    state.setWidth(EditorTool.ballpoint, 90);
    expect(store.saves, 0);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(store.saves, 1);
    state.tool = EditorTool.highlighter;
    await saver.dispose();
    expect(store.saves, 2);
    expect((store.json! as Map)['tool'], 'highlighter');
  });

  test('the file store writes JSON and reads damaged files as none', () async {
    final dir = await Directory.systemTemp.createTemp('tools');
    addTearDown(() => dir.delete(recursive: true));
    final store = FileToolStore('${dir.path}/sub/tools.json');
    expect(await store.load(), isNull);
    await store.save(ToolState().toJson());
    expect(await store.load(), isA<Map<String, Object?>>());
    await File('${dir.path}/sub/tools.json').writeAsString('{ broken');
    expect(await store.load(), isNull);
  });
}
