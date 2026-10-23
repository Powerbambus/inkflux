// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Plain Dart data model of what an ONF file contains (the FORMAT model, not
/// the application's document model).
library;

import 'dart:typed_data';

bool _deepEq(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEq(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !_deepEq(a[k], b[k])) return false;
    }
    return true;
  }
  return a == b;
}

int _deepHash(Object? o) {
  if (o is List) return Object.hashAll(o.map(_deepHash));
  if (o is Map) {
    return Object.hashAllUnordered(
      o.entries.map((e) => Object.hash(e.key, _deepHash(e.value))),
    );
  }
  return o.hashCode;
}

/// Value equality over [props], comparing lists and maps deeply.
mixin OnfValue {
  List<Object?> get props;

  @override
  bool operator ==(Object other) =>
      other.runtimeType == runtimeType &&
      _deepEq(props, (other as OnfValue).props);

  @override
  int get hashCode => _deepHash(props);
}

/// An sRGB colour with straight alpha, packed as `0xRRGGBBAA` (Section 5.2).
final class OnfColor with OnfValue {
  const OnfColor(this.rgba);

  OnfColor.fromBytes(int r, int g, int b, int a)
    : rgba = (r << 24) | (g << 16) | (b << 8) | a;

  final int rgba;

  int get red => (rgba >> 24) & 0xFF;
  int get green => (rgba >> 16) & 0xFF;
  int get blue => (rgba >> 8) & 0xFF;
  int get alpha => rgba & 0xFF;

  /// `#RRGGBBAA`, uppercase (Section 2.3.5: writers SHOULD use uppercase).
  String toHex() => '#${rgba.toRadixString(16).toUpperCase().padLeft(8, '0')}';

  /// Parses `#RRGGBBAA`; digits are case-insensitive. Returns null if invalid.
  static OnfColor? tryParse(String s) {
    if (!RegExp(r'^#[0-9a-fA-F]{8}$').hasMatch(s)) return null;
    return OnfColor(int.parse(s.substring(1), radix: 16));
  }

  @override
  List<Object?> get props => [rgba];

  @override
  String toString() => 'OnfColor(${toHex()})';
}

/// The only background types this version defines (Section 6.3.1). Other
/// values are kept as plain strings and treated like `blank` (Section 6.3.3).
const knownBackgroundTypes = {'blank', 'ruled', 'grid', 'dotted'};

/// Page background (Section 6.3).
final class OnfBackground with OnfValue {
  const OnfBackground({
    required this.type,
    required this.color,
    this.foregroundColor,
    this.spacing,
    this.topMargin,
    this.lineWidth,
  });

  final String type;
  final OnfColor color;
  final OnfColor? foregroundColor;
  final int? spacing;
  final int? topMargin;
  final int? lineWidth;

  @override
  List<Object?> get props => [
    type,
    color,
    foregroundColor,
    spacing,
    topMargin,
    lineWidth,
  ];
}

/// Character style override of a text object (Section 8.3.1).
final class OnfTextSpan with OnfValue {
  const OnfTextSpan({
    required this.start,
    required this.end,
    this.bold,
    this.italic,
    this.underline,
    this.strikethrough,
    this.color,
    this.fontSize,
    this.fontFamily,
    this.genericFamily,
  });

  final int start;
  final int end;
  final bool? bold;
  final bool? italic;
  final bool? underline;
  final bool? strikethrough;
  final OnfColor? color;
  final int? fontSize;
  final String? fontFamily;
  final String? genericFamily;

  @override
  List<Object?> get props => [
    start,
    end,
    bold,
    italic,
    underline,
    strikethrough,
    color,
    fontSize,
    fontFamily,
    genericFamily,
  ];
}

/// A typed text box (Section 8).
final class OnfTextObject with OnfValue {
  const OnfTextObject({
    required this.id,
    required this.layer,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.content,
    required this.fontFamily,
    required this.genericFamily,
    required this.fontSize,
    required this.color,
    required this.bold,
    required this.italic,
    this.spans,
    this.createdAt,
  });

  final String id;
  final int layer;
  final int x;
  final int y;
  final int width;
  final int height;
  final String content;
  final String fontFamily;
  final String genericFamily;
  final int fontSize;
  final OnfColor color;
  final bool bold;
  final bool italic;

  /// Null if the `spans` key is absent.
  final List<OnfTextSpan>? spans;
  final int? createdAt;

  @override
  List<Object?> get props => [
    id,
    layer,
    x,
    y,
    width,
    height,
    content,
    fontFamily,
    genericFamily,
    fontSize,
    color,
    bold,
    italic,
    spans,
    createdAt,
  ];
}

/// Image crop region in pixels of the decoded image (Section 9.4.5).
final class OnfCrop with OnfValue {
  const OnfCrop({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final int x;
  final int y;
  final int width;
  final int height;

  @override
  List<Object?> get props => [x, y, width, height];
}

/// Placement of an embedded asset on a page (Section 9.3).
final class OnfAssetRef with OnfValue {
  const OnfAssetRef({
    required this.id,
    required this.layer,
    required this.hash,
    required this.extension,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.crop,
    this.pdfPage,
    this.createdAt,
  });

  final String id;
  final int layer;
  final String hash;
  final String extension;
  final int x;
  final int y;
  final int width;
  final int height;
  final OnfCrop? crop;
  final int? pdfPage;
  final int? createdAt;

  /// Archive path of the referenced file, for example `assets/<hash>.png`.
  String get assetPath => 'assets/$hash.$extension';

  @override
  List<Object?> get props => [
    id,
    layer,
    hash,
    extension,
    x,
    y,
    width,
    height,
    crop,
    pdfPage,
    createdAt,
  ];
}

/// One pen sample with absolute values (Section 7.5).
final class OnfSample with OnfValue {
  const OnfSample({
    required this.x,
    required this.y,
    required this.pressure,
    this.timestamp,
    this.tiltX,
    this.tiltY,
    this.azimuth,
  });

  final int x;
  final int y;
  final int pressure;

  /// Milliseconds since stroke start; null if the stroke has `NO_TIMESTAMP`.
  final int? timestamp;
  final int? tiltX;
  final int? tiltY;
  final int? azimuth;

  @override
  List<Object?> get props => [x, y, pressure, timestamp, tiltX, tiltY, azimuth];
}

/// Tool type values (Section 7.4.2).
abstract final class OnfTool {
  static const ballpoint = 0;
  static const fountain = 1;
  static const pencil = 2;
  static const highlighter = 3;
  static const removed = 4;
}

/// Ink: a [OnfStroke] or an [OnfShape] (both stored in `strokes.bin`).
sealed class OnfInk with OnfValue {
  const OnfInk({
    required this.strokeId,
    required this.color,
    required this.toolType,
    required this.baseWidth,
    required this.layer,
    this.createdAt,
  });

  /// Unique among all ink of the page (Section 7.4.1).
  final int strokeId;
  final OnfColor color;
  final int toolType;
  final int baseWidth;
  final int layer;
  final int? createdAt;
}

/// A pen stroke (Section 7.4).
final class OnfStroke extends OnfInk {
  OnfStroke({
    required super.strokeId,
    required super.color,
    required super.toolType,
    required super.baseWidth,
    required super.layer,
    required List<OnfSample> samples,
    super.createdAt,
    this.hasTilt = false,
    this.hasAzimuth = false,
    this.noPressure = false,
    this.noTimestamp = false,
    this.noTaperStart = false,
    this.noTaperEnd = false,
  }) : samples = List.unmodifiable(samples);

  final List<OnfSample> samples;
  final bool hasTilt;
  final bool hasAzimuth;
  final bool noPressure;
  final bool noTimestamp;
  final bool noTaperStart;
  final bool noTaperEnd;

  @override
  List<Object?> get props => [
    strokeId,
    color,
    toolType,
    baseWidth,
    layer,
    createdAt,
    samples,
    hasTilt,
    hasAzimuth,
    noPressure,
    noTimestamp,
    noTaperStart,
    noTaperEnd,
  ];
}

/// Geometry of a [OnfShape] (Section 7.9.4).
sealed class OnfShapeGeometry with OnfValue {
  const OnfShapeGeometry();
}

/// Shape type 1.
final class OnfEllipse extends OnfShapeGeometry {
  const OnfEllipse({
    required this.cx,
    required this.cy,
    required this.rx,
    required this.ry,
    required this.rotation,
  });

  final int cx;
  final int cy;
  final int rx;
  final int ry;

  /// Hundredths of a degree, 0 to 35999.
  final int rotation;

  @override
  List<Object?> get props => [cx, cy, rx, ry, rotation];
}

/// Shape type 2.
final class OnfRectangle extends OnfShapeGeometry {
  const OnfRectangle({
    required this.cx,
    required this.cy,
    required this.width,
    required this.height,
    required this.rotation,
  });

  final int cx;
  final int cy;
  final int width;
  final int height;
  final int rotation;

  @override
  List<Object?> get props => [cx, cy, width, height, rotation];
}

/// Shape type 3.
final class OnfLine extends OnfShapeGeometry {
  const OnfLine({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });

  final int x1;
  final int y1;
  final int x2;
  final int y2;

  @override
  List<Object?> get props => [x1, y1, x2, y2];
}

/// Shape type 4.
final class OnfTriangle extends OnfShapeGeometry {
  const OnfTriangle({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    required this.x3,
    required this.y3,
  });

  final int x1;
  final int y1;
  final int x2;
  final int y2;
  final int x3;
  final int y3;

  @override
  List<Object?> get props => [x1, y1, x2, y2, x3, y3];
}

/// A geometric outline stored by its parameters (Section 7.9).
final class OnfShape extends OnfInk {
  const OnfShape({
    required super.strokeId,
    required super.color,
    required super.toolType,
    required super.baseWidth,
    required super.layer,
    required this.geometry,
    super.createdAt,
  });

  final OnfShapeGeometry geometry;

  @override
  List<Object?> get props => [
    strokeId,
    color,
    toolType,
    baseWidth,
    layer,
    createdAt,
    geometry,
  ];
}

/// One page: `meta.json` plus `strokes.bin` (Sections 6.2, 7).
final class OnfPage with OnfValue {
  OnfPage({
    required this.width,
    required this.height,
    required this.background,
    List<OnfTextObject> textObjects = const [],
    List<OnfAssetRef> assets = const [],
    List<OnfInk> ink = const [],
  }) : textObjects = List.unmodifiable(textObjects),
       assets = List.unmodifiable(assets),
       ink = List.unmodifiable(ink);

  final int width;
  final int height;
  final OnfBackground background;
  final List<OnfTextObject> textObjects;
  final List<OnfAssetRef> assets;

  /// Strokes and shapes in chunk order (Section 7.6).
  final List<OnfInk> ink;

  @override
  List<Object?> get props => [
    width,
    height,
    background,
    textObjects,
    assets,
    ink,
  ];
}

/// A whole ONF file.
final class OnfDocument with OnfValue {
  OnfDocument({
    required this.onfVersion,
    required this.title,
    required this.createdAt,
    required this.modifiedAt,
    required List<OnfPage> pages,
    this.generator,
    Map<String, Uint8List> assets = const {},
    this.thumbnail,
  }) : pages = List.unmodifiable(pages),
       assets = Map.unmodifiable(assets);

  /// The spec version this library reads and writes.
  static const supportedVersion = '0.5.0';

  final String onfVersion;
  final String title;
  final DateTime createdAt;
  final DateTime modifiedAt;
  final String? generator;

  /// Pages in display order (ascending manifest `order`).
  final List<OnfPage> pages;

  /// Embedded asset files by archive path (`assets/<hash>.<ext>`).
  final Map<String, Uint8List> assets;

  /// Raw `thumbnail.png`, if present.
  final Uint8List? thumbnail;

  @override
  List<Object?> get props => [
    onfVersion,
    title,
    createdAt,
    modifiedAt,
    generator,
    pages,
    assets,
    thumbnail,
  ];
}
