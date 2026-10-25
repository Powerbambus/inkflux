// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Reading ONF files (spec Sections 4 to 12).
library;

import 'dart:typed_data';

import 'container.dart';
import 'issues.dart';
import 'json_util.dart';
import 'model.dart';
import 'page_meta.dart';
import 'sha256.dart';
import 'strokes_codec.dart';

/// Thrown when the file's MAJOR version is higher than this reader implements
/// and the caller has not confirmed opening it (Section 10.3).
class OnfVersionMismatch extends OnfFormatException {
  OnfVersionMismatch(this.fileVersion)
    : super(
        OnfIssue(
          severity: OnfSeverity.error,
          section: '10.3',
          message:
              'file was written with ONF $fileVersion, which is newer than '
              'the supported ${OnfDocument.supportedVersion}',
        ),
      );

  final String fileVersion;
}

/// Options for [readOnf].
class OnfReadOptions {
  const OnfReadOptions({
    this.limits = const OnfLimits(),
    this.confirmedNewerMajor = false,
    this.verifyAssetHashes = true,
  });

  final OnfLimits limits;

  /// The user (or operator) confirmed opening a file with a higher MAJOR
  /// version (Section 10.3).
  final bool confirmedNewerMajor;

  /// Check the SHA-256 of referenced assets against their file name
  /// (Section 9.2.1).
  final bool verifyAssetHashes;
}

/// One page position of the manifest, readable or not (Section 12.3.1).
///
/// Exactly one of [page] and [error] is set. For an unreadable page the raw
/// bytes of its two parts are kept, so that a writer can put them back
/// unchanged.
class OnfPageSlot {
  const OnfPageSlot({
    required this.id,
    this.page,
    this.error,
    this.rawMeta,
    this.rawStrokes,
  });

  /// Page directory name, for example `p00001`.
  final String id;
  final OnfPage? page;
  final OnfIssue? error;
  final Uint8List? rawMeta;
  final Uint8List? rawStrokes;
}

/// Outcome of [readOnf]. A file-level error is thrown instead.
class OnfReadResult {
  OnfReadResult(
    this.document,
    List<OnfIssue> issues, [
    List<OnfPageSlot> slots = const [],
  ]) : issues = List.unmodifiable(issues),
       slots = List.unmodifiable(slots);

  /// Readable pages only; pages with a page-level error are left out.
  final OnfDocument document;

  /// All pages of the manifest in display order, including unreadable ones.
  final List<OnfPageSlot> slots;
  final List<OnfIssue> issues;

  List<OnfIssue> get errors => issues.where((i) => i.isError).toList();
  List<OnfIssue> get warnings => issues.where((i) => !i.isError).toList();

  /// Ids (`p00001`) of the pages that could not be read.
  List<String> get unreadablePageIds => [
    for (final i in issues)
      if (i.isError && i.scope == OnfScope.page) i.pageId!,
  ];

  bool get hasPageErrors => unreadablePageIds.isNotEmpty;
}

/// What a library view needs from a note without reading its pages.
class OnfSummary {
  const OnfSummary({
    required this.title,
    required this.pageCount,
    required this.createdAt,
    required this.modifiedAt,
    this.thumbnail,
  });

  final String title;
  final int pageCount;
  final DateTime createdAt;
  final DateTime modifiedAt;

  /// The bytes of `thumbnail.png` if the file has one and it starts like a
  /// PNG image; the caller decodes it as untrusted input (Section 12.4.2).
  final Uint8List? thumbnail;
}

/// Reads the manifest and the thumbnail of an ONF file, not its pages.
///
/// Throws [OnfFormatException] for a damaged container or manifest
/// (Section 12.3.1, file-level errors). A page that would be unreadable is
/// not detected here. A newer MAJOR version is not an error here: the summary
/// of the fields this version knows is returned, and opening the note asks
/// for confirmation.
OnfSummary readOnfSummary(
  Uint8List bytes, {
  OnfLimits limits = const OnfLimits(),
}) {
  final container = OnfContainer.open(bytes, limits: limits);
  if (!container.hasFile('manifest.json')) {
    throw OnfFormatException.file('6.1', 'manifest.json is missing');
  }
  final manifest = _readManifest(container.read('manifest.json'));
  Uint8List? thumbnail;
  if (container.hasFile('thumbnail.png')) {
    final t = container.read('thumbnail.png');
    const png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    if (t.length >= 8 &&
        List.generate(8, (i) => t[i] == png[i]).every((b) => b)) {
      thumbnail = t;
    }
  }
  return OnfSummary(
    title: manifest.title,
    pageCount: manifest.pages.length,
    createdAt: manifest.createdAt,
    modifiedAt: manifest.modifiedAt,
    thumbnail: thumbnail,
  );
}

final _pageIdPattern = RegExp(r'^p[0-9]{5}$');
final _versionPattern = RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+$');
final _timePattern = RegExp(
  r'^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}\.[0-9]{3}Z$',
);

/// Reads an ONF file.
///
/// Throws [OnfFormatException] for file-level errors and [OnfVersionMismatch]
/// for an unconfirmed newer MAJOR version. Page-level errors and warnings are
/// reported in [OnfReadResult.issues].
OnfReadResult readOnf(
  Uint8List bytes, {
  OnfReadOptions options = const OnfReadOptions(),
}) {
  final container = OnfContainer.open(bytes, limits: options.limits);
  final issues = <OnfIssue>[];

  if (!container.hasFile('manifest.json')) {
    throw OnfFormatException.file('6.1', 'manifest.json is missing');
  }
  final manifest = _readManifest(container.read('manifest.json'));
  _checkVersion(manifest.version, options, issues);

  if (!container.directoryNames.contains('assets/')) {
    // SPEC-AMBIGUITY: Section 4.2 requires an explicit `assets/` entry but
    // Section 12.3.1 assigns no error scope to its absence.
    issues.add(
      const OnfIssue(
        severity: OnfSeverity.warning,
        section: '4.2',
        message: 'assets/ directory entry is missing',
      ),
    );
  }

  for (final p in manifest.pages) {
    if (!container.hasDirectory('pages/${p.id}/')) {
      throw OnfFormatException.file(
        '6.1.2',
        'page directory pages/${p.id}/ is missing',
      );
    }
  }

  final pages = <OnfPage>[];
  final slots = <OnfPageSlot>[];
  final assetPaths = <String>{};
  for (final entry in manifest.pages) {
    final id = entry.id;
    void warn(String section, String message) => issues.add(
      OnfIssue(
        severity: OnfSeverity.warning,
        section: section,
        message: message,
        scope: OnfScope.page,
        pageId: id,
      ),
    );
    try {
      final page = _readPage(container, id, warn);
      pages.add(page);
      slots.add(OnfPageSlot(id: id, page: page));
      for (final a in page.assets) {
        assetPaths.add(a.assetPath);
      }
    } on PageFormatException catch (e) {
      final issue = OnfIssue(
        severity: OnfSeverity.error,
        section: e.section,
        message: e.message,
        scope: OnfScope.page,
        pageId: id,
      );
      issues.add(issue);
      final meta = 'pages/$id/meta.json';
      final strokes = 'pages/$id/strokes.bin';
      slots.add(
        OnfPageSlot(
          id: id,
          error: issue,
          rawMeta: container.hasFile(meta) ? container.read(meta) : null,
          rawStrokes: container.hasFile(strokes)
              ? container.read(strokes)
              : null,
        ),
      );
    }
  }

  final assets = <String, Uint8List>{};
  for (final name in container.entryNames) {
    if (name.startsWith('assets/')) assets[name] = container.read(name);
  }
  _checkAssets(pages, assets, assetPaths, options, issues);

  Uint8List? thumbnail;
  if (container.hasFile('thumbnail.png')) {
    thumbnail = container.read('thumbnail.png');
    const png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    if (thumbnail.length < 8 ||
        !List.generate(8, (i) => thumbnail![i] == png[i]).every((b) => b)) {
      issues.add(
        const OnfIssue(
          severity: OnfSeverity.warning,
          section: '4.3',
          message: 'thumbnail.png is not a PNG image',
        ),
      );
    }
  }

  return OnfReadResult(
    OnfDocument(
      onfVersion: manifest.version,
      title: manifest.title,
      createdAt: manifest.createdAt,
      modifiedAt: manifest.modifiedAt,
      generator: manifest.generator,
      pages: pages,
      assets: assets,
      thumbnail: thumbnail,
    ),
    issues,
    slots,
  );
}

void _checkVersion(
  String version,
  OnfReadOptions options,
  List<OnfIssue> issues,
) {
  final parts = version.split('.').map(int.parse).toList();
  final supported = OnfDocument.supportedVersion
      .split('.')
      .map(int.parse)
      .toList();
  if (parts[0] > supported[0]) {
    if (!options.confirmedNewerMajor) throw OnfVersionMismatch(version);
    issues.add(
      OnfIssue(
        severity: OnfSeverity.warning,
        section: '10.3',
        message: 'opened ONF $version on user confirmation',
      ),
    );
  } else if (parts[0] == 0 && version != OnfDocument.supportedVersion) {
    // SPEC-AMBIGUITY: Section 10.2 allows MAJOR 0 files to be unreadable by
    // other 0.x.y readers but defines no signal; a warning is used.
    issues.add(
      OnfIssue(
        severity: OnfSeverity.warning,
        section: '10.2',
        message:
            'pre-release version $version differs from '
            '${OnfDocument.supportedVersion}; reading may be incorrect',
      ),
    );
  }
}

class _Manifest {
  _Manifest(
    this.version,
    this.title,
    this.createdAt,
    this.modifiedAt,
    this.generator,
    this.pages,
  );

  final String version;
  final String title;
  final DateTime createdAt;
  final DateTime modifiedAt;
  final String? generator;

  /// Sorted by `order`.
  final List<({String id, int order})> pages;
}

/// SPEC-AMBIGUITY: Section 6.1.2 says "valid ISO 8601 UTC datetime"; only
/// the exact form `YYYY-MM-DDThh:mm:ss.mmmZ` of a real calendar date and time
/// is accepted (so no leap second `:60`).
DateTime parseOnfTime(String s, String field) {
  if (!_timePattern.hasMatch(s)) {
    throw PageFormatException(
      '6.1.2',
      '"$field" is not an ISO 8601 UTC time with milliseconds',
    );
  }
  final dt = DateTime.tryParse(s);
  if (dt == null || dt.toUtc().toIso8601String() != s) {
    throw PageFormatException('6.1.2', '"$field" is not a valid date and time');
  }
  return dt.toUtc();
}

_Manifest _readManifest(Uint8List bytes) {
  try {
    final o = JsonObj.of(decodeJsonFile(bytes), 'manifest.json');
    final version = o.reqString('onf_version', section: '6.1.2');
    if (!_versionPattern.hasMatch(version)) {
      throw PageFormatException(
        '10.1',
        'onf_version "$version" is not MAJOR.MINOR.PATCH',
      );
    }
    final rawPages = o.reqList('pages', section: '6.1.2');
    if (rawPages.isEmpty || rawPages.length > 99999) {
      throw PageFormatException('6.1.2', 'pages must hold 1 to 99999 entries');
    }
    final pages = <({String id, int order})>[];
    final ids = <String>{};
    final orders = <int>{};
    for (final raw in rawPages) {
      final p = JsonObj.of(raw, 'manifest.json pages[]');
      final id = p.reqString('id', section: '6.1.2');
      if (!_pageIdPattern.hasMatch(id)) {
        throw PageFormatException(
          '4.6.1',
          'page id "$id" does not match ^p[0-9]{5}\$',
        );
      }
      final order = p.reqInt('order', section: '6.1.2');
      if (!ids.add(id) || !orders.add(order)) {
        throw PageFormatException('6.1.2', 'duplicate page id or order');
      }
      pages.add((id: id, order: order));
    }
    final n = pages.length;
    for (var i = 1; i <= n; i++) {
      final id = 'p${i.toString().padLeft(5, '0')}';
      if (!ids.contains(id) || !orders.contains(i)) {
        throw PageFormatException(
          '6.1.2',
          'page ids and orders must be exactly 1 to $n without gaps',
        );
      }
    }
    pages.sort((a, b) => a.order.compareTo(b.order));
    return _Manifest(
      version,
      o.reqString('title', section: '6.1.2'),
      parseOnfTime(o.reqString('created_at', section: '6.1.2'), 'created_at'),
      parseOnfTime(o.reqString('modified_at', section: '6.1.2'), 'modified_at'),
      o.optString('generator', section: '6.1.2'),
      pages,
    );
  } on PageFormatException catch (e) {
    throw OnfFormatException.file(e.section, 'manifest.json: ${e.message}');
  }
}

OnfPage _readPage(OnfContainer c, String id, WarningSink warn) {
  final metaName = 'pages/$id/meta.json';
  final strokesName = 'pages/$id/strokes.bin';
  if (!c.hasFile(metaName)) {
    throw PageFormatException('12.3.1', 'meta.json is missing');
  }
  if (!c.hasFile(strokesName)) {
    throw PageFormatException('12.3.1', 'strokes.bin is missing');
  }
  final meta = parsePageMeta(
    decodeJsonFile(c.read(metaName), isPageMeta: true),
    warn: warn,
  );
  final ink = decodeStrokes(c.read(strokesName), warn: warn);
  return OnfPage(
    width: meta.width,
    height: meta.height,
    background: meta.background,
    textObjects: meta.textObjects,
    assets: meta.assets,
    ink: ink,
  );
}

void _checkAssets(
  List<OnfPage> pages,
  Map<String, Uint8List> assets,
  Set<String> referenced,
  OnfReadOptions options,
  List<OnfIssue> issues,
) {
  void warn(String section, String message) => issues.add(
    OnfIssue(severity: OnfSeverity.warning, section: section, message: message),
  );
  final verified = <String>{};
  for (final page in pages) {
    for (final a in page.assets) {
      if (!knownAssetExtensions.contains(a.extension)) continue;
      final bytes = assets[a.assetPath];
      if (bytes == null) {
        warn('9.3.2', 'asset ${a.hash} is missing from the archive');
      } else if (options.verifyAssetHashes && verified.add(a.assetPath)) {
        if (sha256Hex(bytes) != a.hash) {
          warn('9.2.1', 'content of ${a.assetPath} does not match its hash');
        }
      }
    }
  }
}
