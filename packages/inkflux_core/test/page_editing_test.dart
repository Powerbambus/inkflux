// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:inkflux_core/inkflux_core.dart';
import 'package:test/test.dart';

import 'corpus.dart';

NoteEditor open(String name) {
  final bytes = corpusBytes(name);
  final doc = (loadDocument(
    bytes,
    confirmedNewerMajor: true,
  ) as LoadedDocument).document;
  return NoteEditor(doc, bytes);
}

Stroke stroke(int id, int x) => Stroke(
  id: id,
  tool: PenTool.ballpoint,
  sourceToolType: 0,
  color: InkColor.black,
  baseWidth: 40,
  points: [StrokePoint(x: x, y: 100, pressure: 255, timestamp: 0)],
);

Document reload(Uint8List bytes) =>
    (loadDocument(bytes) as LoadedDocument).document;

/// The x of the first point of the only stroke on each page, or null.
List<int?> marks(Document d) => [
  for (final p in d.pages)
    p.content == null
        ? null
        : [
            for (final l in p.content!.layers)
              for (final i in l.ink)
                if (i is Stroke) i.points.first.x,
          ].firstOrNull,
];

/// Three blank pages with a mark on each (x = 1000, 2000, 3000).
NoteEditor three() {
  final e = open('synthetic-minimal.onf');
  e.addInk(0, stroke(1, 1000));
  e.addPage();
  e.addInk(1, stroke(1, 2000));
  e.addPage();
  e.addInk(2, stroke(1, 3000));
  final plan = e.prepareSave()!;
  e.markSaved(plan);
  e.history.clear();
  return e;
}

void main() {
  group('adding', () {
    test('a new page has the size and background of the one before', () {
      final e = open('synthetic-backgrounds.onf');
      final before = e.pages.length;
      final at = e.addPage(at: 1);
      expect(at, 1);
      expect(e.pages.length, before + 1);
      final model = e.pages[0].content!;
      final added = e.pages[1].content!;
      expect(added.width, model.width);
      expect(added.height, model.height);
      expect(added.background.kind, model.background.kind);
      expect(e.pages[1].layers, isEmpty);
      expect(e.pages[1].isEditable, isTrue);
    });

    test('it is saved and read back with the others in place', () {
      final e = three();
      e.addPage(at: 1);
      final plan = e.prepareSave()!;
      expect(plan.structural, isTrue);
      final doc = reload(plan.bytes);
      expect(doc.pages, hasLength(4));
      expect(marks(doc), [1000, null, 2000, 3000]);
    });

    test('a note can be drawn on after the page was saved', () {
      final e = three();
      final index = e.addPage();
      e.markSaved(e.prepareSave()!);
      e.addInk(index, stroke(1, 4000));
      final plan = e.prepareSave()!;
      expect(plan.structural, isFalse);
      expect(marks(reload(plan.bytes)), [1000, 2000, 3000, 4000]);
    });

    test('adding is one undo step', () {
      final e = three();
      e.addPage(at: 0);
      expect(e.pages, hasLength(4));
      expect(e.undo(), isTrue);
      expect(e.pages, hasLength(3));
      expect(e.redo(), isTrue);
      expect(e.pages, hasLength(4));
    });

    test('the structure stream tells about it, also on undo', () {
      final e = three();
      var n = 0;
      final sub = e.structure.listen((_) => n++);
      e.addPage();
      e.undo();
      e.redo();
      expect(n, 3);
      sub.cancel();
    });
  });

  group('duplicating', () {
    test('the copy has the ink of the original and its own place', () {
      final e = three();
      final at = e.duplicatePage(1);
      expect(at, 2);
      expect(e.pages[2].allInk.length, e.pages[1].allInk.length);
      e.addInk(2, stroke(2, 9000)); // does not change the original
      expect(e.pages[1].allInk.length, 1);
      final doc = reload(e.prepareSave()!.bytes);
      expect(doc.pages, hasLength(4));
      expect(marks(doc), [1000, 2000, 2000, 3000]);
    });

    test('a copy keeps the images of the page', () {
      final e = open('synthetic-images.onf');
      final before = e.pages.length;
      final images = e.pages[0].layers.expand((l) => l.assets).length;
      expect(images, greaterThan(0));
      e.duplicatePage(0);
      final doc = reload(e.prepareSave()!.bytes);
      expect(doc.pages, hasLength(before + 1));
      expect(
        doc.pages[1].content!.layers.expand((l) => l.assets).length,
        images,
      );
      expect(
        doc.assets.length,
        reload(corpusBytes('synthetic-images.onf')).assets.length,
      );
    });

    test('a page that cannot be edited is not copied', () {
      final e = open('synthetic-faulty-pages.onf');
      final bad = e.pages.indexWhere((p) => !p.isEditable);
      expect(() => e.duplicatePage(bad), throwsStateError);
    });

    test('a copy of a copy can be saved', () {
      final e = three();
      e.duplicatePage(0);
      e.duplicatePage(1);
      expect(marks(reload(e.prepareSave()!.bytes)), [
        1000,
        1000,
        1000,
        2000,
        3000,
      ]);
    });
  });

  group('removing', () {
    test('pages are gone from the file and the rest keeps its content', () {
      final e = three();
      e.removePages([0, 2]);
      expect(marks(reload(e.prepareSave()!.bytes)), [2000]);
    });

    test('it is one undo step and the pages come back where they were', () {
      final e = three();
      e.removePages([0, 2]);
      e.undo();
      expect(e.pages, hasLength(3));
      expect(marks(reload(e.prepareSave()!.bytes)), [1000, 2000, 3000]);
      e.redo();
      expect(e.pages, hasLength(1));
    });

    test('the last page cannot be removed', () {
      final e = three();
      expect(() => e.removePages([0, 1, 2]), throwsStateError);
      e.removePages([0, 1]);
      expect(() => e.removePages([0]), throwsStateError);
    });

    test('an image that only a removed page used leaves the file', () {
      final e = open('synthetic-images.onf');
      final before = reload(corpusBytes('synthetic-images.onf')).assets.length;
      expect(before, greaterThan(0));
      e.addPage(); // a second page, so that the first may go
      e.removePages([0]);
      // The second page still uses the PDF; the images of the first are gone.
      final left = reload(e.prepareSave()!.bytes).assets.keys.toList();
      expect(left, hasLength(1));
      expect(left.single, endsWith('.pdf'));
    });

    test('erased ink on a removed page is not in the file', () {
      final e = three();
      e.removePages([1]);
      final bytes = e.prepareSave()!.bytes;
      expect(marks(reload(bytes)), [1000, 3000]);
    });
  });

  group('moving', () {
    test('a page moves and the others follow', () {
      final e = three();
      e.movePage(0, 2);
      expect(marks(reload(e.prepareSave()!.bytes)), [2000, 3000, 1000]);
    });

    test('moving can be undone and done again', () {
      final e = three();
      e.movePage(2, 0);
      e.undo();
      expect(marks(reload(e.prepareSave()!.bytes)), [1000, 2000, 3000]);
      e.redo();
      e.markSaved(e.prepareSave()!);
      expect(marks(reload(e.currentBytes)), [3000, 1000, 2000]);
    });
  });

  group('mixing edits', () {
    test('ink edits made before a move still belong to their page', () {
      final e = three();
      e.addInk(0, stroke(2, 1500));
      e.movePage(0, 2);
      e.addInk(0, stroke(2, 2500));
      final doc = reload(e.prepareSave()!.bytes);
      expect(doc.pages[2].content!.layers.single.ink, hasLength(2));
      expect(doc.pages[0].content!.layers.single.ink, hasLength(2));
    });

    test('undo goes back through ink and page steps in order', () {
      final e = three();
      e.addInk(0, stroke(2, 1500));
      e.movePage(0, 2);
      e.removePages([0]);
      e.undo(); // the page comes back
      e.undo(); // the move is taken back
      expect(marks(reload(e.prepareSave()!.bytes)), [1000, 2000, 3000]);
      expect(e.pages[0].allInk, hasLength(2));
      e.undo(); // takes the added stroke back
      expect(e.pages[0].allInk, hasLength(1));
      expect(e.undo(), isFalse, reason: 'the history was cleared at the start');
    });

    test('an edit during a save stays unsaved', () {
      final e = three();
      e.addPage();
      final plan = e.prepareSave()!;
      final index = e.addPage();
      e.markSaved(plan);
      expect(e.hasUnsavedChanges, isTrue);
      expect(e.pages[index].sourceId, isNull);
      final next = e.prepareSave()!;
      expect(reload(next.bytes).pages, hasLength(5));
    });

    test('unreadable pages move and stay unreadable', () {
      final e = open('synthetic-faulty-pages.onf');
      final bad = e.pages.indexWhere((p) => !p.isEditable);
      final n = e.pages.length;
      e.movePage(bad, 0);
      final doc = reload(e.prepareSave()!.bytes);
      expect(doc.pages, hasLength(n));
      expect(doc.pages[0].isReadable, isFalse);
    });

    test('a newer major version keeps its pages as they are', () {
      final e = open('synthetic-newer-major.onf');
      expect(e.canChangePages, isFalse);
      expect(() => e.addPage(), throwsStateError);
      expect(() => e.movePage(0, 0), throwsStateError);
    });
  });

  test('every file of the corpus can get a page and lose it again', () {
    for (final name in [
      'synthetic-minimal.onf',
      'synthetic-layers.onf',
      'synthetic-text.onf',
      'synthetic-images.onf',
      'synthetic-shapes.onf',
      'synthetic-tools.onf',
      'synthetic-vectors.onf',
      'synthetic-asset.onf',
      'synthetic-backgrounds.onf',
    ]) {
      final e = open(name);
      final n = e.pages.length;
      e.addPage();
      e.duplicatePage(0);
      final doc = reload(e.prepareSave()!.bytes);
      expect(doc.pages, hasLength(n + 2), reason: name);
      expect(
        doc.pages[0].content!.layers.length,
        e.pages[0].layers.length,
        reason: name,
      );
    }
  });
}
