// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Opening an ONF file as a [Document].
library;

import 'dart:typed_data';

import 'package:onf_format/onf_format.dart';

import 'document.dart';
import 'mapping.dart';

/// Result of [loadDocument].
sealed class LoadOutcome {
  const LoadOutcome();
}

/// The file was opened. Unreadable pages are inside the document.
final class LoadedDocument extends LoadOutcome {
  const LoadedDocument(this.document);

  final Document document;
}

/// The file has a higher MAJOR version than this reader implements. The host
/// must ask the user and call [loadDocument] again with
/// `confirmedNewerMajor: true` (spec Section 10.3).
final class NeedsMajorVersionConfirmation extends LoadOutcome {
  const NeedsMajorVersionConfirmation(this.fileVersion);

  final String fileVersion;
}

/// A file-level error: the file is rejected and no page is shown.
final class LoadFailed extends LoadOutcome {
  const LoadFailed({required this.section, required this.message});

  final String section;
  final String message;
}

/// The ONF version this application reads (spec Section 10).
String get supportedFormatVersion => OnfDocument.supportedVersion;

/// Reads [bytes] as an ONF file.
LoadOutcome loadDocument(Uint8List bytes, {bool confirmedNewerMajor = false}) {
  final OnfReadResult result;
  try {
    result = readOnf(
      bytes,
      options: OnfReadOptions(
        confirmedNewerMajor: confirmedNewerMajor,
        // Hashes are checked per placed asset when mapping.
        verifyAssetHashes: false,
      ),
    );
  } on OnfVersionMismatch catch (e) {
    return NeedsMajorVersionConfirmation(e.fileVersion);
  } on OnfFormatException catch (e) {
    return LoadFailed(section: e.issue.section, message: e.issue.message);
  }
  final newerMajor = _isNewerMajor(result.document.onfVersion)
      ? result.document.onfVersion
      : null;
  return LoadedDocument(mapDocument(result, newerMajorVersion: newerMajor));
}

bool _isNewerMajor(String version) =>
    int.parse(version.split('.').first) >
    int.parse(OnfDocument.supportedVersion.split('.').first);
