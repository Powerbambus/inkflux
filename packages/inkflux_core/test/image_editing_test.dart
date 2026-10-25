// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:inkflux_core/inkflux_core.dart';
import 'package:test/test.dart';

import 'corpus.dart';

/// A 1x1 PNG.
final png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==',
);

NoteEditor open(String name) {
  final bytes = corpusBytes(name);
  final doc = (loadDocument(
    bytes,
    confirmedNewerMajor: true,
  ) as LoadedDocument).document;
  return NoteEditor(doc, bytes);
}

AssetElement place(NoteEditor e, {int page = 0, Uint8List? bytes}) =>
    e.addImage(
      page,
      bytes: bytes ?? Uint8List.fromList(png),
      extension: 'png',
      pixelWidth: 1,
      pixelHeight: 1,
      x: 1000,
      y: 2000,
      width: 3000,
      height: 3000,
    );

List<AssetElement> assetsOf(NoteEditor e, [int page = 0]) => [
  for (final l in e.pages[page].layers) ...l.assets,
];

Document reload(Uint8List bytes) =>
    (loadDocument(bytes) as LoadedDocument).document;

List<AssetElement> savedAssets(Document d, [int page = 0]) => [
  for (final l in d.pages[page].content!.layers) ...l.assets,
];

void main() {
  test('an image is placed with a hash, an id and the top layer', () {
    final e = open('synthetic-minimal.onf');
    final a = place(e);
    expect(a.hash, hasLength(64));
    expect(a.id, 'a00001');
    expect(a.assetPath, 'assets/${a.hash}.png');
    expect(assetsOf(e).single, same(a));
    expect(e.assetBytes(a.assetPath), isNotNull);
    final b = place(e);
    expect(b.id, 'a00002');
    expect(b.hash, a.hash);
    expect(assetsOf(e), [a, b]);
  });

  test('an image is saved with its file, and reads back', () {
    final e = open('synthetic-minimal.onf');
    final a = place(e);
    final plan = e.prepareSave(now: DateTime.utc(2026))!;
    expect(plan.addedAssets.keys, [a.assetPath]);
    final doc = reload(plan.bytes);
    expect(doc.assets[a.assetPath], png);
    final saved = savedAssets(doc).single;
    expect(
      [saved.x, saved.y, saved.width, saved.height],
      [1000, 2000, 3000, 3000],
    );
    expect(saved.hash, a.hash);
    expect(saved.status, isA<AssetUsable>());
  });

  test('moving, resizing and cropping are saved and one undo step each', () {
    final e = open('synthetic-minimal.onf');
    var a = place(e);
    e.markSaved(e.prepareSave()!);
    a = e.moveAssets(0, [a], 100, -50).single;
    a = e.changeAssets(0, [
      (
        a,
        a.copyWith(
          width: 1500,
          height: 1500,
          crop: const ImageCrop(0, 0, 1, 1),
        ),
      ),
    ]).single;
    final doc = reload(e.prepareSave()!.bytes);
    final s = savedAssets(doc).single;
    expect([s.x, s.y, s.width, s.height], [1100, 1950, 1500, 1500]);
    expect(s.crop, isNotNull);
    e.undo();
    e.undo();
    expect(assetsOf(e).single.x, 1000);
    expect(assetsOf(e).single.crop, isNull);
    // Back to the saved state: nothing differs in the file.
    final again = reload(e.prepareSave()!.bytes);
    expect(savedAssets(again).single.crop, isNull);
  });

  test('a drag in a group merges into one command', () {
    final e = open('synthetic-minimal.onf');
    var a = place(e);
    e.beginGroup('Move');
    a = e.moveAssets(0, [a], 10, 0).single;
    a = e.moveAssets(0, [a], 10, 10).single;
    a = e.moveAssets(0, [a], 10, 10).single;
    e.endGroup();
    expect(assetsOf(e).single.x, 1030);
    e.undo();
    expect(assetsOf(e).single.x, 1000);
    expect(assetsOf(e).single.y, 2000);
    e.undo();
    expect(assetsOf(e), isEmpty);
  });

  test('a deleted image leaves the file, and undo brings it back', () {
    final e = open('synthetic-minimal.onf');
    final a = place(e);
    e.markSaved(e.prepareSave()!);
    e.removeAssets(0, [a]);
    final plan = e.prepareSave()!;
    expect(plan.removedAssets, {a.assetPath});
    final doc = reload(plan.bytes);
    expect(doc.assets.containsKey(a.assetPath), isFalse);
    expect(savedAssets(doc), isEmpty);
    e.markSaved(plan);
    // Undo after the save: the file is written again with the image.
    e.undo();
    final back = e.prepareSave()!;
    expect(back.addedAssets.keys, [a.assetPath]);
    expect(reload(back.bytes).assets[a.assetPath], png);
  });

  test('an image that another placement still uses stays in the file', () {
    final e = open('synthetic-minimal.onf');
    final a = place(e);
    place(e);
    e.markSaved(e.prepareSave()!);
    e.removeAssets(0, [a]);
    final plan = e.prepareSave()!;
    expect(plan.removedAssets, isEmpty);
    expect(reload(plan.bytes).assets.containsKey(a.assetPath), isTrue);
  });

  test('order within the layer: front and back', () {
    final e = open('synthetic-minimal.onf');
    final a = place(e);
    final b = place(e);
    expect(e.reorderAsset(0, a, toFront: true), isTrue);
    expect(assetsOf(e).map((x) => x.id), ['a00002', 'a00001']);
    expect(e.reorderAsset(0, a, toFront: true), isFalse);
    expect(e.reorderAsset(0, b, toFront: false), isFalse);
    final saved = savedAssets(reload(e.prepareSave()!.bytes));
    expect(saved.map((x) => x.id), ['a00002', 'a00001']);
    e.undo();
    expect(assetsOf(e).map((x) => x.id), ['a00001', 'a00002']);
  });

  test('hit tests and lasso', () {
    final e = open('synthetic-minimal.onf');
    final a = place(e);
    final b = e.addImage(
      0,
      bytes: Uint8List.fromList([...png, 0]),
      extension: 'png',
      pixelWidth: 1,
      pixelHeight: 1,
      x: 2000,
      y: 2500,
      width: 3000,
      height: 3000,
    );
    // Topmost first.
    expect(e.assetsAt(0, 2500, 3000), [b, a]);
    expect(e.assetsAt(0, 100, 100), isEmpty);
    List<(double, double)> box(double l, double t, double r, double bt) => [
      (l, t),
      (r, t),
      (r, bt),
      (l, bt),
    ];
    expect(e.assetsInPolygon(0, box(500, 1500, 4500, 5500)), [a]);
    expect(e.assetsInPolygon(0, box(0, 0, 9000, 9000)), [a, b]);
    expect(e.assetsInPolygon(0, box(0, 0, 2000, 2000)), isEmpty);
  });

  test('a duplicated page keeps its image, and the page is saved', () {
    final e = open('synthetic-minimal.onf');
    place(e);
    e.duplicatePage(0);
    final doc = reload(e.prepareSave()!.bytes);
    expect(savedAssets(doc, 0), hasLength(1));
    expect(savedAssets(doc, 1), hasLength(1));
    expect(doc.assets, hasLength(1));
  });

  test('deleting the page that held the image drops the file', () {
    final e = open('synthetic-minimal.onf');
    e.addPage();
    final a = place(e, page: 1);
    e.markSaved(e.prepareSave()!);
    e.removePages([1]);
    final plan = e.prepareSave()!;
    expect(reload(plan.bytes).assets.containsKey(a.assetPath), isFalse);
  });

  test('images of the test files stay and can be moved', () {
    final e = open('synthetic-images.onf');
    final before = assetsOf(e).length;
    expect(before, greaterThan(0));
    final a = assetsOf(e).first;
    e.moveAssets(0, [a], 50, 50);
    final doc = reload(e.prepareSave()!.bytes);
    expect(savedAssets(doc).length, before);
    expect(doc.assets.keys.toSet(), e.document.assets.keys.toSet());
  });
}
