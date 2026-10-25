// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:inkflux_core/inkflux_core.dart';
import 'package:onf_format/onf_format.dart';
import 'package:test/test.dart';

import 'corpus.dart';

NoteEditor open(String name) {
  final bytes = corpusBytes(name);
  final doc = (loadDocument(bytes) as LoadedDocument).document;
  return NoteEditor(doc, bytes);
}

Stroke stroke(
  int id, {
  int x = 1000,
  int y = 1000,
  int width = 80,
  PenTool tool = PenTool.ballpoint,
}) => Stroke(
  id: id,
  tool: tool,
  sourceToolType: tool.index,
  color: const InkColor(10, 20, 30, 255),
  baseWidth: width,
  createdAt: 1781433600000,
  points: [
    StrokePoint(x: x, y: y, pressure: 40, timestamp: 0),
    StrokePoint(x: x + 300, y: y + 100, pressure: 200, timestamp: 8),
    StrokePoint(x: x + 600, y: y, pressure: 100, timestamp: 16),
  ],
);

List<Ink> inkOf(Document d, int page) => [
  for (final l in d.pages[page].content!.layers) ...l.ink,
];

Document reload(Uint8List bytes) =>
    (loadDocument(bytes) as LoadedDocument).document;

void main() {
  group('editing', () {
    test('adding ink puts it on top of the top layer', () {
      final e = open('synthetic-layers.onf');
      final top = e.pages[0].layers.last.number;
      final before = e.pages[0].layers.last.ink.length;
      e.addInk(0, stroke(99));
      expect(e.pages[0].layers.last.number, top);
      expect(e.pages[0].layers.last.ink.length, before + 1);
      expect((e.pages[0].layers.last.ink.last).id, 99);
    });

    test('a group is one undo step', () {
      final e = open('synthetic-minimal.onf');
      e.addInk(0, stroke(1));
      e.addInk(0, stroke(2, x: 3000));
      e.addInk(0, stroke(3, x: 5000));
      e.beginGroup('Erase');
      e.eraseInk(0, [e.pages[0].allInk.first]);
      e.eraseInk(0, [e.pages[0].allInk.first]);
      e.endGroup();
      expect(e.pages[0].allInk.map((i) => i.id), [3]);
      expect(e.undo(), isTrue);
      expect(e.pages[0].allInk.map((i) => i.id), [1, 2, 3]);
      expect(e.redo(), isTrue);
      expect(e.pages[0].allInk.map((i) => i.id), [3]);
    });

    test('adding ink is reported as an addition, erasing is not', () {
      final e = open('synthetic-minimal.onf');
      final changes = <EditChange>[];
      final sub = e.changes.listen(changes.add);
      final s = stroke(1);
      e.addInk(0, s);
      expect(changes.single.added, same(s));
      changes.clear();
      e.eraseInk(0, [s]);
      expect(changes.single.added, isNull);
      changes.clear();
      e.undo(); // puts the stroke back where it was
      expect(changes.single.added, isNull);
      sub.cancel();
    });

    test('an empty group records nothing', () {
      final e = open('synthetic-minimal.onf');
      e.beginGroup('Erase');
      e.endGroup();
      expect(e.canUndo, isFalse);
    });

    test('a page without layers gets layer 1', () {
      final e = open('synthetic-minimal.onf');
      e.addInk(0, stroke(1));
      expect(e.pages[0].layers.single.number, 1);
    });

    test('ids: the next one is free', () {
      final e = open('synthetic-tools.onf');
      final id = e.pages[0].nextInkId();
      expect(e.pages[0].allInk.any((i) => i.id == id), isFalse);
      expect(
        id,
        greaterThan(
          e.pages[0].allInk.map((i) => i.id).reduce((a, b) => a > b ? a : b),
        ),
      );
    });

    test('undo and redo walk through the history', () {
      final e = open('synthetic-minimal.onf');
      expect(e.canUndo, isFalse);
      e.addInk(0, stroke(1));
      e.addInk(0, stroke(2));
      expect(e.pages[0].allInk.map((i) => i.id), [1, 2]);
      expect(e.undo(), isTrue);
      expect(e.pages[0].allInk.map((i) => i.id), [1]);
      expect(e.canRedo, isTrue);
      expect(e.undo(), isTrue);
      expect(e.pages[0].allInk, isEmpty);
      expect(e.undo(), isFalse);
      expect(e.redo(), isTrue);
      expect(e.redo(), isTrue);
      expect(e.pages[0].allInk.map((i) => i.id), [1, 2]);
      expect(e.redo(), isFalse);
    });

    test('a new edit ends the redo history', () {
      final e = open('synthetic-minimal.onf');
      e.addInk(0, stroke(1));
      e.undo();
      e.addInk(0, stroke(2));
      expect(e.canRedo, isFalse);
    });

    test('erasing is one step and undo restores the drawing order', () {
      final e = open('synthetic-tools.onf');
      final before = e.pages[0].allInk.toList();
      final victims = [before[2], before[5], before[9]];
      expect(e.eraseInk(0, victims), 3);
      expect(e.pages[0].allInk.length, before.length - 3);
      expect(e.pages[0].allInk.any(victims.contains), isFalse);
      e.undo();
      expect(e.pages[0].allInk.toList(), before);
      e.redo();
      expect(e.pages[0].allInk.length, before.length - 3);
    });

    test('erasing ink on several layers restores each place', () {
      final e = open('synthetic-layers.onf');
      final before = [for (final l in e.pages[0].layers) l.ink.toList()];
      final all = e.pages[0].allInk.toList();
      expect(e.eraseInk(0, all), all.length);
      expect(e.pages[0].allInk, isEmpty);
      e.undo();
      expect([for (final l in e.pages[0].layers) l.ink.toList()], before);
    });

    test('erasing nothing records nothing', () {
      final e = open('synthetic-minimal.onf');
      expect(e.eraseInk(0, [stroke(1)]), 0);
      expect(e.canUndo, isFalse);
    });

    test('changes report the area to redraw, also for undo', () {
      final e = open('synthetic-minimal.onf');
      final seen = <EditChange>[];
      final sub = e.changes.listen(seen.add);
      final s = stroke(1, x: 2000, y: 3000, width: 100);
      e.addInk(0, s);
      e.undo();
      expect(seen, hasLength(2));
      expect(seen[0].pageIndex, 0);
      expect(seen[0].region, s.bounds);
      expect(seen[1].region, s.bounds);
      expect(s.bounds.left, 1950);
      expect(s.bounds.right, 2650);
      sub.cancel();
    });
  });

  group('hit testing', () {
    test('a point near the line hits, far away does not', () {
      final s = stroke(1, x: 1000, y: 1000, width: 80);
      expect(s.hitTest(1150, 1050, 0), isTrue); // on the first segment
      expect(s.hitTest(1150, 1090, 0), isTrue); // within half the width
      expect(s.hitTest(1150, 1300, 50), isFalse);
      expect(s.hitTest(1150, 1300, 300), isTrue); // eraser radius counts
    });

    test('a single-sample stroke is a dot', () {
      final dot = Stroke(
        id: 1,
        tool: PenTool.ballpoint,
        sourceToolType: 0,
        color: InkColor.black,
        baseWidth: 100,
        points: const [StrokePoint(x: 500, y: 500, pressure: 255)],
      );
      expect(dot.hitTest(520, 500, 0), isTrue);
      expect(dot.hitTest(600, 500, 0), isFalse);
    });

    test('shapes are hit on the outline, not inside', () {
      const rect = ShapeElement(
        id: 2,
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
      );
      expect(rect.hitTest(1000, 700, 0), isTrue); // top edge
      expect(rect.hitTest(1000, 1000, 0), isFalse); // the middle
      expect(rect.hitTest(1000, 1000, 400), isTrue); // eraser reaches the edge
      const circle = ShapeElement(
        id: 3,
        tool: PenTool.ballpoint,
        sourceToolType: 0,
        color: InkColor.black,
        baseWidth: 40,
        geometry: EllipseGeometry(cx: 0, cy: 0, rx: 500, ry: 500, rotation: 0),
      );
      expect(circle.hitTest(500, 0, 0), isTrue);
      expect(circle.hitTest(0, 0, 0), isFalse);
      expect(circle.bounds.width, closeTo(1040, 1));
    });

    test('inkAt finds the top-most first', () {
      final e = open('synthetic-minimal.onf');
      e.addInk(0, stroke(1));
      e.addInk(0, stroke(2));
      final hits = e.inkAt(0, 1150, 1050, 20);
      expect(hits.map((i) => i.id), [2, 1]);
    });
  });

  group('saving', () {
    test('nothing to save without changes', () {
      expect(open('synthetic-tools.onf').prepareSave(), isNull);
      expect(open('synthetic-tools.onf').hasUnsavedChanges, isFalse);
    });

    test('the saved file has the new stroke and the old ones', () {
      final e = open('synthetic-tools.onf');
      final count = e.pages[0].allInk.length;
      e.addInk(0, stroke(500, x: 9000, y: 9000));
      expect(e.hasUnsavedChanges, isTrue);
      final plan = e.prepareSave()!;
      final doc = reload(plan.bytes);
      expect(inkOf(doc, 0), hasLength(count + 1));
      final added = inkOf(doc, 0).last as Stroke;
      expect(added.id, 500);
      expect(added.baseWidth, 80);
      expect(added.points.map((p) => (p.x, p.y, p.pressure)), [
        (9000, 9000, 40),
        (9300, 9100, 200),
        (9600, 9000, 100),
      ]);
      expect(added.points.map((p) => p.timestamp), [0, 8, 16]);
      expect(added.createdAt, 1781433600000);
      expect(plan.pageIds, ['p00001']);
    });

    test('ink that was there is written back unchanged', () {
      final e = open('synthetic-tools.onf');
      final before = inkOf(e.document, 0);
      e.addInk(0, stroke(e.pages[0].nextInkId() + 400));
      final after = inkOf(reload(e.prepareSave()!.bytes), 0);
      for (var i = 0; i < before.length; i++) {
        final a = before[i], b = after[i];
        expect(b.id, a.id);
        expect(b.sourceToolType, a.sourceToolType);
        expect(b.color, a.color);
        expect(b.baseWidth, a.baseWidth);
        if (a is Stroke) {
          final bs = b as Stroke;
          expect(bs.points, a.points);
          expect(bs.noPressure, a.noPressure);
          expect(bs.noTaperStart, a.noTaperStart);
        }
      }
    });

    test('tilt and azimuth survive a save', () {
      final e = open('synthetic-tools.onf');
      final tilted = e.pages[0].allInk.whereType<Stroke>().firstWhere(
        (s) => s.points.first.tiltX != null,
      );
      e.addInk(0, stroke(e.pages[0].nextInkId() + 400));
      final saved = inkOf(
        reload(e.prepareSave()!.bytes),
        0,
      ).whereType<Stroke>().firstWhere((s) => s.id == tilted.id);
      expect(saved.points.first.tiltX, tilted.points.first.tiltX);
      expect(saved.points.first.azimuth, tilted.points.first.azimuth);
    });

    test('shapes survive a save', () {
      final e = open('synthetic-shapes.onf');
      final before = inkOf(e.document, 0).whereType<ShapeElement>().length;
      e.addInk(0, stroke(e.pages[0].nextInkId() + 400));
      final shapes = inkOf(
        reload(e.prepareSave()!.bytes),
        0,
      ).whereType<ShapeElement>().toList();
      expect(shapes, hasLength(before));
    });

    test('layers of existing ink are kept; new ink is on the top layer', () {
      final e = open('synthetic-layers.onf');
      final id = e.pages[0].nextInkId();
      e.addInk(0, stroke(id));
      final doc = reload(e.prepareSave()!.bytes);
      final layers = doc.pages[0].content!.layers;
      expect(layers.map((l) => l.number), [1, 2, 3, 4]);
      expect(layers.last.ink.last.id, id);
    });

    test('only the changed page is rewritten; everything else is copied', () {
      final e = open('synthetic-vectors.onf');
      e.addInk(1, stroke(500));
      final plan = e.prepareSave()!;
      expect(plan.pageIds, ['p00001']); // second in order, directory p00001
      final saved = reload(plan.bytes);
      final original = e.document;
      expect(
        saved.pages[0].content!.background.kind,
        original.pages[0].content!.background.kind,
      );
      expect(inkOf(saved, 0), hasLength(inkOf(original, 0).length));
      expect(inkOf(saved, 1), hasLength(inkOf(original, 1).length + 1));
      expect(saved.assets, original.assets);
      expect(saved.title, original.title);
      expect(saved.thumbnail, isNull);
    });

    test('the thumbnail is dropped, assets stay', () {
      final e = open('synthetic-asset.onf');
      expect(e.document.thumbnail, isNotNull);
      e.addInk(0, stroke(e.pages[0].nextInkId() + 400));
      final saved = reload(e.prepareSave()!.bytes);
      expect(saved.thumbnail, isNull);
      expect(saved.assets, e.document.assets);
    });

    test('markSaved clears the changes; later changes stay unsaved', () {
      final e = open('synthetic-minimal.onf');
      e.addInk(0, stroke(1));
      final plan = e.prepareSave()!;
      e.addInk(0, stroke(2)); // while the save is under way
      e.markSaved(plan);
      expect(e.hasUnsavedChanges, isTrue);
      final second = e.prepareSave()!;
      expect(inkOf(reload(second.bytes), 0).map((i) => i.id), [1, 2]);
      e.markSaved(second);
      expect(e.hasUnsavedChanges, isFalse);
      expect(e.prepareSave(), isNull);
    });

    test('a second save patches the file of the first', () {
      final e = open('synthetic-minimal.onf');
      e.addInk(0, stroke(1));
      final first = e.prepareSave()!;
      e.markSaved(first);
      e.addInk(0, stroke(2));
      final second = e.prepareSave()!;
      expect(inkOf(reload(second.bytes), 0).map((i) => i.id), [1, 2]);
    });

    test('undo after a save is a change that can be saved', () {
      final e = open('synthetic-minimal.onf');
      e.addInk(0, stroke(1));
      e.markSaved(e.prepareSave()!);
      e.undo();
      expect(e.hasUnsavedChanges, isTrue);
      expect(inkOf(reload(e.prepareSave()!.bytes), 0), isEmpty);
    });

    test('modified_at is set to now', () {
      final e = open('synthetic-minimal.onf');
      e.addInk(0, stroke(1));
      final t = DateTime.utc(2031, 5, 6, 7, 8, 9);
      final saved = reload(e.prepareSave(now: t)!.bytes);
      expect(saved.modifiedAt, t);
    });

    test('the saved file is a valid ONF file without issues', () {
      final e = open('synthetic-tools.onf');
      e.addInk(0, stroke(e.pages[0].nextInkId() + 400));
      e.eraseInk(0, [e.pages[0].allInk.first]);
      final result = readOnf(e.prepareSave()!.bytes);
      expect(result.issues, isEmpty);
    });

    test('rebase changes the file that later saves patch', () {
      final e = open('synthetic-minimal.onf');
      e.rebase(corpusBytes('synthetic-vectors.onf'));
      e.addInk(0, stroke(1));
      expect(reload(e.prepareSave()!.bytes).title, 'Spec vectors');
    });
  });

  group('pages that cannot be edited', () {
    test('an unreadable page is read-only; the others can be edited', () {
      final e = open('synthetic-faulty-pages.onf');
      expect(e.pages.map((p) => p.isEditable), [
        true,
        false,
        false,
        true,
        false,
      ]);
      expect(e.pages[1].readOnlyReason, ReadOnlyReason.unreadable);
      expect(() => e.addInk(1, stroke(1)), throwsStateError);
      e.addInk(0, stroke(e.pages[0].nextInkId()));
      expect(e.hasUnsavedChanges, isTrue);
    });

    test('saving a note with unreadable pages keeps their data', () {
      final e = open('synthetic-faulty-pages.onf');
      e.addInk(0, stroke(e.pages[0].nextInkId()));
      final saved = e.prepareSave()!.bytes;
      final c = readOnf(saved);
      // The broken pages are still broken, in the same way, and still there.
      expect(c.slots.length, 5);
      expect(c.slots[1].rawMeta, isNotNull);
      expect(
        c.slots[1].rawMeta,
        readOnf(corpusBytes('synthetic-faulty-pages.onf')).slots[1].rawMeta,
      );
      expect(
        c.slots[2].rawStrokes,
        readOnf(corpusBytes('synthetic-faulty-pages.onf')).slots[2].rawStrokes,
      );
    });

    test('a page with data that a rewrite would lose is read-only', () {
      final e = open('synthetic-faulty-unknown-types.onf');
      expect(
        e.pages.single.readOnlyReason,
        ReadOnlyReason.keepsDataItCannotWrite,
      );
      expect(e.hasEditablePages, isFalse);
    });

    test('a newer major version is read-only', () {
      final bytes = corpusBytes('synthetic-newer-major.onf');
      final doc = (loadDocument(
        bytes,
        confirmedNewerMajor: true,
      ) as LoadedDocument).document;
      final e = NoteEditor(doc, bytes);
      expect(e.pages.single.readOnlyReason, ReadOnlyReason.newerVersion);
    });

    test('every file of the corpus can be opened for editing', () {
      for (final name in [
        'synthetic-minimal.onf',
        'synthetic-backgrounds.onf',
        'synthetic-tools.onf',
        'synthetic-shapes.onf',
        'synthetic-text.onf',
        'synthetic-images.onf',
        'synthetic-layers.onf',
        'synthetic-vectors.onf',
        'synthetic-asset.onf',
      ]) {
        final e = open(name);
        expect(e.hasEditablePages, isTrue, reason: name);
        e.addInk(0, stroke(e.pages[0].nextInkId()));
        final plan = e.prepareSave()!;
        expect(readOnf(plan.bytes).errors, isEmpty, reason: name);
      }
    });
  });
}
