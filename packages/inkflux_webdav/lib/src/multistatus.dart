// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Reading the `207 Multi-Status` answer of a PROPFIND request.
library;

import 'dart:io';

import 'package:xml/xml.dart';

/// One `<response>` of a multi-status answer.
final class DavResource {
  const DavResource({
    required this.segments,
    required this.isCollection,
    required this.size,
    required this.modified,
    required this.etag,
  });

  /// The decoded, non-empty path segments of the `href` (including the
  /// context path of the server).
  final List<String> segments;
  final bool isCollection;
  final int size;
  final DateTime? modified;

  /// Normalized by [normalizeEtag]; null if the server sent none.
  final String? etag;
}

/// Parses [body]. Only properties reported with status 200 are used (servers
/// list missing ones, such as the size of a folder, with status 404).
/// Throws [FormatException] if [body] is not a multi-status document.
List<DavResource> parseMultiStatus(String body) {
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(body);
  } on XmlException catch (e) {
    throw FormatException('not XML: ${e.message}');
  }
  final root = doc.rootElement;
  if (root.localName != 'multistatus') {
    throw const FormatException('not a multistatus document');
  }
  final result = <DavResource>[];
  for (final response in root.childElements.where(
    (e) => e.localName == 'response',
  )) {
    final href = _text(_child(response, 'href'));
    if (href == null) continue;
    String? etag;
    String? length;
    String? modified;
    var collection = false;
    for (final propstat in response.childElements.where(
      (e) => e.localName == 'propstat',
    )) {
      final status = _text(_child(propstat, 'status')) ?? '';
      if (!RegExp(r'\s200(\s|$)').hasMatch(status)) continue;
      final prop = _child(propstat, 'prop');
      if (prop == null) continue;
      etag = _text(_child(prop, 'getetag')) ?? etag;
      length = _text(_child(prop, 'getcontentlength')) ?? length;
      modified = _text(_child(prop, 'getlastmodified')) ?? modified;
      final type = _child(prop, 'resourcetype');
      if (type != null &&
          type.childElements.any((e) => e.localName == 'collection')) {
        collection = true;
      }
    }
    result.add(
      DavResource(
        segments: [
          for (final s in Uri.parse(href).pathSegments)
            if (s.isNotEmpty) s,
        ],
        isCollection: collection,
        size: collection ? 0 : int.tryParse(length ?? '') ?? 0,
        modified: _date(modified),
        etag: etag == null ? null : normalizeEtag(etag),
      ),
    );
  }
  return result;
}

XmlElement? _child(XmlElement parent, String localName) {
  for (final e in parent.childElements) {
    if (e.localName == localName) return e;
  }
  return null;
}

String? _text(XmlElement? e) {
  final t = e?.innerText.trim();
  return t == null || t.isEmpty ? null : t;
}

DateTime? _date(String? text) {
  if (text == null) return null;
  try {
    return HttpDate.parse(text).toUtc();
  } on Object {
    return null;
  }
}

/// The token for an ETag header or property: without quotes, without the weak
/// marker, and without the `-gzip` that Nextcloud's web server appends to the
/// ETag of a compressed answer (the same file has no suffix in the PROPFIND
/// answer, so tokens would never match).
String normalizeEtag(String raw) {
  var e = raw.trim();
  if (e.startsWith('W/')) e = e.substring(2);
  if (e.length >= 2 && e.startsWith('"') && e.endsWith('"')) {
    e = e.substring(1, e.length - 1);
  }
  if (e.endsWith('-gzip')) e = e.substring(0, e.length - '-gzip'.length);
  return e;
}
