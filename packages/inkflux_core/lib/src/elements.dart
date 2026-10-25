// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Content elements of a page: ink, text and placed assets.
///
/// All lengths are in `coord` units (1/100 mm), as in the file format; the
/// model keeps integers so that nothing is lost on a later write.
library;

/// An sRGB colour with straight alpha.
final class InkColor {
  const InkColor(this.red, this.green, this.blue, this.alpha);

  /// From a packed `0xAARRGGBB` value.
  const InkColor.argb(int v)
    : red = (v >> 16) & 0xFF,
      green = (v >> 8) & 0xFF,
      blue = v & 0xFF,
      alpha = (v >> 24) & 0xFF;

  static const black = InkColor(0, 0, 0, 255);
  static const white = InkColor(255, 255, 255, 255);

  final int red;
  final int green;
  final int blue;
  final int alpha;

  /// Packed `0xAARRGGBB`, the layout of Flutter's `Color.value`.
  int get argb => (alpha << 24) | (red << 16) | (green << 8) | blue;

  InkColor withAlpha(int a) => InkColor(red, green, blue, a);

  @override
  bool operator ==(Object other) => other is InkColor && other.argb == argb;

  @override
  int get hashCode => argb.hashCode;

  @override
  String toString() => 'InkColor(0x${argb.toRadixString(16).padLeft(8, '0')})';
}

/// The pen tools that are rendered (spec Section 7.4.2).
enum PenTool { ballpoint, fountain, pencil, highlighter }

/// One recorded pen sample with absolute values.
final class StrokePoint {
  const StrokePoint({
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

  /// 0 to 255.
  final int pressure;

  /// Milliseconds since the start of the stroke, if recorded.
  final int? timestamp;
  final int? tiltX;
  final int? tiltY;
  final int? azimuth;

  @override
  bool operator ==(Object other) =>
      other is StrokePoint &&
      other.x == x &&
      other.y == y &&
      other.pressure == pressure &&
      other.timestamp == timestamp &&
      other.tiltX == tiltX &&
      other.tiltY == tiltY &&
      other.azimuth == azimuth;

  @override
  int get hashCode =>
      Object.hash(x, y, pressure, timestamp, tiltX, tiltY, azimuth);
}

/// Something drawn with a pen: a [Stroke] or a [ShapeElement].
sealed class Ink {
  const Ink({
    required this.id,
    required this.tool,
    required this.sourceToolType,
    required this.color,
    required this.baseWidth,
    this.createdAt,
  });

  /// Unique among the ink of the page.
  final int id;

  /// The tool whose rules draw this ink. An unknown tool type is drawn as a
  /// ballpoint pen (Section 7.4.2).
  final PenTool tool;

  /// The tool type as stored, kept so that a writer can put it back.
  final int sourceToolType;
  final InkColor color;

  /// Base width (outline width for shapes).
  final int baseWidth;

  /// Creation time in milliseconds since the epoch, if known.
  final int? createdAt;
}

/// A freehand stroke.
final class Stroke extends Ink {
  Stroke({
    required super.id,
    required super.tool,
    required super.sourceToolType,
    required super.color,
    required super.baseWidth,
    required List<StrokePoint> points,
    super.createdAt,
    this.noPressure = false,
    this.noTaperStart = false,
    this.noTaperEnd = false,
    this.hasTimestamps = true,
  }) : points = List.unmodifiable(points);

  final List<StrokePoint> points;

  /// The device reported no pressure; all pressure values are 255.
  final bool noPressure;

  /// The fountain pen taper at that end is not applied (Section 7.7.3.1).
  final bool noTaperStart;
  final bool noTaperEnd;

  /// False if the stroke has no timestamps (their value is unknown, not 0).
  final bool hasTimestamps;
}

/// Geometry of a [ShapeElement]. Points are absolute page positions.
sealed class ShapeGeometry {
  const ShapeGeometry();
}

final class EllipseGeometry extends ShapeGeometry {
  const EllipseGeometry({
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

  /// Clockwise, in hundredths of a degree.
  final int rotation;
}

final class RectangleGeometry extends ShapeGeometry {
  const RectangleGeometry({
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

  /// Clockwise, in hundredths of a degree.
  final int rotation;
}

final class LineGeometry extends ShapeGeometry {
  const LineGeometry({
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
  });

  final int x1;
  final int y1;
  final int x2;
  final int y2;
}

final class TriangleGeometry extends ShapeGeometry {
  const TriangleGeometry({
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
}

/// A geometric outline, drawn with a pen tool.
final class ShapeElement extends Ink {
  const ShapeElement({
    required super.id,
    required super.tool,
    required super.sourceToolType,
    required super.color,
    required super.baseWidth,
    required this.geometry,
    super.createdAt,
  });

  final ShapeGeometry geometry;
}

/// Generic font families (Section 8.4.1).
enum GenericFamily {
  sansSerif('sans-serif'),
  serif('serif'),
  monospace('monospace');

  const GenericFamily(this.cssName);

  final String cssName;

  /// An unrecognised value falls back to sans-serif (Section 8.4.1).
  static GenericFamily parse(String s) => GenericFamily.values.firstWhere(
    (g) => g.cssName == s,
    orElse: () => GenericFamily.sansSerif,
  );
}

/// A font as requested by the writer.
final class FontRequest {
  const FontRequest(this.family, this.generic);

  final String family;
  final GenericFamily generic;

  @override
  bool operator ==(Object other) =>
      other is FontRequest &&
      other.family == family &&
      other.generic == generic;

  @override
  int get hashCode => Object.hash(family, generic);
}

/// Style of a run of characters; null fields inherit the default style.
final class TextStyleOverride {
  const TextStyleOverride({
    this.bold,
    this.italic,
    this.underline,
    this.strikethrough,
    this.color,
    this.fontSize,
    this.font,
  });

  final bool? bold;
  final bool? italic;
  final bool? underline;
  final bool? strikethrough;
  final InkColor? color;
  final int? fontSize;
  final FontRequest? font;
}

/// A character range (in Unicode code points) with its own style.
final class TextSpanRange {
  const TextSpanRange(this.start, this.end, this.style);

  final int start;
  final int end;
  final TextStyleOverride style;
}

/// A typed text box.
final class TextElement {
  TextElement({
    required this.id,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.content,
    required this.font,
    required this.fontSize,
    required this.color,
    required this.bold,
    required this.italic,
    List<TextSpanRange> spans = const [],
    this.hadSpansKey = false,
    this.createdAt,
  }) : spans = List.unmodifiable(spans);

  final String id;
  final int x;
  final int y;
  final int width;
  final int height;
  final String content;
  final FontRequest font;
  final int fontSize;
  final InkColor color;
  final bool bold;
  final bool italic;

  /// Style overrides, sorted and non-overlapping.
  final List<TextSpanRange> spans;

  /// The file had a `spans` key (possibly empty); kept for a later writer.
  final bool hadSpansKey;
  final int? createdAt;

  /// The length of [content] in Unicode code points (the unit of spans).
  int get length => content.runes.length;

  /// A copy with other box, content or default style; [spans] replaces the
  /// spans. Everything else is kept.
  TextElement copyWith({
    int? x,
    int? y,
    int? width,
    int? height,
    String? content,
    FontRequest? font,
    int? fontSize,
    InkColor? color,
    bool? bold,
    bool? italic,
    List<TextSpanRange>? spans,
  }) => TextElement(
    id: id,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    content: content ?? this.content,
    font: font ?? this.font,
    fontSize: fontSize ?? this.fontSize,
    color: color ?? this.color,
    bold: bold ?? this.bold,
    italic: italic ?? this.italic,
    spans: spans ?? this.spans,
    hadSpansKey: hadSpansKey,
    createdAt: createdAt,
  );
}

/// Kinds of placed assets.
enum AssetKind { image, pdf, unsupported }

/// Why an asset is corrupt (Section 9.2.1, 9.2.3, 9.4.5).
enum CorruptReason {
  hashMismatch,
  wrongMagic,
  malformedHeader,
  tooLarge,
  cropOutsideImage,
  encryptedPdf,

  /// The platform decoder rejected the image; set by the host when it
  /// decodes, not by the loader.
  undecodable,
}

/// Whether a placed asset can be shown.
sealed class AssetStatus {
  const AssetStatus();
}

/// The asset is present, intact and of a supported kind.
final class AssetUsable extends AssetStatus {
  const AssetUsable({this.pixelWidth, this.pixelHeight});

  /// Image dimensions from the header; null for PDF.
  final int? pixelWidth;
  final int? pixelHeight;
}

/// The asset file is not in the archive (Section 9.3.2).
final class AssetMissing extends AssetStatus {
  const AssetMissing();
}

/// The extension is not supported by this reader (Sections 9.2.2, 9.4.4).
final class AssetUnsupported extends AssetStatus {
  const AssetUnsupported();
}

/// The asset is damaged (Section 9.2.3).
final class AssetCorrupt extends AssetStatus {
  const AssetCorrupt(this.reason);

  final CorruptReason reason;
}

/// Pixel region of an image.
final class ImageCrop {
  const ImageCrop(this.x, this.y, this.width, this.height);

  final int x;
  final int y;
  final int width;
  final int height;
}

/// A placed image or PDF page.
final class AssetElement {
  const AssetElement({
    required this.id,
    required this.hash,
    required this.extension,
    required this.kind,
    required this.status,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.crop,
    this.pdfPage,
    this.createdAt,
  });

  final String id;

  /// Lowercase SHA-256 hex of the asset file.
  final String hash;
  final String extension;
  final AssetKind kind;
  final AssetStatus status;
  final int x;
  final int y;
  final int width;
  final int height;
  final ImageCrop? crop;
  final int? pdfPage;
  final int? createdAt;

  /// Key of the asset file in [Document.assets].
  String get assetPath => 'assets/$hash.$extension';

  /// Key of what is drawn for this placement: the file, and for a PDF the
  /// page too (placements of one PDF file show different pages).
  String get renderKey =>
      kind == AssetKind.pdf ? '$assetPath#${pdfPage ?? 1}' : assetPath;

  /// A copy with another place, size or crop; [crop] null with [clearCrop]
  /// removes the crop. Everything else is kept.
  AssetElement copyWith({
    int? x,
    int? y,
    int? width,
    int? height,
    ImageCrop? crop,
    bool clearCrop = false,
  }) => AssetElement(
    id: id,
    hash: hash,
    extension: extension,
    kind: kind,
    status: status,
    x: x ?? this.x,
    y: y ?? this.y,
    width: width ?? this.width,
    height: height ?? this.height,
    crop: clearCrop ? null : crop ?? this.crop,
    pdfPage: pdfPage,
    createdAt: createdAt,
  );
}
