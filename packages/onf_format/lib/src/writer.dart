// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Writing ONF files (spec Sections 4, 6, 7, 11.5).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'container.dart';
import 'issues.dart';
import 'json_util.dart';
import 'model.dart';
import 'page_meta.dart';
import 'reader.dart' show OnfReadOptions, parseOnfTime, readOnf;
import 'sha256.dart';
import 'strokes_codec.dart';

/// Serialises [doc] to the bytes of an ONF file.
///
/// The document is validated first; the generated JSON and binary parts are
/// additionally parsed back with the reader's own rules. Throws
/// [OnfFormatException] with the first violation found.
///
/// The file always declares [OnfDocument.supportedVersion], because that is
/// the layout written. Pages are numbered `p00001` upwards in display order.
Uint8List writeOnf(OnfDocument doc) {
  final issues = validateDocument(doc);
  if (issues.any((i) => i.isError)) {
    throw OnfFormatException(issues.firstWhere((i) => i.isError));
  }
  final n = doc.pages.length;
  final archive = Archive();
  final modified = doc.modifiedAt.millisecondsSinceEpoch ~/ 1000;

  void add(String name, List<int> data, {required bool deflate}) {
    final f = ArchiveFile.bytes(name, data)
      ..compression = deflate ? CompressionType.deflate : CompressionType.none
      ..lastModTime = modified;
    archive.add(f);
  }

  final manifest = <String, Object?>{
    'onf_version': OnfDocument.supportedVersion,
    if (doc.generator != null) 'generator': doc.generator,
    'title': doc.title,
    'created_at': doc.createdAt.toUtc().toIso8601String(),
    'modified_at': doc.modifiedAt.toUtc().toIso8601String(),
    'pages': [
      for (var i = 1; i <= n; i++) {'id': _pageId(i), 'order': i},
    ],
  };
  add('manifest.json', _json(manifest), deflate: true);

  for (var i = 0; i < n; i++) {
    final dir = 'pages/${_pageId(i + 1)}';
    final page = doc.pages[i];
    final metaBytes = _json(pageMetaToJson(page));
    final strokeBytes = encodeStrokes(page.ink);
    add('$dir/meta.json', metaBytes, deflate: true);
    add('$dir/strokes.bin', strokeBytes, deflate: false);
  }

  final dirEntry = ArchiveFile.directory('assets/')..lastModTime = modified;
  archive.add(dirEntry);
  final names = doc.assets.keys.toList()..sort();
  for (final name in names) {
    add(name, doc.assets[name]!, deflate: false);
  }
  if (doc.thumbnail != null) {
    add('thumbnail.png', doc.thumbnail!, deflate: false);
  }

  final bytes = Uint8List.fromList(
    ZipEncoder().encode(archive, modified: doc.modifiedAt.toUtc()),
  );
  // Parse the result back with the reader's rules (file-level errors throw).
  final check = readOnf(
    bytes,
    options: const OnfReadOptions(verifyAssetHashes: false),
  );
  final bad = check.issues.where((i) => i.isError);
  if (bad.isNotEmpty) throw OnfFormatException(bad.first);
  return bytes;
}

/// Rewrites parts of an existing ONF file and copies everything else as it
/// is.
///
/// This is how an editor saves a note without losing what it does not
/// understand: unknown entries, unknown JSON keys, pages that were not
/// touched, assets and directory entries stay byte for byte (a copy of the
/// decompressed content with the same compression method and time stamp).
///
/// - [replacements] maps entry names (for example
///   `pages/p00001/strokes.bin`) to their new content. Each name must exist
///   in [original].
/// - `manifest.json` is changed only in `modified_at`, which becomes
///   [modifiedAt]; all other keys are kept.
/// - [additions] maps new entry names (asset files) to their content; a name
///   that is already in [original] is left as it is (assets are named by
///   their hash, so the content is the same). They are stored without
///   compression (Section 4.5).
/// - [removals] names entries to leave out.
/// - [dropThumbnail] removes `thumbnail.png`: after an edit it would show the
///   old content, and the thumbnail is optional (Section 4.3).
/// - [thumbnail] (a PNG) replaces `thumbnail.png`, or adds it.
///
/// The result is read back with the reader's rules. Throws
/// [OnfFormatException] if [original] is not a readable container, or if the
/// result has a file-level error or a page-level error (a replacement that is
/// not a valid `strokes.bin`). [original] is never modified.
Uint8List patchOnf(
  Uint8List original, {
  required DateTime modifiedAt,
  Map<String, Uint8List> replacements = const {},
  Map<String, Uint8List> additions = const {},
  Set<String> removals = const {},
  bool dropThumbnail = false,
  Uint8List? thumbnail,
}) {
  // The format has millisecond precision (Section 6.1.2); a clock may give
  // microseconds.
  modifiedAt = DateTime.fromMillisecondsSinceEpoch(
    modifiedAt.millisecondsSinceEpoch,
    isUtc: true,
  );
  // The container rules of Section 4 apply to the input.
  final container = OnfContainer.open(original);
  for (final name in replacements.keys) {
    if (!container.hasFile(name)) {
      throw ArgumentError.value(name, 'replacements', 'not in the archive');
    }
  }
  final source = ZipDecoder().decodeBytes(original);
  final archive = Archive();
  final time = modifiedAt.toUtc().millisecondsSinceEpoch ~/ 1000;
  for (final entry in source) {
    if (!entry.isFile) {
      archive.add(
        ArchiveFile.directory(entry.name)..lastModTime = entry.lastModTime,
      );
      continue;
    }
    if ((dropThumbnail || thumbnail != null) && entry.name == 'thumbnail.png') {
      continue;
    }
    if (removals.contains(entry.name)) continue;
    final List<int> content;
    if (entry.name == 'manifest.json') {
      content = _patchManifest(container.read(entry.name), modifiedAt);
    } else if (replacements.containsKey(entry.name)) {
      content = replacements[entry.name]!;
    } else {
      content = container.read(entry.name);
    }
    archive.add(
      ArchiveFile.bytes(entry.name, content)
        // A writer stores strokes.bin without compression and deflates the
        // JSON files (Section 11.5); a replaced strokes.bin follows that
        // whatever the old entry was. Everything else keeps its method.
        ..compression = replacements.containsKey(entry.name)
            ? (entry.name.endsWith('/strokes.bin')
                  ? CompressionType.none
                  : CompressionType.deflate)
            : entry.name == 'manifest.json'
            ? CompressionType.deflate
            : entry.compression == CompressionType.none
            ? CompressionType.none
            : CompressionType.deflate
        ..lastModTime =
            entry.name == 'manifest.json' ||
                replacements.containsKey(entry.name)
            ? time
            : entry.lastModTime,
    );
  }
  final present = {for (final e in source) e.name};
  for (final e in additions.entries) {
    if (present.contains(e.key)) continue;
    archive.add(
      ArchiveFile.bytes(e.key, e.value)
        ..compression = CompressionType.none
        ..lastModTime = time,
    );
  }
  if (thumbnail != null) {
    archive.add(
      ArchiveFile.bytes('thumbnail.png', thumbnail)
        ..compression = CompressionType.none
        ..lastModTime = time,
    );
  }
  final bytes = Uint8List.fromList(
    ZipEncoder().encode(archive, modified: modifiedAt.toUtc()),
  );
  final check = readOnf(
    bytes,
    options: const OnfReadOptions(
      verifyAssetHashes: false,
      confirmedNewerMajor: true,
    ),
  );
  // Pages that were not touched may have been unreadable before; that is not
  // this function's doing and their data is copied as it was. Everything the
  // patch wrote must be valid.
  final touched = {
    for (final name in replacements.keys)
      if (RegExp(r'^pages/(p[0-9]{5})/').firstMatch(name) case final m?)
        m.group(1),
  };
  final bad = check.issues.where(
    (i) =>
        i.isError && (i.scope == OnfScope.file || touched.contains(i.pageId)),
  );
  if (bad.isNotEmpty) throw OnfFormatException(bad.first);
  return bytes;
}

Uint8List _patchManifest(Uint8List manifest, DateTime modifiedAt) {
  final decoded = jsonDecode(utf8.decode(manifest)) as Map<String, Object?>;
  decoded['modified_at'] = modifiedAt.toUtc().toIso8601String();
  return _json(decoded);
}

String _pageId(int index) => 'p${index.toString().padLeft(5, '0')}';

Uint8List _json(Object? value) =>
    Uint8List.fromList(utf8.encode(jsonEncode(value)));

OnfIssue _err(String section, String message, {int? page}) => OnfIssue(
  severity: OnfSeverity.error,
  section: section,
  message: message,
  scope: page == null ? OnfScope.file : OnfScope.page,
  pageId: page == null ? null : _pageId(page + 1),
);

/// Checks every rule a Conforming Writer must satisfy (Section 11.5) that
/// the model can violate. Returns the issues found; errors prevent writing.
List<OnfIssue> validateDocument(OnfDocument doc) {
  final issues = <OnfIssue>[];
  if (doc.pages.isEmpty || doc.pages.length > 99999) {
    issues.add(_err('6.1.2', 'a document needs 1 to 99999 pages'));
    return issues;
  }
  _checkString(issues, 'title', doc.title, '6.1.2');
  if (doc.generator != null) {
    _checkString(issues, 'generator', doc.generator!, '6.1.2');
  }
  try {
    parseOnfTime(doc.createdAt.toUtc().toIso8601String(), 'created_at');
    parseOnfTime(doc.modifiedAt.toUtc().toIso8601String(), 'modified_at');
  } on PageFormatException catch (e) {
    issues.add(_err(e.section, e.message));
  }

  final referenced = <String>{};
  for (var i = 0; i < doc.pages.length; i++) {
    _validatePage(issues, doc, doc.pages[i], i, referenced);
    if (issues.any((x) => x.isError)) return issues;
  }
  for (final name in doc.assets.keys) {
    final m = RegExp(r'^assets/([0-9a-f]{64})\.(webp|png|jpg|pdf)$')
        .firstMatch(name);
    if (m == null) {
      issues.add(
        _err('9.2.1', 'asset path "$name" is not assets/<sha256>.<ext>'),
      );
    } else if (sha256Hex(doc.assets[name]!) != m.group(1)) {
      issues.add(_err('9.2.1', 'asset "$name" is not named by its SHA-256'));
    }
  }
  if (doc.thumbnail != null && doc.thumbnail!.isEmpty) {
    issues.add(_err('4.3', 'thumbnail.png is empty'));
  }
  return issues;
}

void _checkString(
  List<OnfIssue> issues,
  String field,
  String s,
  String section, {
  int? page,
  int max = 65535,
}) {
  try {
    checkJsonString(s, max);
  } on PageFormatException catch (e) {
    issues.add(_err(e.section, '$field: ${e.message}', page: page));
  }
}

void _validatePage(
  List<OnfIssue> issues,
  OnfDocument doc,
  OnfPage page,
  int index,
  Set<String> referenced,
) {
  void err(String section, String message) =>
      issues.add(_err(section, message, page: index));

  final bg = page.background;
  if (!knownBackgroundTypes.contains(bg.type)) {
    err('6.3.1', 'unknown background type "${bg.type}"');
  } else if (bg.type != 'blank' &&
      (bg.foregroundColor == null || bg.spacing == null)) {
    err('6.3.1', 'background "${bg.type}" needs foreground_color and spacing');
  }

  for (final t in page.textObjects) {
    if (!knownGenericFamilies.contains(t.genericFamily)) {
      err('8.4.1', 'text object ${t.id}: generic_family "${t.genericFamily}"');
    }
    _checkString(
      issues,
      'text content',
      t.content,
      '8.3',
      page: index,
      max: 1048576,
    );
    _checkString(issues, 'font_family', t.fontFamily, '8.3', page: index);
    for (final s in t.spans ?? const <OnfTextSpan>[]) {
      if (s.genericFamily != null &&
          !knownGenericFamilies.contains(s.genericFamily)) {
        err('8.4.1', 'text object ${t.id}: span generic_family');
      }
    }
  }
  for (final a in page.assets) {
    if (!knownAssetExtensions.contains(a.extension)) {
      err('9.2.2', 'asset ${a.id}: extension "${a.extension}" is not allowed');
    } else if (!doc.assets.containsKey(a.assetPath)) {
      err('9.5', 'asset ${a.id}: ${a.assetPath} is not embedded');
    }
    if (a.extension == 'pdf' && (a.crop != null)) {
      err('9.3.2', 'asset ${a.id}: crop must not be written for pdf');
    }
    if (a.extension != 'pdf' && a.pdfPage != null) {
      err('9.3.2', 'asset ${a.id}: pdf_page must not be written for images');
    }
  }

  final ids = <int>{};
  for (final item in page.ink) {
    if (item.strokeId < 0 || item.strokeId > 0xFFFFFFFF) {
      err('7.4.1', 'stroke_id ${item.strokeId} is not a u32');
    }
    if (!ids.add(item.strokeId)) {
      err('7.4.1', 'duplicate stroke_id ${item.strokeId}');
    }
    if (item.toolType < 0 || item.toolType > OnfTool.highlighter) {
      err('7.4.2', 'tool type ${item.toolType} must not be written');
    }
    if (item.baseWidth < 1 || item.baseWidth > 0xFFFF) {
      err('7.4.1', 'base_width ${item.baseWidth} is outside 1 to 65535');
    }
    if (item.layer < 1 || item.layer > 0xFFFF) {
      err('5.6', 'layer ${item.layer} is outside 1 to 65535');
    }
    if (item.createdAt != null && (item.createdAt! < 0)) {
      err('5.5', 'created_at must not be negative');
    }
    switch (item) {
      case OnfStroke():
        _validateStroke(item, err);
      case OnfShape():
        _validateShape(item.geometry, err);
    }
    if (issues.any((x) => x.isError)) return;
  }
}

void _validateStroke(OnfStroke s, void Function(String, String) err) {
  if (s.samples.isEmpty) err('7.4.1', 'stroke ${s.strokeId} has no samples');
  var lastTime = 0;
  for (final sm in s.samples) {
    if (s.noTimestamp != (sm.timestamp == null)) {
      err('7.5.1', 'stroke ${s.strokeId}: timestamps must match NO_TIMESTAMP');
      return;
    }
    if (s.hasTilt != (sm.tiltX != null && sm.tiltY != null) ||
        s.hasAzimuth != (sm.azimuth != null)) {
      err('7.5.1', 'stroke ${s.strokeId}: tilt/azimuth must match the flags');
      return;
    }
    if (sm.timestamp != null) {
      if (sm.timestamp! < lastTime) {
        err('5.3', 'stroke ${s.strokeId}: timestamps decrease');
        return;
      }
      lastTime = sm.timestamp!;
    }
    if (s.noPressure && sm.pressure != 255) {
      err('7.5.4', 'stroke ${s.strokeId}: NO_PRESSURE needs pressure 255');
      return;
    }
  }
}

void _validateShape(OnfShapeGeometry g, void Function(String, String) err) {
  const lo = -2147483648, hi = 2147483647;
  final coords = switch (g) {
    OnfEllipse() => [g.cx, g.cy, g.rx, g.ry],
    OnfRectangle() => [g.cx, g.cy, g.width, g.height],
    OnfLine() => [g.x1, g.y1, g.x2, g.y2],
    OnfTriangle() => [g.x1, g.y1, g.x2, g.y2, g.x3, g.y3],
  };
  if (coords.any((v) => v < lo || v > hi)) {
    err('7.9.4', 'shape value is not an i32');
  }
  switch (g) {
    case OnfEllipse():
      if (g.rx <= 0 || g.ry <= 0) {
        err('7.9.4', 'ellipse semi-axes must be > 0');
      }
      if (g.rotation < 0 || g.rotation > 35999) {
        err('7.9.6', 'rotation out of range');
      }
    case OnfRectangle():
      if (g.width <= 0 || g.height <= 0) {
        err('7.9.4', 'rectangle extents must be > 0');
      }
      if (g.rotation < 0 || g.rotation > 35999) {
        err('7.9.6', 'rotation out of range');
      }
    case OnfLine() || OnfTriangle():
      break;
  }
}
