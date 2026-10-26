// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:inkflux_core/inkflux_core.dart';
import 'package:test/test.dart';

import 'corpus.dart';

NoteEditor open(String name) {
  final bytes = corpusBytes(name);
  final doc = (loadDocument(bytes) as LoadedDocument).document;
  return NoteEditor(doc, bytes);
}

Stroke stroke(int id) => Stroke(
  id: id,
  tool: PenTool.ballpoint,
  sourceToolType: 0,
  color: const InkColor(10, 20, 30, 255),
  baseWidth: 80,
  createdAt: 1781433600000,
  points: [
    StrokePoint(x: 1000, y: 1000, pressure: 40, timestamp: 0),
    StrokePoint(x: 1300, y: 1100, pressure: 200, timestamp: 8),
  ],
);

List<int> numbers(NoteEditor e) => [
  for (final l in e.pages[0].layers) l.number,
];

void main() {
  group('active layer', () {
    test('new ink goes to the chosen layer, not the top one', () {
      final e = open('synthetic-layers.onf');
      final first = e.pages[0].layers.first.number;
      e.setActiveLayer(0, first);
      e.addInk(0, stroke(900));
      expect(e.pages[0].layer(first).ink.last.id, 900);
      expect(e.pages[0].layers.last.ink.any((i) => i.id == 900), isFalse);
    });

    test('without a choice the top layer is used', () {
      final e = open('synthetic-layers.onf');
      expect(e.activeLayer(0), e.pages[0].layers.last.number);
    });

    test('a number outside 1 to 65535 is refused', () {
      final e = open('synthetic-minimal.onf');
      expect(() => e.setActiveLayer(0, 0), throwsRangeError);
      expect(() => e.setActiveLayer(0, 65536), throwsRangeError);
    });
  });

  group('new layers', () {
    test('a layer above the active one is drawn above it and is active', () {
      final e = open('synthetic-layers.onf');
      final before = numbers(e);
      final n = e.addLayer(0, above: true);
      expect(n, greaterThan(before.last));
      expect(e.activeLayer(0), n);
      expect(e.pages[0].layerNumbers, [...before, n]);
      expect(numbers(e), before, reason: 'no content yet, so no layer yet');
    });

    test('a layer below the lowest one gets a number of at least 1', () {
      final e = open('synthetic-layers.onf');
      e.setActiveLayer(0, e.pages[0].layers.first.number);
      final n = e.addLayer(0, above: false);
      expect(n, inInclusiveRange(1, e.pages[0].layers.first.number - 1));
      expect(e.pages[0].layerNumbers.first, n);
    });

    test('an empty layer is not written; one with ink is', () {
      final e = open('synthetic-layers.onf');
      final count = e.pages[0].layers.length;
      e.addLayer(0, above: true);
      expect(e.hasUnsavedChanges, isFalse);
      e.addInk(0, stroke(901));
      final plan = e.prepareSave(now: DateTime.utc(2026))!;
      final doc = (loadDocument(plan.bytes) as LoadedDocument).document;
      expect(doc.pages[0].content!.layers.length, count + 1);
      expect(doc.pages[0].content!.layers.last.ink.single.id, 901);
    });

    test(
      'with no free number between layers they are renumbered (undoable)',
      () {
        final e = open('synthetic-minimal.onf');
        e.setActiveLayer(0, 5);
        e.addInk(0, stroke(1));
        e.setActiveLayer(0, 6);
        e.addInk(0, stroke(2));
        e.setActiveLayer(0, 5);
        final n = e.addLayer(0, above: true);
        expect(e.pages[0].layerNumbers.length, 3);
        expect(e.pages[0].layerNumbers[1], n);
        // The content kept its order: stroke 1 below the new layer, 2 above.
        expect(e.pages[0].layers.first.ink.single.id, 1);
        expect(e.pages[0].layers.last.ink.single.id, 2);
        expect(e.pages[0].layers.first.number, lessThan(n));
        expect(e.pages[0].layers.last.number, greaterThan(n));
        expect(e.undo(), isTrue);
        expect(numbers(e), [5, 6]);
      },
    );
  });

  group('moving a layer', () {
    test('swaps the drawing order with the neighbour; undo restores it', () {
      final e = open('synthetic-layers.onf');
      final low = e.pages[0].layers.first;
      final lowInk = low.ink.map((i) => i.id).toList();
      expect(e.moveLayer(0, low.number, up: true), isTrue);
      expect(e.pages[0].layers[1].ink.map((i) => i.id).toList(), lowInk);
      expect(e.hasUnsavedChanges, isTrue);
      expect(e.undo(), isTrue);
      expect(e.pages[0].layers.first.ink.map((i) => i.id).toList(), lowInk);
    });

    test('the active layer keeps its content when it moves', () {
      final e = open('synthetic-layers.onf');
      final low = e.pages[0].layers.first;
      e.setActiveLayer(0, low.number);
      e.moveLayer(0, low.number, up: true);
      expect(identical(e.pages[0].layer(e.activeLayer(0)), low), isTrue);
    });

    test('the top layer cannot move up', () {
      final e = open('synthetic-layers.onf');
      expect(e.moveLayer(0, e.pages[0].layers.last.number, up: true), isFalse);
    });
  });
}
