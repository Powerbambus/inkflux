// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The application's document.
library;

import 'dart:typed_data';

import 'notices.dart';
import 'page.dart';

/// A note document as the application sees it.
///
/// Pages, layers and elements are an app model, not the file structure. What
/// the viewer does not use is kept, so that a later writer can put it back:
/// [assets] holds every file of `assets/` (also unreferenced and
/// unsupported ones), [thumbnail] the preview, unreadable pages keep their
/// raw parts, and elements keep stored tool types, creation times and the
/// optional sample fields.
final class Document {
  Document({
    required this.title,
    required this.createdAt,
    required this.modifiedAt,
    required this.formatVersion,
    required List<NotePage> pages,
    List<DocumentNotice> notices = const [],
    this.generator,
    Map<String, Uint8List> assets = const {},
    this.thumbnail,
  }) : pages = List.unmodifiable(pages),
       notices = List.unmodifiable(notices),
       assets = Map.unmodifiable(assets);

  final String title;
  final DateTime createdAt;
  final DateTime modifiedAt;
  final String? generator;

  /// `onf_version` of the file as stored.
  final String formatVersion;

  /// All pages in display order, readable or not.
  final List<NotePage> pages;

  /// Events found while loading. Render-time events, such as font
  /// substitution, are added by the host.
  final List<DocumentNotice> notices;

  /// Embedded asset files by archive path (`assets/<hash>.<ext>`).
  final Map<String, Uint8List> assets;
  final Uint8List? thumbnail;

  int get pageCount => pages.length;
}
