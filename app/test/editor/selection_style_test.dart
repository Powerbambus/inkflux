// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart' hide Ink;
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux_core/inkflux_core.dart';

import 'package:inkflux/editor/tool_state.dart';

import 'editor_screen_test.dart';
import 'pages_test.dart' show settleSave;
import 'select_tool_test.dart' show lasso;
import 'shape_snap_test.dart' show savedInk, startRectangle;

Future<void> openStyle(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('selection-style')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the colour of a selected stroke is changed afterwards', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(tester);
    await pickTool(tester, 'select');
    await lasso(tester);
    await openStyle(tester);
    final c = penPalette[2];
    await tester.tap(
      find.byKey(Key('style-color-${c.argb.toRadixString(16)}')),
    );
    await tester.pump();
    await settleSave(tester);
    expect((await savedInk(h)).single.color, c);

    // One undo takes it back.
    await tester.tapAt(const Offset(500, 100)); // close the sheet
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Undo'));
    await settleSave(tester);
    expect((await savedInk(h)).single.color, penPalette[0]);
  });

  testWidgets('the width of a selected shape is changed with the slider', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    final g = await startRectangle(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await g.up();
    await tester.pump();
    await settleSave(tester);
    expect((await savedInk(h)).single.baseWidth, 40);

    await pickTool(tester, 'select');
    final tap = await tester.startGesture(
      onPage(tester, 200, 300),
      kind: PointerDeviceKind.stylus,
    );
    await tap.up();
    await tester.pump();
    await openStyle(tester);
    // Right end of the slider: the widest line.
    final slider = find.byKey(const Key('style-width-slider'));
    await tester.drag(slider, const Offset(1000, 0));
    await tester.pump();
    await settleSave(tester);
    final wide = (await savedInk(h)).single;
    expect(wide, isA<ShapeElement>());
    expect(wide.baseWidth, penWidthRange.max);

    // The whole drag is one step.
    await tester.tapAt(const Offset(500, 100)); // close the sheet
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Undo'));
    await settleSave(tester);
    expect((await savedInk(h)).single.baseWidth, 40);
  });

  testWidgets('there is no style button without ink in the selection', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(tester);
    await pickTool(tester, 'select');
    await lasso(tester);
    expect(find.byKey(const Key('selection-style')), findsOneWidget);
    await tester.tap(find.byKey(const Key('selection-clear')));
    await tester.pump();
    expect(find.byKey(const Key('selection-style')), findsNothing);
  });
}
