// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:inkflux_core/inkflux_core.dart';
import 'package:test/test.dart';

import 'corpus.dart';

Stroke line({
  int id = 1,
  PenTool tool = PenTool.ballpoint,
  int width = 40,
  List<(int, int)> at = const [(0, 0), (1000, 0), (2000, 0), (3000, 0)],
  bool timestamps = true,
}) => Stroke(
  id: id,
  tool: tool,
  sourceToolType: tool.index,
  color: const InkColor(1, 2, 3, 255),
  baseWidth: width,
  createdAt: 5,
  hasTimestamps: timestamps,
  points: [
    for (var i = 0; i < at.length; i++)
      StrokePoint(
        x: at[i].$1,
        y: at[i].$2,
        pressure: 100 + i * 10,
        timestamp: timestamps ? 100 + i * 10 : null,
      ),
  ],
);

NoteEditor open() {
  final bytes = corpusBytes('synthetic-minimal.onf');
  final doc = (loadDocument(bytes) as LoadedDocument).document;
  return NoteEditor(doc, bytes);
}

void main() {
  group('eraseFromStroke', () {
    test('a disc away from the path changes nothing', () {
      expect(eraseFromStroke(line(), 1500, 900, 500, () => 9), isNull);
    });

    test('the middle is cut out and the ends lie on the border', () {
      var next = 10;
      final parts = eraseFromStroke(line(), 1500, 0, 300, () => next++)!;
      expect(parts, hasLength(2));
      expect(parts[0].id, 1);
      expect(parts[1].id, 10);
      expect(parts[0].points.map((p) => p.x), [0, 1000, 1200]);
      expect(parts[1].points.map((p) => p.x), [1800, 2000, 3000]);
      // Pressure and time are interpolated at the cut.
      expect(parts[0].points.last.pressure, 112);
      expect(parts[0].points.last.timestamp, 12);
      // Time starts at 0 in every part.
      expect(parts[0].points.first.timestamp, 0);
      expect(parts[1].points.first.timestamp, 0);
      for (final s in parts) {
        expect(s.color, line().color);
        expect(s.baseWidth, 40);
        expect(s.createdAt, 5);
      }
    });

    test('the width of the line widens the cut only through the reach', () {
      final parts = eraseFromStroke(line(), 1500, 0, 400, () => 2)!;
      expect(parts[0].points.last.x, 1100);
      expect(parts[1].points.first.x, 1900);
    });

    test('a cut at the start or the end leaves one part', () {
      final head = eraseFromStroke(line(), 0, 0, 200, () => 2)!;
      expect(head, hasLength(1));
      expect(head.single.id, 1);
      expect(head.single.points.first.x, 200);
      final tail = eraseFromStroke(line(), 3000, 0, 200, () => 2)!;
      expect(tail.single.points.last.x, 2800);
    });

    test('a disc over the whole stroke leaves nothing', () {
      expect(eraseFromStroke(line(), 1500, 0, 5000, () => 2), isEmpty);
    });

    test('a disc between two samples cuts the segment', () {
      final parts = eraseFromStroke(
        line(at: const [(0, 0), (3000, 0)]),
        1500,
        0,
        200,
        () => 7,
      )!;
      expect(parts, hasLength(2));
      expect(parts[0].points.map((p) => p.x), [0, 1300]);
      expect(parts[1].points.map((p) => p.x), [1700, 3000]);
    });

    test('a dot is erased or kept', () {
      final dot = line(at: const [(500, 500)]);
      expect(eraseFromStroke(dot, 500, 500, 10, () => 2), isEmpty);
      expect(eraseFromStroke(dot, 900, 500, 10, () => 2), isNull);
    });

    test('a fountain pen gets no taper at a cut end, others keep flags', () {
      final f = eraseFromStroke(
        line(tool: PenTool.fountain),
        1500,
        0,
        300,
        () => 2,
      )!;
      expect(f[0].noTaperStart, isFalse);
      expect(f[0].noTaperEnd, isTrue);
      expect(f[1].noTaperStart, isTrue);
      expect(f[1].noTaperEnd, isFalse);
      final b = eraseFromStroke(line(), 1500, 0, 300, () => 2)!;
      expect(b.any((s) => s.noTaperStart || s.noTaperEnd), isFalse);
    });

    test('a stroke without timestamps stays without', () {
      final parts = eraseFromStroke(
        line(timestamps: false),
        1500,
        0,
        300,
        () => 2,
      )!;
      expect(parts.every((s) => !s.hasTimestamps), isTrue);
      expect(
        parts.every((s) => s.points.every((p) => p.timestamp == null)),
        isTrue,
      );
    });
  });

  group('eraseInkPartial', () {
    test('cuts a stroke, keeps its place, and one undo puts it back', () {
      final e = open();
      e.addInk(0, line(id: 1));
      e.addInk(0, line(id: 2, at: const [(0, 500), (3000, 500)]));
      expect(e.eraseInkPartial(0, 1500, 0, 300), 1);
      final ink = e.pages[0].layers.last.ink;
      expect(ink.map((i) => i.id), [1, 3, 2]);
      expect(e.undo(), isTrue);
      expect(e.pages[0].layers.last.ink.map((i) => i.id), [1, 2]);
      expect((e.pages[0].layers.last.ink.first as Stroke).points, hasLength(4));
      expect(e.redo(), isTrue);
      expect(e.pages[0].layers.last.ink.map((i) => i.id), [1, 3, 2]);
    });

    test('new ids are unique on the page, also for several strokes', () {
      final e = open();
      e.addInk(0, line(id: 1));
      e.addInk(0, line(id: 2, at: const [(0, 100), (3000, 100)]));
      e.eraseInkPartial(0, 1500, 50, 300);
      final ids = e.pages[0].layers.last.ink.map((i) => i.id).toList();
      expect(ids.toSet(), hasLength(ids.length));
      expect(ids, hasLength(4));
    });

    test('a touched shape is deleted whole', () {
      final e = open();
      e.addInk(
        0,
        const ShapeElement(
          id: 5,
          tool: PenTool.ballpoint,
          sourceToolType: 0,
          color: InkColor.black,
          baseWidth: 40,
          geometry: RectangleGeometry(
            cx: 1000,
            cy: 1000,
            width: 1000,
            height: 600,
            rotation: 0,
          ),
        ),
      );
      expect(e.eraseInkPartial(0, 1000, 1000, 50), 0);
      expect(e.eraseInkPartial(0, 1000, 700, 50), 1);
      expect(e.pages[0].layers.last.ink, isEmpty);
      e.undo();
      expect(e.pages[0].layers.last.ink.single.id, 5);
    });

    test('a drag of cuts is one undo step and is saved without the erased', () {
      final e = open();
      e.addInk(0, line(id: 1));
      e.beginGroup('Erase');
      e.eraseInkPartial(0, 500, 0, 100);
      e.eraseInkPartial(0, 1500, 0, 100);
      e.eraseInkPartial(0, 2500, 0, 100);
      e.endGroup();
      expect(e.pages[0].layers.last.ink, hasLength(4));
      final saved =
          (loadDocument(e.prepareSave()!.bytes) as LoadedDocument).document;
      final strokes = [for (final l in saved.pages[0].content!.layers) ...l.ink]
          .cast<Stroke>();
      expect(strokes, hasLength(4));
      // Nothing of the erased areas is in the file.
      for (final s in strokes) {
        for (final p in s.points) {
          for (final cx in [500, 1500, 2500]) {
            expect((p.x - cx).abs(), greaterThanOrEqualTo(100));
          }
        }
      }
      e.undo();
      expect(e.pages[0].layers.last.ink, hasLength(1));
    });
  });
}
