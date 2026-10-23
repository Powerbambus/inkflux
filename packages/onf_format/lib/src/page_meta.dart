// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// `meta.json` parsing and serialisation (spec Sections 6.2, 6.3, 8, 9).
library;

import 'issues.dart';
import 'json_util.dart';
import 'model.dart';
import 'strokes_codec.dart' show WarningSink;

const _i32Min = -2147483648;
const _i32Max = 2147483647;

/// Asset extensions this version defines (Section 9.2.2).
const knownAssetExtensions = {'webp', 'png', 'jpg', 'pdf'};
const _imageExtensions = {'webp', 'png', 'jpg'};

const knownGenericFamilies = {'sans-serif', 'serif', 'monospace'};

final _hashPattern = RegExp(r'^[0-9a-f]{64}$');

/// The non-ink content of a page.
class PageMeta {
  PageMeta(
    this.width,
    this.height,
    this.background,
    this.textObjects,
    this.assets,
  );

  final int width;
  final int height;
  final OnfBackground background;
  final List<OnfTextObject> textObjects;
  final List<OnfAssetRef> assets;
}

/// Parses the decoded JSON of a `meta.json`.
PageMeta parsePageMeta(Object? json, {WarningSink? warn}) {
  final root = JsonObj.of(json, 'meta.json');
  final width = root.reqInt('width', min: 1, max: _i32Max, section: '6.2.2');
  final height = root.reqInt('height', min: 1, max: _i32Max, section: '6.2.2');
  final background = _parseBackground(
    root.reqObj('background', section: '6.2.2'),
    warn,
  );

  final textIds = <String>{};
  final texts = <OnfTextObject>[];
  for (final item in root.reqList('text_objects', section: '6.2.2')) {
    final t = _parseText(JsonObj.of(item, 'text object'), warn);
    if (!textIds.add(t.id)) {
      throw PageFormatException('8.3', 'duplicate text object id "${t.id}"');
    }
    texts.add(t);
  }

  final assetIds = <String>{};
  final assets = <OnfAssetRef>[];
  for (final item in root.reqList('assets', section: '6.2.2')) {
    final a = _parseAsset(JsonObj.of(item, 'asset reference'), warn);
    if (!assetIds.add(a.id)) {
      throw PageFormatException('9.3.2', 'duplicate asset id "${a.id}"');
    }
    assets.add(a);
  }
  return PageMeta(width, height, background, texts, assets);
}

OnfColor _color(JsonObj o, String key, String section) {
  final c = OnfColor.tryParse(o.reqString(key, section: section));
  if (c == null) {
    throw PageFormatException(section, '${o.context}: "$key" is not #RRGGBBAA');
  }
  return c;
}

OnfColor? _optColor(JsonObj o, String key, String section) =>
    o.has(key) ? _color(o, key, section) : null;

OnfBackground _parseBackground(JsonObj o, WarningSink? warn) {
  final type = o.reqString('type', section: '6.3.1');
  final color = _color(o, 'color', '6.3.1');
  if (!knownBackgroundTypes.contains(type)) {
    warn?.call('6.3.3', 'unknown background type "$type", using plain color');
    return OnfBackground(type: type, color: color);
  }
  if (type == 'blank') return OnfBackground(type: type, color: color);
  // SPEC-AMBIGUITY: fields that do not apply to the type are not validated
  // and not kept (Section 6.3.1 only says a reader "ignores" them).
  return OnfBackground(
    type: type,
    color: color,
    foregroundColor: _color(o, 'foreground_color', '6.3.1'),
    spacing: o.reqInt('spacing', min: 1, max: _i32Max, section: '6.3.1'),
    topMargin: o.optInt('top_margin', min: 0, max: _i32Max, section: '6.3.1'),
    lineWidth: type == 'dotted'
        ? null
        : o.optInt('line_width', min: 1, max: _i32Max, section: '6.3.1'),
  );
}

int _layer(JsonObj o) => o.reqInt('layer', min: 1, max: 65535, section: '5.6');

OnfTextObject _parseText(JsonObj o, WarningSink? warn) {
  final content = o.reqString('content', section: '8.3');
  final codePoints = content.runes.length;
  final generic = o.reqString('generic_family', section: '8.3');
  if (!knownGenericFamilies.contains(generic)) {
    warn?.call('8.4.1', 'unknown generic_family "$generic", using sans-serif');
  }

  List<OnfTextSpan>? spans;
  final rawSpans = o.optList('spans', section: '8.3.1');
  if (rawSpans != null) {
    if (rawSpans.length > 65535) {
      throw PageFormatException('8.3.1', 'more than 65535 spans');
    }
    spans = [];
    var previousEnd = 0;
    for (final item in rawSpans) {
      final s = _parseSpan(JsonObj.of(item, 'span'), codePoints, warn);
      if (s.start < previousEnd) {
        throw PageFormatException(
          '8.3.1',
          'spans are not sorted or overlap at ${s.start}',
        );
      }
      previousEnd = s.end;
      spans.add(s);
    }
  }

  return OnfTextObject(
    // SPEC-AMBIGUITY: Section 8.3 gives no format for ids; any string.
    id: o.reqString('id', section: '8.3'),
    layer: _layer(o),
    x: o.reqInt('x', min: _i32Min, max: _i32Max, section: '8.3'),
    y: o.reqInt('y', min: _i32Min, max: _i32Max, section: '8.3'),
    width: o.reqInt('width', min: 1, max: _i32Max, section: '8.3'),
    height: o.reqInt('height', min: 1, max: _i32Max, section: '8.3'),
    content: content,
    fontFamily: o.reqString('font_family', section: '8.3'),
    genericFamily: generic,
    fontSize: o.reqInt('font_size', min: 1, max: _i32Max, section: '8.3'),
    color: _color(o, 'color', '8.3'),
    bold: o.reqBool('bold', section: '8.3'),
    italic: o.reqBool('italic', section: '8.3'),
    spans: spans,
    createdAt: o.optInt('created_at', min: 0, section: '5.5'),
  );
}

OnfTextSpan _parseSpan(JsonObj o, int codePoints, WarningSink? warn) {
  final start = o.reqInt('start', min: 0, section: '8.3.1');
  final end = o.reqInt('end', min: 1, section: '8.3.1');
  if (end <= start) {
    throw PageFormatException('8.3.1', 'span end $end is not above start');
  }
  if (end > codePoints) {
    throw PageFormatException(
      '8.3.1',
      'span end $end exceeds the $codePoints code points of content',
    );
  }
  final family = o.optString('font_family', section: '8.3.1');
  final generic = o.optString('generic_family', section: '8.3.1');
  if (family != null && generic == null) {
    throw PageFormatException(
      '8.3.1',
      'span has font_family but no generic_family',
    );
  }
  if (generic != null && !knownGenericFamilies.contains(generic)) {
    warn?.call('8.4.1', 'unknown generic_family "$generic", using sans-serif');
  }
  return OnfTextSpan(
    start: start,
    end: end,
    bold: o.optBool('bold', section: '8.3.1'),
    italic: o.optBool('italic', section: '8.3.1'),
    underline: o.optBool('underline', section: '8.3.1'),
    strikethrough: o.optBool('strikethrough', section: '8.3.1'),
    color: _optColor(o, 'color', '8.3.1'),
    fontSize: o.optInt('font_size', min: 1, max: _i32Max, section: '8.3.1'),
    fontFamily: family,
    genericFamily: generic,
  );
}

OnfAssetRef _parseAsset(JsonObj o, WarningSink? warn) {
  final hash = o.reqString('hash', section: '4.6.1');
  if (!_hashPattern.hasMatch(hash)) {
    throw PageFormatException(
      '4.6.1',
      'asset hash "$hash" is not 64 lowercase hex',
    );
  }
  final ext = o.reqString('extension', section: '9.3.2');
  if (!knownAssetExtensions.contains(ext)) {
    warn?.call('9.2.2', 'unsupported asset extension "$ext"');
  }
  // SPEC-AMBIGUITY: `crop` is only checked for the known image extensions;
  // for other extensions Section 9.3.2 does not say whether it applies.
  OnfCrop? crop;
  if (_imageExtensions.contains(ext) && o.has('crop')) {
    final c = o.reqObj('crop', section: '9.3.2');
    crop = OnfCrop(
      x: c.reqInt('x', min: 0, max: _i32Max, section: '9.3.2'),
      y: c.reqInt('y', min: 0, max: _i32Max, section: '9.3.2'),
      width: c.reqInt('width', min: 1, max: _i32Max, section: '9.3.2'),
      height: c.reqInt('height', min: 1, max: _i32Max, section: '9.3.2'),
    );
  }
  return OnfAssetRef(
    id: o.reqString('id', section: '9.3.2'),
    layer: _layer(o),
    hash: hash,
    extension: ext,
    x: o.reqInt('x', min: _i32Min, max: _i32Max, section: '9.3.2'),
    y: o.reqInt('y', min: _i32Min, max: _i32Max, section: '9.3.2'),
    width: o.reqInt('width', min: 1, max: _i32Max, section: '9.3.2'),
    height: o.reqInt('height', min: 1, max: _i32Max, section: '9.3.2'),
    crop: crop,
    pdfPage: ext == 'pdf'
        ? o.reqInt('pdf_page', min: 1, max: _i32Max, section: '9.3.2')
        : null,
    createdAt: o.optInt('created_at', min: 0, section: '5.5'),
  );
}

/// Builds the JSON map of a `meta.json` for [page].
Map<String, Object?> pageMetaToJson(OnfPage page) => {
  'width': page.width,
  'height': page.height,
  'background': _backgroundToJson(page.background),
  'text_objects': [for (final t in page.textObjects) _textToJson(t)],
  'assets': [for (final a in page.assets) _assetToJson(a)],
};

Map<String, Object?> _backgroundToJson(OnfBackground b) => {
  'type': b.type,
  'color': b.color.toHex(),
  if (b.foregroundColor != null) 'foreground_color': b.foregroundColor!.toHex(),
  if (b.spacing != null) 'spacing': b.spacing,
  if (b.topMargin != null) 'top_margin': b.topMargin,
  if (b.lineWidth != null) 'line_width': b.lineWidth,
};

Map<String, Object?> _textToJson(OnfTextObject t) => {
  'id': t.id,
  'layer': t.layer,
  'x': t.x,
  'y': t.y,
  'width': t.width,
  'height': t.height,
  'content': t.content,
  'font_family': t.fontFamily,
  'generic_family': t.genericFamily,
  'font_size': t.fontSize,
  'color': t.color.toHex(),
  'bold': t.bold,
  'italic': t.italic,
  if (t.spans != null) 'spans': [for (final s in t.spans!) _spanToJson(s)],
  if (t.createdAt != null) 'created_at': t.createdAt,
};

Map<String, Object?> _spanToJson(OnfTextSpan s) => {
  'start': s.start,
  'end': s.end,
  if (s.bold != null) 'bold': s.bold,
  if (s.italic != null) 'italic': s.italic,
  if (s.underline != null) 'underline': s.underline,
  if (s.strikethrough != null) 'strikethrough': s.strikethrough,
  if (s.color != null) 'color': s.color!.toHex(),
  if (s.fontSize != null) 'font_size': s.fontSize,
  if (s.fontFamily != null) 'font_family': s.fontFamily,
  if (s.genericFamily != null) 'generic_family': s.genericFamily,
};

Map<String, Object?> _assetToJson(OnfAssetRef a) => {
  'id': a.id,
  'layer': a.layer,
  'hash': a.hash,
  'extension': a.extension,
  'x': a.x,
  'y': a.y,
  'width': a.width,
  'height': a.height,
  if (a.crop != null)
    'crop': {
      'x': a.crop!.x,
      'y': a.crop!.y,
      'width': a.crop!.width,
      'height': a.crop!.height,
    },
  if (a.pdfPage != null) 'pdf_page': a.pdfPage,
  if (a.createdAt != null) 'created_at': a.createdAt,
};
