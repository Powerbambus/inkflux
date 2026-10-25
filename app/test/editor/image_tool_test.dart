// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/editor_viewport.dart';
import 'package:inkflux/render/units.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../library/helpers.dart';
import 'editor_screen_test.dart';
import 'image_helpers.dart';
import 'pages_test.dart' show settleSave;

NoteEditor editorOf(WidgetTester tester) =>
    tester.widget<EditorViewport>(find.byType(EditorViewport)).editor;

List<AssetElement> assetsOnPage(WidgetTester tester) => [
  for (final l in editorOf(tester).pages[0].layers) ...l.assets,
];

/// The picker, the file and the decoder are real asynchronous work, but the
/// widgets only go on when the test pumps: real time and pumps take turns.
Future<void> settle(WidgetTester tester, {int rounds = 12}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }
}

/// Adds an image of [w] by [h] pixels through the toolbar.
Future<void> addImage(
  WidgetTester tester,
  FakeFileExchange exchange, {
  int w = 400,
  int h = 200,
}) async {
  final png = await makePng(tester, w, h);
  exchange.nextImage = pickOf('picture.png', png);
  await tester.tap(find.byKey(const Key('tool-image')));
  await settle(tester);
}

/// Where the point ([fx], [fy]) of the image (0 to 1 each) is on the screen.
/// The first image that was placed: the middle of the view was its center.
late AssetElement placed;

Offset onScreen(WidgetTester tester, AssetElement a, double fx, double fy) {
  final state = tester.state<EditorViewportState>(find.byType(EditorViewport));
  final scale = state.zoom * logicalPxPerCoord;
  // The new image is centered on the middle of the view.
  final center = tester.getCenter(find.byType(EditorViewport));
  final first = placed;
  return center +
      Offset(
        (a.x + a.width * fx - (first.x + first.width / 2)) * scale,
        (a.y + a.height * fy - (first.y + first.height / 2)) * scale,
      );
}

Future<void> dragFrom(WidgetTester tester, Offset from, Offset to) async {
  final g = await tester.startGesture(from, kind: PointerDeviceKind.stylus);
  for (var i = 1; i <= 5; i++) {
    await g.moveTo(Offset.lerp(from, to, i / 5)!);
  }
  await g.up();
  await tester.pump();
}

Future<Document> savedDocument(Harness h) async {
  final read = await h.storage.read(notePath);
  return (loadDocument(read.bytes) as LoadedDocument).document;
}

void main() {
  late FakeFileExchange exchange;
  late Harness h;
  late AssetElement first;

  setUp(() => exchange = FakeFileExchange());

  Future<void> start(WidgetTester tester, {int w = 400, int h2 = 200}) async {
    h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h, exchange: exchange);
    await addImage(tester, exchange, w: w, h: h2);
    first = assetsOnPage(tester).single;
    placed = first;
  }

  testWidgets('the image button places the picture, selected', (tester) async {
    await start(tester);
    expect(assetsOnPage(tester), hasLength(1));
    expect(find.text('1 element selected'), findsOneWidget);
    expect(find.byKey(const Key('selection-crop')), findsOneWidget);
    // The aspect ratio is kept.
    expect(first.width / first.height, closeTo(2, 0.01));
    // It is on the page and the select tool is active now.
    final page = editorOf(tester).pages[0];
    expect(first.x, greaterThanOrEqualTo(0));
    expect(first.x + first.width, lessThanOrEqualTo(page.width));
    await settleSave(tester);
    final doc = await savedDocument(h);
    final saved = [for (final l in doc.pages[0].content!.layers) ...l.assets]
        .single;
    expect(saved.status, isA<AssetUsable>());
    expect(doc.assets.containsKey(saved.assetPath), isTrue);
    expect(first.assetPath, saved.assetPath);
  });

  testWidgets('a file that is not an image is refused with a message', (
    tester,
  ) async {
    h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h, exchange: exchange);
    exchange.nextImage = pickOf('a.txt', Uint8List.fromList([1, 2, 3, 4]));
    await tester.tap(find.byKey(const Key('tool-image')));
    await settle(tester);
    expect(
      find.text('This file is not an image that can be added.'),
      findsOneWidget,
    );
    expect(assetsOnPage(tester), isEmpty);
  });

  testWidgets('cancelling the picker does nothing', (tester) async {
    h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h, exchange: exchange);
    await tester.tap(find.byKey(const Key('tool-image')));
    await settle(tester, rounds: 3);
    expect(assetsOnPage(tester), isEmpty);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('dragging the selected image moves it, in one undo step', (
    tester,
  ) async {
    await start(tester);
    final center = onScreen(tester, first, 0.5, 0.5);
    await dragFrom(tester, center, center + const Offset(60, 40));
    final moved = assetsOnPage(tester).single;
    expect(moved.x, greaterThan(first.x));
    expect(moved.y, greaterThan(first.y));
    expect(moved.width, first.width);
    await tester.tap(
      find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Undo'),
    );
    await tester.pump();
    // Undo takes the move back; the image is not selected any more.
    expect(assetsOnPage(tester).single.x, first.x);
    expect(find.text('1 element selected'), findsNothing);
  });

  testWidgets('a corner handle resizes and keeps the proportions', (
    tester,
  ) async {
    await start(tester);
    final corner = onScreen(tester, first, 1, 1);
    await dragFrom(tester, corner, corner + const Offset(60, 60));
    final a = assetsOnPage(tester).single;
    expect(a.width, greaterThan(first.width));
    expect(a.width / a.height, closeTo(2, 0.02));
    // The opposite corner stays.
    expect(a.x, first.x);
    expect(a.y, first.y);
    // A side handle stretches on one axis only.
    final side = onScreen(tester, a, 0.5, 1);
    await dragFrom(tester, side, side + const Offset(0, -30));
    final b = assetsOnPage(tester).single;
    expect(b.height, lessThan(a.height));
    expect(b.width, a.width);
  });

  testWidgets('cropping shows part of the picture, and resetting shows all', (
    tester,
  ) async {
    await start(tester);
    await tester.tap(find.byKey(const Key('selection-crop')));
    await tester.pump();
    final right = onScreen(tester, first, 1, 0.5);
    await dragFrom(
      tester,
      right,
      right - Offset(first.width * 0.25 * 0.0, 0) - const Offset(40, 0),
    );
    final cropped = assetsOnPage(tester).single;
    expect(cropped.crop, isNotNull);
    expect(cropped.crop!.width, lessThan(400));
    expect(cropped.crop!.height, 200);
    expect(cropped.width, lessThan(first.width));
    // The scale of what is shown stays the same.
    expect(
      cropped.crop!.width / cropped.width,
      closeTo(400 / first.width, 0.01),
    );
    expect(cropped.x, first.x);
    expect(find.byKey(const Key('selection-crop-reset')), findsOneWidget);

    await tester.tap(find.byKey(const Key('selection-crop-reset')));
    await tester.pump();
    final reset = assetsOnPage(tester).single;
    expect(reset.crop, isNull);
    expect(reset.width, closeTo(first.width, 2));
    expect(find.byKey(const Key('selection-crop-reset')), findsNothing);
    await settleSave(tester);
  });

  testWidgets('a crop is saved with the page', (tester) async {
    await start(tester);
    await tester.tap(find.byKey(const Key('selection-crop')));
    await tester.pump();
    final bottom = onScreen(tester, first, 0.5, 1);
    await dragFrom(tester, bottom, bottom - const Offset(0, 25));
    await settleSave(tester);
    final doc = await savedDocument(h);
    final saved = [for (final l in doc.pages[0].content!.layers) ...l.assets]
        .single;
    expect(saved.crop, isNotNull);
    expect(saved.crop!.y, 0);
    expect(saved.crop!.height, lessThan(200));
  });

  testWidgets(
    'deleting removes the image and its file, undo brings both back',
    (tester) async {
      await start(tester);
      await settleSave(tester);
      await tester.tap(find.byKey(const Key('selection-delete')));
      await tester.pump();
      expect(assetsOnPage(tester), isEmpty);
      expect(find.text('1 element selected'), findsNothing);
      await settleSave(tester);
      var doc = await savedDocument(h);
      expect(doc.assets, isEmpty);

      await tester.tap(
        find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Undo'),
      );
      await tester.pump();
      expect(assetsOnPage(tester), hasLength(1));
      await settleSave(tester);
      doc = await savedDocument(h);
      expect(doc.assets, hasLength(1));
    },
  );

  testWidgets('the order buttons put an image in front of or behind another', (
    tester,
  ) async {
    await start(tester);
    // A second image, other pixels so that it is another file.
    await addImage(tester, exchange, w: 300, h: 300);
    final ids = [for (final a in assetsOnPage(tester)) a.id];
    expect(ids, hasLength(2));
    await tester.tap(find.byKey(const Key('selection-back')));
    await tester.pump();
    expect([for (final a in assetsOnPage(tester)) a.id], ids.reversed.toList());
    await tester.tap(find.byKey(const Key('selection-front')));
    await tester.pump();
    expect([for (final a in assetsOnPage(tester)) a.id], ids);
  });

  testWidgets(
    'a tap with the select tool selects an image, a tap beside clears',
    (tester) async {
      await start(tester);
      await tester.tap(find.byKey(const Key('selection-clear')));
      await tester.pump();
      expect(find.text('1 element selected'), findsNothing);
      final center = onScreen(tester, first, 0.5, 0.5);
      final g = await tester.startGesture(
        center,
        kind: PointerDeviceKind.stylus,
      );
      await g.up();
      await tester.pump();
      expect(find.text('1 element selected'), findsOneWidget);
      final beside =
          tester.getTopLeft(find.byType(EditorViewport)) + const Offset(30, 30);
      final g2 = await tester.startGesture(
        beside,
        kind: PointerDeviceKind.stylus,
      );
      await g2.up();
      await tester.pump();
      expect(find.text('1 element selected'), findsNothing);
    },
  );

  testWidgets('a lasso selects the image together with ink', (tester) async {
    await start(tester);
    await tester.tap(find.byKey(const Key('selection-clear')));
    await tester.pump();
    await pickTool(tester, 'pen');
    final c = onScreen(tester, first, 0.5, 0.5);
    await dragFrom(tester, c - const Offset(20, 0), c + const Offset(20, 10));
    await pickTool(tester, 'select');
    final area = tester.getRect(find.byType(EditorViewport));
    final g = await tester.startGesture(
      area.topLeft + const Offset(30, 30),
      kind: PointerDeviceKind.stylus,
    );
    for (final p in [
      area.topRight + const Offset(-5, 5),
      area.bottomRight - const Offset(5, 5),
      area.bottomLeft + const Offset(5, -5),
    ]) {
      await g.moveTo(p);
    }
    await g.up();
    await tester.pump();
    expect(find.text('2 elements selected'), findsOneWidget);
    // No crop button for a mixed selection.
    expect(find.byKey(const Key('selection-crop')), findsNothing);
    final inkBefore = await h.inkInStorage();
    await dragFrom(tester, c, c + const Offset(30, 30));
    final moved = assetsOnPage(tester).single;
    expect(moved.x, greaterThan(first.x));
    // One undo takes both back.
    await tester.tap(
      find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Undo'),
    );
    await tester.pump();
    expect(assetsOnPage(tester).single.x, first.x);
    expect(inkBefore, 0);
  });
}
