// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:inkflux_core/inkflux_core.dart';
import 'package:test/test.dart';

import 'corpus.dart';

NoteEditor open() {
  final bytes = corpusBytes('synthetic-minimal.onf');
  final doc = (loadDocument(
    bytes,
    confirmedNewerMajor: true,
  ) as LoadedDocument).document;
  return NoteEditor(doc, bytes);
}

Stroke line(int id, int x, int y) => Stroke(
  id: id,
  tool: PenTool.ballpoint,
  sourceToolType: 0,
  color: InkColor.black,
  baseWidth: 40,
  points: [
    for (var i = 0; i < 3; i++)
      StrokePoint(x: x + i * 100, y: y, pressure: 255, timestamp: i * 10),
  ],
);

List<Ink> inkOf(NoteEditor e, int page) => [
  for (final l in e.pages[page].layers) ...l.ink,
];

void main() {
  test('paste puts copies with new ids and undoes as one step', () {
    final e = open();
    e.addInk(0, line(e.pages[0].nextInkId(), 1000, 1000));
    final text = e.addText(
      0,
      x: 500,
      y: 2000,
      width: 3000,
      height: 600,
      content: 'hi',
    );
    final clip = e.copyClip(0, ink: inkOf(e, 0), texts: [text])!;
    expect(clip.count, 2);
    final pasted = e.pasteClip(0, clip, dx: 700, dy: 300);
    expect(inkOf(e, 0), hasLength(2));
    final copy = pasted.ink.single as Stroke;
    expect(copy.id, isNot(inkOf(e, 0).first.id));
    expect(copy.points.first.x, 1700);
    expect(copy.points.first.y, 1300);
    expect(pasted.texts.single.x, 1200);
    expect(pasted.texts.single.id, isNot(text.id));
    e.undo();
    expect(inkOf(e, 0), hasLength(1));
    expect([for (final l in e.pages[0].layers) ...l.texts], hasLength(1));
    e.redo();
    expect(inkOf(e, 0), hasLength(2));
  });

  test('paste works on another page and keeps the clip on the page', () {
    final e = open();
    e.addPage();
    e.addInk(0, line(e.pages[0].nextInkId(), 1000, 1000));
    final clip = e.copyClip(0, ink: inkOf(e, 0))!;
    e.pasteClip(1, clip);
    expect(inkOf(e, 1).single.id, 1);
    expect((inkOf(e, 1).single as Stroke).points.first.x, 1000);
    final far = e.pasteClip(1, clip, dx: 10000000, dy: 0);
    expect(far.ink.single.bounds.right, lessThanOrEqualTo(e.pages[1].width));
    expect(far.ink.single.bounds.right, greaterThan(e.pages[1].width - 2));
  });

  test('copy of nothing on the page is null', () {
    final e = open();
    expect(e.copyClip(0, ink: [line(9, 0, 0)]), isNull);
  });
}
