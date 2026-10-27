// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Changing which pages a file has and in which order, without touching what
/// else is in it.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'container.dart';
import 'issues.dart';
import 'reader.dart';

/// One page of the new file.
final class PageSource {
  /// A page of the original file, found by its directory name (`p00003`). All
  /// entries of its directory are copied, including ones this library does
  /// not know. The same page may be used more than once (a duplicate).
  /// [strokes] replaces its `strokes.bin`, [meta] its `meta.json`.
  const PageSource.existing(String this.id, {this.strokes, this.meta});

  /// A page that the original file does not have: its `meta.json` content and
  /// its `strokes.bin`.
  PageSource.created({
    required Map<String, Object?> this.meta,
    required Uint8List this.strokes,
  }) : id = null;

  final String? id;
  final Map<String, Object?>? meta;
  final Uint8List? strokes;
}

final _pageEntry = RegExp(r'^pages/(p[0-9]{5})/(.+)$');

String _pageId(int n) => 'p${n.toString().padLeft(5, '0')}';

/// Writes a file with the pages [pages], in that order, numbered `p00001`
/// onwards and listed in the manifest in that order.
///
/// Everything that does not belong to a page is copied as it was: the JSON
/// keys of the manifest (only `pages` and `modified_at` change), unknown
/// archive entries, and the assets. The thumbnail is dropped (it shows the old
/// first page) unless a new [thumbnail] (a PNG) is given. An asset that only
/// pages which are no longer in the file used is dropped too: removed content must not stay in the file (Section 7.6). If
/// a removed page could not be read, its assets are kept, because it is not
/// known what it used.
///
/// The result is read back with the reader's rules. Throws
/// [OnfFormatException] for a file that is not a readable container, for a
/// source page that is not in the original, and if the result has a file-level
/// error or an error on a page that was written.
Uint8List restructureOnf(
  Uint8List original, {
  required DateTime modifiedAt,
  required List<PageSource> pages,
  Map<String, Uint8List> newAssets = const {},
  Set<String> removeAssets = const {},
  Uint8List? thumbnail,
}) {
  modifiedAt = DateTime.fromMillisecondsSinceEpoch(
    modifiedAt.millisecondsSinceEpoch,
    isUtc: true,
  );
  if (pages.isEmpty || pages.length > 99999) {
    throw ArgumentError.value(pages.length, 'pages', 'need 1 to 99999 pages');
  }
  final container = OnfContainer.open(original);
  final source = ZipDecoder().decodeBytes(original);
  final manifest = jsonDecode(
    utf8.decode(container.read('manifest.json')),
  ) as Map<String, Object?>;
  final originalIds = <String>{
    for (final p in (manifest['pages'] as List? ?? const []))
      if (p is Map && p['id'] is String) p['id'] as String,
  };
  for (final p in pages) {
    final id = p.id;
    if (id != null && !originalIds.contains(id)) {
      throw ArgumentError.value(id, 'pages', 'not a page of the file');
    }
  }
  final time = modifiedAt.millisecondsSinceEpoch ~/ 1000;
  final out = Archive();

  void add(String name, List<int> data, {required bool deflate}) {
    out.add(
      ArchiveFile.bytes(name, data)
        ..compression = deflate ? CompressionType.deflate : CompressionType.none
        ..lastModTime = time,
    );
  }

  final newManifest = Map<String, Object?>.of(manifest)
    ..['modified_at'] = modifiedAt.toIso8601String()
    ..['pages'] = [
      for (var i = 1; i <= pages.length; i++) {'id': _pageId(i), 'order': i},
    ];
  add('manifest.json', utf8.encode(jsonEncode(newManifest)), deflate: true);

  // The new pages' meta.json, to find which assets they use.
  final usedByNew = <Uint8List>[];
  final written = <String>{};
  for (var i = 0; i < pages.length; i++) {
    final page = pages[i];
    final dir = 'pages/${_pageId(i + 1)}';
    written.add(_pageId(i + 1));
    if (page.id == null) {
      final meta = Uint8List.fromList(utf8.encode(jsonEncode(page.meta)));
      add('$dir/meta.json', meta, deflate: true);
      add('$dir/strokes.bin', page.strokes!, deflate: false);
      usedByNew.add(meta);
      continue;
    }
    for (final entry in source) {
      final m = _pageEntry.firstMatch(entry.name);
      if (m == null || m.group(1) != page.id || !entry.isFile) continue;
      final rest = m.group(2)!;
      final replaced =
          (rest == 'strokes.bin' && page.strokes != null) ||
          (rest == 'meta.json' && page.meta != null);
      final content = !replaced
          ? container.read(entry.name)
          : rest == 'meta.json'
          ? Uint8List.fromList(utf8.encode(jsonEncode(page.meta)))
          : page.strokes!;
      if (rest == 'meta.json') usedByNew.add(content);
      out.add(
        ArchiveFile.bytes('$dir/$rest', content)
          ..compression = replaced
              ? (rest == 'strokes.bin'
                    ? CompressionType.none
                    : CompressionType.deflate)
              : entry.compression == CompressionType.none
              ? CompressionType.none
              : CompressionType.deflate
          ..lastModTime = replaced ? time : entry.lastModTime,
      );
    }
  }

  // Assets: which ones may go.
  final keep = _referencedAssets(usedByNew);
  final dropped = <String>{};
  var knowsAll = true;
  for (final id in originalIds) {
    final stillThere = pages.any((p) => p.id == id);
    if (stillThere) continue;
    final meta = _readMeta(container, 'pages/$id/meta.json');
    if (meta == null) {
      knowsAll = false;
      continue;
    }
    dropped.addAll(_referencedAssets([meta]) ?? const <String>{});
  }
  final canJudge = keep != null && knowsAll;

  for (final entry in source) {
    final name = entry.name;
    if (name == 'manifest.json' || name == 'thumbnail.png') continue;
    if (_pageEntry.hasMatch(name) || name.startsWith('pages/')) {
      // Page directories were handled above; a directory entry of a page is
      // recreated by the archive writer where needed.
      if (!entry.isFile && name == 'pages/') {
        out.add(ArchiveFile.directory(name)..lastModTime = entry.lastModTime);
      }
      continue;
    }
    if (!entry.isFile) {
      out.add(ArchiveFile.directory(name)..lastModTime = entry.lastModTime);
      continue;
    }
    if (canJudge && dropped.contains(name) && !keep.contains(name)) continue;
    if (canJudge && removeAssets.contains(name) && !keep.contains(name)) {
      continue;
    }
    out.add(
      ArchiveFile.bytes(name, container.read(name))
        ..compression = entry.compression == CompressionType.none
            ? CompressionType.none
            : CompressionType.deflate
        ..lastModTime = entry.lastModTime,
    );
  }

  final present = {for (final e in source) e.name};
  for (final e in newAssets.entries) {
    if (present.contains(e.key)) continue;
    out.add(
      ArchiveFile.bytes(e.key, e.value)
        ..compression = CompressionType.none
        ..lastModTime = time,
    );
  }
  if (thumbnail != null) add('thumbnail.png', thumbnail, deflate: false);
  final bytes = Uint8List.fromList(
    ZipEncoder().encode(out, modified: modifiedAt),
  );
  final check = readOnf(
    bytes,
    options: const OnfReadOptions(
      verifyAssetHashes: false,
      confirmedNewerMajor: true,
    ),
  );
  // Pages copied unchanged may have been unreadable before.
  final touched = <String>{
    for (var i = 0; i < pages.length; i++)
      if (pages[i].id == null || pages[i].strokes != null) _pageId(i + 1),
  };
  final bad = check.issues.where(
    (i) =>
        i.isError && (i.scope == OnfScope.file || touched.contains(i.pageId)),
  );
  if (bad.isNotEmpty) throw OnfFormatException(bad.first);
  return bytes;
}

Uint8List? _readMeta(OnfContainer container, String name) {
  if (!container.hasFile(name)) return null;
  return container.read(name);
}

/// The asset paths named by the `meta.json` files, or null if one of them
/// cannot be understood.
Set<String>? _referencedAssets(Iterable<Uint8List> metas) {
  final paths = <String>{};
  for (final bytes in metas) {
    try {
      final meta = jsonDecode(utf8.decode(bytes));
      final assets = meta is Map ? meta['assets'] : null;
      if (assets is! List) return null;
      for (final a in assets) {
        if (a is! Map || a['hash'] is! String || a['extension'] is! String) {
          return null;
        }
        paths.add('assets/${a['hash']}.${a['extension']}');
      }
    } on FormatException {
      return null;
    }
  }
  return paths;
}

/// The content of `meta.json` of page [pageId] in [file], or null if the page
/// or its metadata cannot be read. For building a new page like an existing
/// one.
Map<String, Object?>? readPageMeta(Uint8List file, String pageId) {
  try {
    final container = OnfContainer.open(file);
    final name = 'pages/$pageId/meta.json';
    if (!container.hasFile(name)) return null;
    final meta = jsonDecode(utf8.decode(container.read(name)));
    return meta is Map<String, Object?> ? meta : null;
  } on FormatException {
    return null;
  } on OnfFormatException {
    return null;
  }
}
