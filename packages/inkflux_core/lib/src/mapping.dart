// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Mapping from the ONF format model to the application's document model.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:onf_format/onf_format.dart';

import 'document.dart';
import 'elements.dart';
import 'image_probe.dart';
import 'notices.dart';
import 'page.dart';

/// Decoded size limit of an image, in pixels (spec Section 9.2.3).
const maxImagePixels = 100000000;

/// Warning sections that [mapDocument] turns into dedicated notices instead.
const _handledWarningSections = {'9.2.2', '9.2.1', '9.3.2', '10.3'};

/// Maps a read result to a [Document].
///
/// A page with a page-level error becomes an unreadable page at its position;
/// the other pages are mapped normally. Asset problems become notices and
/// statuses, never errors.
Document mapDocument(OnfReadResult result, {String? newerMajorVersion}) {
  final source = result.document;
  final notices = <DocumentNotice>[];
  if (newerMajorVersion != null) {
    notices.add(MajorVersionNotice(fileVersion: newerMajorVersion));
  }
  for (final issue in result.issues) {
    if (issue.isError || _handledWarningSections.contains(issue.section)) {
      continue;
    }
    notices.add(
      FormatWarningNotice(
        section: issue.section,
        message: issue.message,
        pageId: issue.pageId,
      ),
    );
  }

  final checker = _AssetChecker(source.assets);
  final pages = <NotePage>[];
  for (final slot in result.slots) {
    final onfPage = slot.page;
    if (onfPage == null) {
      final error = slot.error!;
      pages.add(
        NotePage(
          id: slot.id,
          state: PageUnreadable(
            section: error.section,
            reason: error.message,
            rawMeta: slot.rawMeta,
            rawStrokes: slot.rawStrokes,
          ),
        ),
      );
    } else {
      pages.add(
        NotePage(
          id: slot.id,
          state: PageLoaded(_mapPage(slot.id, onfPage, checker, notices)),
        ),
      );
    }
  }

  return Document(
    title: source.title,
    createdAt: source.createdAt,
    modifiedAt: source.modifiedAt,
    generator: source.generator,
    formatVersion: source.onfVersion,
    pages: pages,
    notices: notices,
    assets: source.assets,
    thumbnail: source.thumbnail,
  );
}

PageContent _mapPage(
  String pageId,
  OnfPage page,
  _AssetChecker checker,
  List<DocumentNotice> notices,
) {
  final layers = <int, _LayerBuilder>{};
  _LayerBuilder layer(int n) => layers.putIfAbsent(n, _LayerBuilder.new);

  final reported = <String>{};
  for (final a in page.assets) {
    final element = _mapAsset(a, checker);
    layer(a.layer).assets.add(element);
    final notice = _assetNotice(pageId, element);
    if (notice != null &&
        reported.add('${element.hash}/${notice.runtimeType}')) {
      notices.add(notice);
    }
  }
  for (final t in page.textObjects) {
    layer(t.layer).texts.add(_mapText(t));
  }
  for (final ink in page.ink) {
    layer(ink.layer).ink.add(_mapInk(ink));
  }

  final numbers = layers.keys.toList()..sort();
  return PageContent(
    width: page.width,
    height: page.height,
    background: _mapBackground(page.background),
    layers: [
      for (final n in numbers)
        PageLayer(
          number: n,
          assets: layers[n]!.assets,
          texts: layers[n]!.texts,
          ink: layers[n]!.ink,
        ),
    ],
  );
}

class _LayerBuilder {
  final assets = <AssetElement>[];
  final texts = <TextElement>[];
  final ink = <Ink>[];
}

InkColor _color(OnfColor c) => InkColor(c.red, c.green, c.blue, c.alpha);

PageBackground _mapBackground(OnfBackground b) {
  final kind = switch (b.type) {
    'ruled' => BackgroundKind.ruled,
    'grid' => BackgroundKind.grid,
    'dotted' => BackgroundKind.dotted,
    _ => BackgroundKind.blank,
  };
  return PageBackground(
    kind: kind,
    surfaceColor: _color(b.color),
    patternColor: b.foregroundColor == null ? null : _color(b.foregroundColor!),
    spacing: b.spacing,
    topMargin: b.topMargin ?? 0,
    lineWidth: b.lineWidth,
    sourceType: b.type,
  );
}

PenTool _tool(int toolType) => switch (toolType) {
  OnfTool.fountain => PenTool.fountain,
  OnfTool.pencil => PenTool.pencil,
  OnfTool.highlighter => PenTool.highlighter,
  // Ballpoint and every unrecognised value (Section 7.4.2).
  _ => PenTool.ballpoint,
};

Ink _mapInk(OnfInk ink) => switch (ink) {
  OnfStroke() => Stroke(
    id: ink.strokeId,
    tool: _tool(ink.toolType),
    sourceToolType: ink.toolType,
    color: _color(ink.color),
    baseWidth: ink.baseWidth,
    createdAt: ink.createdAt,
    noPressure: ink.noPressure,
    noTaperStart: ink.noTaperStart,
    noTaperEnd: ink.noTaperEnd,
    hasTimestamps: !ink.noTimestamp,
    points: [
      for (final s in ink.samples)
        StrokePoint(
          x: s.x,
          y: s.y,
          pressure: s.pressure,
          timestamp: s.timestamp,
          tiltX: s.tiltX,
          tiltY: s.tiltY,
          azimuth: s.azimuth,
        ),
    ],
  ),
  OnfShape() => ShapeElement(
    id: ink.strokeId,
    tool: _tool(ink.toolType),
    sourceToolType: ink.toolType,
    color: _color(ink.color),
    baseWidth: ink.baseWidth,
    createdAt: ink.createdAt,
    geometry: switch (ink.geometry) {
      OnfEllipse(:final cx, :final cy, :final rx, :final ry, :final rotation) =>
        EllipseGeometry(cx: cx, cy: cy, rx: rx, ry: ry, rotation: rotation),
      OnfRectangle(
        :final cx,
        :final cy,
        :final width,
        :final height,
        :final rotation,
      ) =>
        RectangleGeometry(
          cx: cx,
          cy: cy,
          width: width,
          height: height,
          rotation: rotation,
        ),
      OnfLine(:final x1, :final y1, :final x2, :final y2) => LineGeometry(
        x1: x1,
        y1: y1,
        x2: x2,
        y2: y2,
      ),
      OnfTriangle(
        :final x1,
        :final y1,
        :final x2,
        :final y2,
        :final x3,
        :final y3,
      ) =>
        TriangleGeometry(x1: x1, y1: y1, x2: x2, y2: y2, x3: x3, y3: y3),
    },
  ),
};

TextElement _mapText(OnfTextObject t) {
  final font = FontRequest(t.fontFamily, GenericFamily.parse(t.genericFamily));
  return TextElement(
    id: t.id,
    x: t.x,
    y: t.y,
    width: t.width,
    height: t.height,
    content: t.content,
    font: font,
    fontSize: t.fontSize,
    color: _color(t.color),
    bold: t.bold,
    italic: t.italic,
    hadSpansKey: t.spans != null,
    createdAt: t.createdAt,
    spans: [
      for (final s in t.spans ?? const <OnfTextSpan>[])
        TextSpanRange(
          s.start,
          s.end,
          TextStyleOverride(
            bold: s.bold,
            italic: s.italic,
            underline: s.underline,
            strikethrough: s.strikethrough,
            color: s.color == null ? null : _color(s.color!),
            fontSize: s.fontSize,
            font: s.fontFamily == null && s.genericFamily == null
                ? null
                : FontRequest(
                    s.fontFamily ?? t.fontFamily,
                    GenericFamily.parse(s.genericFamily ?? t.genericFamily),
                  ),
          ),
        ),
    ],
  );
}

AssetElement _mapAsset(OnfAssetRef a, _AssetChecker checker) {
  final kind = switch (a.extension) {
    'webp' || 'png' || 'jpg' => AssetKind.image,
    'pdf' => AssetKind.pdf,
    _ => AssetKind.unsupported,
  };
  return AssetElement(
    id: a.id,
    hash: a.hash,
    extension: a.extension,
    kind: kind,
    status: checker.check(a, kind),
    x: a.x,
    y: a.y,
    width: a.width,
    height: a.height,
    crop: a.crop == null
        ? null
        : ImageCrop(a.crop!.x, a.crop!.y, a.crop!.width, a.crop!.height),
    pdfPage: a.pdfPage,
    createdAt: a.createdAt,
  );
}

DocumentNotice? _assetNotice(String pageId, AssetElement e) =>
    switch (e.status) {
      AssetUsable() => null,
      AssetMissing() => MissingAssetNotice(hash: e.hash, pageId: pageId),
      AssetUnsupported() => UnsupportedAssetFormatNotice(
        hash: e.hash,
        extension: e.extension,
        pageId: pageId,
      ),
      AssetCorrupt(:final reason) => CorruptAssetNotice(
        hash: e.hash,
        reason: reason,
        pageId: pageId,
      ),
    };

/// Decides whether each placed asset can be shown. Hash and header checks run
/// once per asset file.
class _AssetChecker {
  _AssetChecker(this.assets);

  final Map<String, Uint8List> assets;
  final _fileChecks = <String, Object>{};

  // SPEC-AMBIGUITY: an asset can be missing, of an unsupported format and
  // corrupt at once, and Sections 9.2.2, 9.2.3 and 9.3.2 do not rank the
  // events. Order used: unsupported extension, missing, hash mismatch, magic
  // number, header, size limit, crop; the first that applies is signalled.
  AssetStatus check(OnfAssetRef a, AssetKind kind) {
    if (kind == AssetKind.unsupported) return const AssetUnsupported();
    final bytes = assets[a.assetPath];
    if (bytes == null) return const AssetMissing();

    final file = _fileChecks.putIfAbsent(
      a.assetPath,
      () => _checkFile(a, kind, bytes),
    );
    if (file is AssetCorrupt) return file;
    // The file is intact; whether a page can be drawn is up to the renderer
    // (the model does not parse PDF).
    if (kind == AssetKind.pdf) return const AssetUsable();

    final size = file as ImageSize;
    final crop = a.crop;
    if (crop != null &&
        (crop.x + crop.width > size.width ||
            crop.y + crop.height > size.height)) {
      return const AssetCorrupt(CorruptReason.cropOutsideImage);
    }
    return AssetUsable(pixelWidth: size.width, pixelHeight: size.height);
  }

  /// An [AssetCorrupt], or the [ImageSize] (a record for PDF is not needed:
  /// PDF returns a zero size).
  Object _checkFile(OnfAssetRef a, AssetKind kind, Uint8List bytes) {
    if (sha256Hex(bytes) != a.hash) {
      return const AssetCorrupt(CorruptReason.hashMismatch);
    }
    if (kind == AssetKind.pdf) {
      if (!_isPdf(bytes)) return const AssetCorrupt(CorruptReason.wrongMagic);
      if (_isEncryptedPdf(bytes)) {
        return const AssetCorrupt(CorruptReason.encryptedPdf);
      }
      return (width: 0, height: 0);
    }
    final probe = probeImage(a.extension, bytes);
    final size = probe.size;
    if (size == null) {
      return AssetCorrupt(
        probe.failure == ProbeFailure.wrongMagic
            ? CorruptReason.wrongMagic
            : CorruptReason.malformedHeader,
      );
    }
    if (size.width < 1 || size.height < 1) {
      return const AssetCorrupt(CorruptReason.malformedHeader);
    }
    if (size.width * size.height > maxImagePixels) {
      return const AssetCorrupt(CorruptReason.tooLarge);
    }
    return size;
  }
}

bool _isPdf(Uint8List b) =>
    b.length >= 5 &&
    b[0] == 0x25 &&
    b[1] == 0x50 &&
    b[2] == 0x44 &&
    b[3] == 0x46 &&
    b[4] == 0x2D;

// SPEC-AMBIGUITY: Section 9.2.3 says an encrypted PDF is corrupt but not how
// to detect that without a PDF parser. A `/Encrypt` entry anywhere in the
// file is used as the test, which can also match text inside a stream.
bool _isEncryptedPdf(Uint8List b) => latin1.decode(b).contains('/Encrypt');
