// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Copied ink, pictures and text boxes, for copy, cut, paste and duplicate.
library;

import '../elements.dart';
import 'ink_geometry.dart';

/// What was copied: independent of the page it came from, in the drawing
/// order of that page. The elements are immutable, so a [SelectionClip] stays valid
/// whatever happens to the page afterwards.
final class SelectionClip {
  SelectionClip({
    required List<Ink> ink,
    required List<AssetElement> assets,
    required List<TextElement> texts,
    required this.bounds,
  }) : ink = List.unmodifiable(ink),
       assets = List.unmodifiable(assets),
       texts = List.unmodifiable(texts);

  final List<Ink> ink;
  final List<AssetElement> assets;
  final List<TextElement> texts;

  /// The box around everything, at the place it was copied from.
  final InkBounds bounds;

  int get count => ink.length + assets.length + texts.length;
  bool get isEmpty => count == 0;
}

/// [ink] with another id.
Ink inkWithId(Ink ink, int id) {
  switch (ink) {
    case Stroke():
      return Stroke(
        id: id,
        tool: ink.tool,
        sourceToolType: ink.sourceToolType,
        color: ink.color,
        baseWidth: ink.baseWidth,
        createdAt: ink.createdAt,
        points: ink.points,
        noPressure: ink.noPressure,
        noTaperStart: ink.noTaperStart,
        noTaperEnd: ink.noTaperEnd,
        hasTimestamps: ink.hasTimestamps,
      );
    case ShapeElement():
      return ShapeElement(
        id: id,
        tool: ink.tool,
        sourceToolType: ink.sourceToolType,
        color: ink.color,
        baseWidth: ink.baseWidth,
        createdAt: ink.createdAt,
        geometry: ink.geometry,
      );
  }
}

/// [a] with another id and place.
AssetElement assetCopy(AssetElement a, String id, int x, int y) => AssetElement(
  id: id,
  hash: a.hash,
  extension: a.extension,
  kind: a.kind,
  status: a.status,
  x: x,
  y: y,
  width: a.width,
  height: a.height,
  crop: a.crop,
  pdfPage: a.pdfPage,
  createdAt: a.createdAt,
);

/// [t] with another id and place.
TextElement textCopy(TextElement t, String id, int x, int y) => TextElement(
  id: id,
  x: x,
  y: y,
  width: t.width,
  height: t.height,
  content: t.content,
  font: t.font,
  fontSize: t.fontSize,
  color: t.color,
  bold: t.bold,
  italic: t.italic,
  spans: t.spans,
  hadSpansKey: t.hadSpansKey,
  createdAt: t.createdAt,
);

/// What a paste put on the page (the new elements).
final class Pasted {
  const Pasted(this.ink, this.assets, this.texts);

  final List<Ink> ink;
  final List<AssetElement> assets;
  final List<TextElement> texts;
}
