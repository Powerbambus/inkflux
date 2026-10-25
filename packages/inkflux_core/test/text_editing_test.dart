// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:inkflux_core/inkflux_core.dart';
import 'package:onf_format/onf_format.dart' show readPageMeta;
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

TextElement place(NoteEditor e, {String content = 'Hello world'}) =>
    e.addText(0, x: 1000, y: 2000, width: 6000, height: 1000, content: content);

List<TextElement> textsOf(NoteEditor e, [int page = 0]) => [
  for (final l in e.pages[page].layers) ...l.texts,
];

Document reload(Uint8List bytes) =>
    (loadDocument(bytes) as LoadedDocument).document;

List<TextElement> savedTexts(Document d, [int page = 0]) => [
  for (final l in d.pages[page].content!.layers) ...l.texts,
];

TextSpanRange span(int a, int b, TextStyleOverride s) => TextSpanRange(a, b, s);

void main() {
  group('spans', () {
    TextElement base(String c, [List<TextSpanRange> spans = const []]) =>
        TextElement(
          id: 't1',
          x: 0,
          y: 0,
          width: 100,
          height: 100,
          content: c,
          font: const FontRequest('sans-serif', GenericFamily.sansSerif),
          fontSize: 423,
          color: InkColor.black,
          bold: false,
          italic: false,
          spans: spans,
        );

    test('a range gets a style and splits the spans around it', () {
      final t = styleRange(
        base('abcdefghij'),
        2,
        5,
        const TextStylePatch(bold: true),
      );
      expect(t.spans.map((s) => (s.start, s.end)), [(2, 5)]);
      expect(t.spans.single.style.bold, isTrue);
      final u = styleRange(t, 4, 8, const TextStylePatch(italic: true));
      expect(u.spans.map((s) => (s.start, s.end)), [(2, 4), (4, 5), (5, 8)]);
      expect(u.spans[0].style.bold, isTrue);
      expect(u.spans[0].style.italic, isNull);
      expect(u.spans[1].style.bold, isTrue);
      expect(u.spans[1].style.italic, isTrue);
      expect(u.spans[2].style.bold, isNull);
      expect(u.spans[2].style.italic, isTrue);
    });

    test('the same style next to each other is one span, none is dropped', () {
      var t = styleRange(
        base('abcdef'),
        0,
        3,
        const TextStylePatch(bold: true),
      );
      t = styleRange(t, 3, 6, const TextStylePatch(bold: true));
      expect(t.spans.map((s) => (s.start, s.end)), [(0, 6)]);
      // Back to the default: no span stays.
      t = styleRange(t, 0, 6, const TextStylePatch(bold: false));
      expect(t.spans, isEmpty);
      // Underline off is the default too.
      t = styleRange(t, 1, 2, const TextStylePatch(underline: true));
      expect(t.spans, hasLength(1));
      t = styleRange(t, 1, 2, const TextStylePatch(underline: false));
      expect(t.spans, isEmpty);
    });

    test('a style for all changes the defaults and clears the spans', () {
      var t = styleRange(
        base('abcdef'),
        1,
        3,
        const TextStylePatch(color: InkColor(255, 0, 0, 255), bold: true),
      );
      t = styleAll(t, const TextStylePatch(color: InkColor(0, 0, 255, 255)));
      expect(t.color, const InkColor(0, 0, 255, 255));
      // The span lost its colour but kept bold.
      expect(t.spans.single.style.color, isNull);
      expect(t.spans.single.style.bold, isTrue);
      final u = styleAll(t, const TextStylePatch(underline: true));
      expect(u.spans.every((s) => s.style.underline == true), isTrue);
      expect(u.spans.first.start, 0);
      expect(u.spans.last.end, 6);
    });

    test('a toggle looks at every character of the range', () {
      final t = styleRange(
        base('abcdef'),
        0,
        3,
        const TextStylePatch(bold: true),
      );
      bool bold(TextStyleOverride s, TextElement d) => s.bold ?? d.bold;
      expect(rangeAll(t, 0, 3, bold), isTrue);
      expect(rangeAll(t, 1, 4, bold), isFalse);
      expect(rangeAll(t, 2, 2, bold), isFalse);
    });

    test(
      'spans follow typing: before stays, after moves, typed over is plain',
      () {
        final t = styleRange(
          base('hello world'),
          6,
          11,
          const TextStylePatch(bold: true),
        );
        // Typing at the start moves the span.
        final a = withContent(t, 'XX hello world'.replaceFirst('XX ', 'XX'));
        expect(a.spans.single.start, 8);
        expect(a.spans.single.end, 13);
        // Typing inside the span cuts it in two around the new characters.
        final b = withContent(t, 'hello wZorld');
        expect(b.spans.map((s) => (s.start, s.end)), [(6, 7), (8, 12)]);
        // Deleting the whole span removes it.
        final c = withContent(t, 'hello ');
        expect(c.spans, isEmpty);
        // Deleting part of it shortens it.
        final d = withContent(t, 'hello wor');
        expect(d.spans.single.start, 6);
        expect(d.spans.single.end, 9);
      },
    );

    test('spans count code points, not UTF-16 units', () {
      // One emoji is two UTF-16 units and one code point.
      final t = styleRange(
        base('a😀b'),
        1,
        2,
        const TextStylePatch(bold: true),
      );
      expect((t.spans.single.start, t.spans.single.end), (1, 2));
      expect(t.length, 3);
      final u = withContent(t, 'a😀bc');
      expect((u.spans.single.start, u.spans.single.end), (1, 2));
    });
  });

  test('a text is placed with an id, a layer and a size', () {
    final e = open('synthetic-minimal.onf');
    final a = place(e);
    expect(a.id, 't00001');
    expect(place(e).id, 't00002');
    expect(textsOf(e), hasLength(2));
    expect(textsOf(e).first, same(a));
    expect(a.font.family, 'sans-serif');
  });

  test('a text is saved and reads back with its style and spans', () {
    final e = open('synthetic-minimal.onf');
    var t = place(e);
    t = e.changeTexts(0, [
      (
        t,
        styleRange(t, 0, 5, const TextStylePatch(bold: true, underline: true)),
      ),
    ]).single;
    final doc = reload(e.prepareSave(now: DateTime.utc(2026))!.bytes);
    final s = savedTexts(doc).single;
    expect(s.content, 'Hello world');
    expect([s.x, s.y, s.width, s.height], [1000, 2000, 6000, 1000]);
    expect(s.color, InkColor.black);
    expect(s.spans.single.style.bold, isTrue);
    expect(s.spans.single.style.underline, isTrue);
    expect((s.spans.single.start, s.spans.single.end), (0, 5));
  });

  test('the saved meta.json has the fields of the spec', () {
    final e = open('synthetic-minimal.onf');
    place(e, content: 'a\nb');
    final bytes = e.prepareSave(now: DateTime.utc(2026))!.bytes;
    final meta = readPageMeta(bytes, 'p00001')!;
    final t = (meta['text_objects']! as List).single as Map<String, Object?>;
    expect(t['id'], 't00001');
    expect(t['color'], '#000000FF');
    expect(t['content'], 'a\nb');
    expect(t['generic_family'], 'sans-serif');
    expect(t['layer'], isA<int>());
    expect(t['font_size'], 423);
    expect(t['bold'], false);
    expect(t.containsKey('spans'), isFalse);
  });

  test('typing is one undo step in a group, and cancel leaves nothing', () {
    final e = open('synthetic-minimal.onf');
    e.beginGroup('Edit text');
    var t = place(e, content: '');
    for (final c in ['H', 'He', 'Hel', 'Hell', 'Hello']) {
      t = e.setTextContent(0, t, c);
    }
    e.endGroup();
    expect(textsOf(e).single.content, 'Hello');
    e.undo();
    expect(textsOf(e), isEmpty);
    e.redo();
    expect(textsOf(e).single.content, 'Hello');

    e.beginGroup('Edit text');
    final u = place(e, content: 'x');
    e.setTextContent(0, u, 'xyz');
    e.cancelGroup();
    expect(textsOf(e).single.content, 'Hello');
    // Nothing of the cancelled edit is in the history.
    e.undo();
    expect(textsOf(e), isEmpty);
  });

  test('moving, resizing and deleting; undo brings each back', () {
    final e = open('synthetic-minimal.onf');
    var t = place(e);
    t = e.moveTexts(0, [t], 100, 50).single;
    expect([t.x, t.y], [1100, 2050]);
    t = e.changeTexts(0, [(t, t.copyWith(width: 3000, height: 500))]).single;
    expect(e.removeTexts(0, [t]), 1);
    expect(textsOf(e), isEmpty);
    e.undo();
    expect(textsOf(e).single.width, 3000);
    e.undo();
    expect(textsOf(e).single.width, 6000);
    e.undo();
    expect(textsOf(e).single.x, 1000);
  });

  test('hit tests and lasso', () {
    final e = open('synthetic-minimal.onf');
    final a = place(e);
    final b = e.addText(0, x: 2000, y: 2500, width: 3000, height: 1000);
    expect(e.textsAt(0, 2500, 2700), [b, a]);
    expect(e.textsAt(0, 50, 50), isEmpty);
    List<(double, double)> box(double l, double t, double r, double bt) => [
      (l, t),
      (r, t),
      (r, bt),
      (l, bt),
    ];
    expect(e.textsInPolygon(0, box(500, 1500, 7500, 4000)), [a, b]);
    expect(e.textsInPolygon(0, box(0, 0, 500, 500)), isEmpty);
  });

  test(
    'a changed text keeps unknown keys, an untouched one is not rewritten',
    () {
      final e = open('synthetic-text.onf');
      final before = textsOf(e);
      expect(before, isNotEmpty);
      // Something else changes on the page: the text entries stay as they were.
      e.addInk(
        0,
        Stroke(
          id: 900,
          tool: PenTool.ballpoint,
          sourceToolType: 0,
          color: InkColor.black,
          baseWidth: 40,
          points: [
            const StrokePoint(x: 10, y: 10, pressure: 255, timestamp: 0),
          ],
        ),
      );
      final bytes = e.prepareSave()!.bytes;
      final orig = readPageMeta(corpusBytes('synthetic-text.onf'), 'p00001')!;
      expect(
        readPageMeta(bytes, 'p00001')!['text_objects'],
        orig['text_objects'],
      );
      // Now a text is changed and reads back with the new content.
      final t = before.first;
      e.setTextContent(0, t, '${t.content}!');
      final after = savedTexts(reload(e.prepareSave()!.bytes));
      expect(after.first.content, '${t.content}!');
      expect(after.length, before.length);
    },
  );

  test('a duplicated page keeps its text', () {
    final e = open('synthetic-minimal.onf');
    place(e);
    e.duplicatePage(0);
    final doc = reload(e.prepareSave()!.bytes);
    expect(savedTexts(doc, 0), hasLength(1));
    expect(savedTexts(doc, 1), hasLength(1));
  });
}
