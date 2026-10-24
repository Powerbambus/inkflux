// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Events a reader signals to the host application (spec Sections 8.4.2, 9,
/// 10).
library;

import 'elements.dart';

/// Something the user must be told about a document.
sealed class DocumentNotice {
  const DocumentNotice({this.pageId});

  /// The page (`p00001`) the event belongs to, if any.
  final String? pageId;
}

/// A requested font family was replaced as a whole (Section 8.4.2).
final class FontSubstitutionNotice extends DocumentNotice {
  const FontSubstitutionNotice({
    required this.requested,
    required this.used,
    super.pageId,
  });

  final String requested;
  final String used;
}

/// A referenced asset file is missing from the archive (Section 9.3.2).
final class MissingAssetNotice extends DocumentNotice {
  const MissingAssetNotice({required this.hash, super.pageId});

  final String hash;
}

/// An asset has an extension this reader does not render (Sections 9.2.2,
/// 9.4.4).
final class UnsupportedAssetFormatNotice extends DocumentNotice {
  const UnsupportedAssetFormatNotice({
    required this.hash,
    required this.extension,
    super.pageId,
  });

  final String hash;
  final String extension;
}

/// An asset is corrupt (Sections 9.2.1, 9.2.3, 9.4.5).
final class CorruptAssetNotice extends DocumentNotice {
  const CorruptAssetNotice({
    required this.hash,
    required this.reason,
    super.pageId,
  });

  final String hash;
  final CorruptReason reason;
}

/// The file has a higher MAJOR version than this reader implements and the
/// user confirmed opening it (Section 10.3).
final class MajorVersionNotice extends DocumentNotice {
  const MajorVersionNotice({required this.fileVersion});

  final String fileVersion;
}

/// Any other recoverable condition found by the format reader.
final class FormatWarningNotice extends DocumentNotice {
  const FormatWarningNotice({
    required this.section,
    required this.message,
    super.pageId,
  });

  final String section;
  final String message;
}
