// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:inkflux_core/inkflux_core.dart';
import 'package:onf_format/onf_format.dart';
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

Document reload(Uint8List bytes) =>
    (loadDocument(bytes) as LoadedDocument).document;

/// A 1x1 PNG.
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

const ruled = PageBackground(
  kind: BackgroundKind.ruled,
  surfaceColor: InkColor(250, 245, 230, 255),
  patternColor: InkColor(0, 0, 128, 255),
  spacing: 900,
);

Stroke stroke(int x) => Stroke(
  id: 1,
  tool: PenTool.ballpoint,
  sourceToolType: 0,
  color: InkColor.black,
  baseWidth: 40,
  points: [StrokePoint(x: x, y: 100, pressure: 255, timestamp: 0)],
);

/// A saved background has its `type` string as sourceType, which the model
/// built in memory may not have; the look is what must match.
void expectSameLook(PageBackground a, PageBackground b) {
  expect(a.kind, b.kind);
  expect(a.surfaceColor, b.surfaceColor);
  expect(a.patternColor, b.patternColor);
  expect(a.spacing, b.spacing);
}

void main() {
  group('background', () {
    test('changes the page, can be undone and done again', () {
      final e = open('synthetic-minimal.onf');
      final before = e.pages[0].content!.background;
      var changes = 0;
      final sub = e.changes.listen((_) => changes++);
      expect(e.setBackground([0], ruled), isTrue);
      expect(e.pages[0].content!.background, ruled);
      expect(changes, 1);
      expect(e.undo(), isTrue);
      expect(e.pages[0].content!.background, before);
      expect(e.redo(), isTrue);
      expect(e.pages[0].content!.background, ruled);
      sub.cancel();
    });

    test('the same background is no change', () {
      final e = open('synthetic-minimal.onf');
      expect(e.setBackground([0], e.pages[0].content!.background), isFalse);
      expect(e.hasUnsavedChanges, isFalse);
    });

    test('a pattern needs a colour and a spacing', () {
      final e = open('synthetic-minimal.onf');
      expect(
        () => e.setBackground(
          [0],
          const PageBackground(
            kind: BackgroundKind.grid,
            surfaceColor: InkColor.white,
          ),
        ),
        throwsArgumentError,
      );
    });

    test('is saved and read back', () {
      final e = open('synthetic-minimal.onf');
      e.setBackground([0], ruled);
      final plan = e.prepareSave()!;
      expect(plan.structural, isFalse);
      final bg = reload(plan.bytes).pages[0].content!.background;
      expect(bg.kind, BackgroundKind.ruled);
      expect(bg.surfaceColor, ruled.surfaceColor);
      expect(bg.patternColor, ruled.patternColor);
      expect(bg.spacing, 900);
    });

    test('blank drops the pattern keys', () {
      final e = open('synthetic-backgrounds.onf');
      final i = e.pages.indexWhere(
        (p) => p.content?.background.kind == BackgroundKind.grid,
      );
      expect(i, isNonNegative);
      e.setBackground(
        [i],
        const PageBackground(
          kind: BackgroundKind.blank,
          surfaceColor: InkColor.white,
          sourceType: 'blank',
        ),
      );
      final bytes = e.prepareSave()!.bytes;
      final meta = readPageMeta(bytes, e.pages[i].sourceId!)!;
      expect(meta['background'], {'type': 'blank', 'color': '#FFFFFFFF'});
    });

    test('all pages in one step', () {
      final e = open('synthetic-backgrounds.onf');
      final all = [for (var i = 0; i < e.pages.length; i++) i];
      e.setBackground(all, ruled);
      expect(e.pages.every((p) => p.content!.background == ruled), isTrue);
      e.undo();
      expect(e.pages.any((p) => p.content!.background == ruled), isFalse);
    });

    test('untouched backgrounds stay as they were in the file', () {
      final e = open('synthetic-backgrounds.onf');
      final original = readPageMeta(
        corpusBytes('synthetic-backgrounds.onf'),
        e.pages[1].sourceId!,
      )!['background'];
      e.setBackground([0], ruled);
      final bytes = e.prepareSave()!.bytes;
      expect(
        readPageMeta(bytes, e.pages[1].sourceId!)!['background'],
        original,
      );
    });

    test('a new page that is not saved yet keeps the change', () {
      final e = open('synthetic-minimal.onf');
      final at = e.addPage();
      e.setBackground([at], ruled);
      final plan = e.prepareSave()!;
      expect(plan.structural, isTrue);
      final bg = reload(plan.bytes).pages[at].content!.background;
      expect(bg.kind, BackgroundKind.ruled);
      expect(bg.patternColor, ruled.patternColor);
    });

    test('a page that is read-only cannot change', () {
      final e = open('synthetic-faulty-pages.onf');
      final i = e.pages.indexWhere((p) => !p.isEditable);
      if (i < 0) return;
      expect(() => e.setBackground([i], ruled), throwsStateError);
    });
  });

  group('thumbnail', () {
    test('a note without one is stale and gets the one that is given', () {
      final e = open('synthetic-minimal.onf');
      expect(e.thumbnailStale, isTrue);
      e.addInk(0, stroke(1000));
      final plan = e.prepareSave(thumbnail: png)!;
      expect(reload(plan.bytes).thumbnail, png);
      e.markSaved(plan);
      expect(e.thumbnailStale, isFalse);
    });

    test('a change to another page keeps it', () {
      final e = open('synthetic-minimal.onf');
      e.addPage();
      e.markSaved(e.prepareSave(thumbnail: png)!);
      e.addInk(1, stroke(1000));
      expect(e.thumbnailStale, isFalse);
      final plan = e.prepareSave()!;
      expect(reload(plan.bytes).thumbnail, png);
    });

    test('a change to the first page without a new one removes it', () {
      final e = open('synthetic-minimal.onf');
      e.markSaved((e..addInk(0, stroke(1000))).prepareSave(thumbnail: png)!);
      e.setBackground([0], ruled);
      expect(e.thumbnailStale, isTrue);
      final plan = e.prepareSave()!;
      expect(reload(plan.bytes).thumbnail, isNull);
      e.markSaved(plan);
      expect(e.thumbnailStale, isTrue);
    });

    test('a structural save writes it', () {
      final e = open('synthetic-minimal.onf');
      e.addPage();
      final plan = e.prepareSave(thumbnail: png)!;
      expect(plan.structural, isTrue);
      expect(reload(plan.bytes).thumbnail, png);
    });
  });

  group('new pages', () {
    test('get newPageBackground, existing pages stay', () {
      final e = open('synthetic-minimal.onf');
      final before = e.pages[0].content!.background;
      e.newPageBackground = ruled;
      final at = e.addPage();
      expect(e.pages[at].content!.background, ruled);
      expect(e.pages[0].content!.background, before);
      final plan = e.prepareSave()!;
      final saved = reload(plan.bytes);
      expectSameLook(saved.pages[at].content!.background, ruled);
    });

    test('a PDF page gets the chosen paper below it', () {
      final e = open('synthetic-minimal.onf');
      final pdf = Uint8List.fromList(utf8.encode('%PDF-1.4\n%%EOF\n'));
      final first = e.addPdfPages(pdf, [
        (width: 21000, height: 29700),
      ], background: ruled);
      expect(e.pages[first].content!.background, ruled);
      expectSameLook(
        reload(e.prepareSave()!.bytes).pages[first].content!.background,
        ruled,
      );
    });
  });
}
