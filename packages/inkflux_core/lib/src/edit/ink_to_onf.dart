// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The way back from the app model to the format model, for the ink of a
/// page (the counterpart of the mapping in `mapping.dart`).
library;

import 'dart:typed_data';

import 'package:onf_format/onf_format.dart';

import '../elements.dart';
import 'editable_page.dart';

OnfColor _color(InkColor c) =>
    OnfColor.fromBytes(c.red, c.green, c.blue, c.alpha);

OnfInk _toOnf(Ink ink, int layer) {
  switch (ink) {
    case Stroke():
      final hasTilt = ink.points.any((p) => p.tiltX != null);
      final hasAzimuth = ink.points.any((p) => p.azimuth != null);
      return OnfStroke(
        strokeId: ink.id,
        color: _color(ink.color),
        toolType: ink.sourceToolType,
        baseWidth: ink.baseWidth,
        layer: layer,
        createdAt: ink.createdAt,
        hasTilt: hasTilt,
        hasAzimuth: hasAzimuth,
        noPressure: ink.noPressure,
        noTimestamp: !ink.hasTimestamps,
        noTaperStart: ink.noTaperStart,
        noTaperEnd: ink.noTaperEnd,
        samples: [
          for (final p in ink.points)
            OnfSample(
              x: p.x,
              y: p.y,
              pressure: ink.noPressure ? 255 : p.pressure,
              timestamp: ink.hasTimestamps ? (p.timestamp ?? 0) : null,
              tiltX: hasTilt ? (p.tiltX ?? 0) : null,
              tiltY: hasTilt ? (p.tiltY ?? 0) : null,
              azimuth: hasAzimuth ? (p.azimuth ?? 0) : null,
            ),
        ],
      );
    case ShapeElement():
      return OnfShape(
        strokeId: ink.id,
        color: _color(ink.color),
        toolType: ink.sourceToolType,
        baseWidth: ink.baseWidth,
        layer: layer,
        createdAt: ink.createdAt,
        geometry: switch (ink.geometry) {
          EllipseGeometry(
            :final cx,
            :final cy,
            :final rx,
            :final ry,
            :final rotation,
          ) =>
            OnfEllipse(cx: cx, cy: cy, rx: rx, ry: ry, rotation: rotation),
          RectangleGeometry(
            :final cx,
            :final cy,
            :final width,
            :final height,
            :final rotation,
          ) =>
            OnfRectangle(
              cx: cx,
              cy: cy,
              width: width,
              height: height,
              rotation: rotation,
            ),
          LineGeometry(:final x1, :final y1, :final x2, :final y2) => OnfLine(
            x1: x1,
            y1: y1,
            x2: x2,
            y2: y2,
          ),
          TriangleGeometry(
            :final x1,
            :final y1,
            :final x2,
            :final y2,
            :final x3,
            :final y3,
          ) =>
            OnfTriangle(x1: x1, y1: y1, x2: x2, y2: y2, x3: x3, y3: y3),
        },
      );
  }
}

/// The bytes of the `strokes.bin` of [page]: its ink, layer by layer in
/// ascending order, each layer in drawing order (Sections 3.4 and 7.6).
Uint8List encodePageStrokes(EditablePage page) => encodeStrokes([
  for (final layer in page.layers)
    for (final ink in layer.ink) _toOnf(ink, layer.number),
]);
