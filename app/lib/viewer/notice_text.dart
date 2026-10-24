// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:inkflux_core/inkflux_core.dart';

import '../l10n/app_localizations.dart';

String _short(String hash) => hash.length > 12 ? hash.substring(0, 12) : hash;

String corruptReasonText(AppLocalizations l10n, CorruptReason reason) =>
    switch (reason) {
      CorruptReason.hashMismatch => l10n.corruptHashMismatch,
      CorruptReason.wrongMagic => l10n.corruptWrongMagic,
      CorruptReason.malformedHeader => l10n.corruptMalformedHeader,
      CorruptReason.tooLarge => l10n.corruptTooLarge,
      CorruptReason.cropOutsideImage => l10n.corruptCropOutside,
      CorruptReason.encryptedPdf => l10n.corruptEncryptedPdf,
      CorruptReason.undecodable => l10n.corruptUndecodable,
    };

/// The localized text of [notice]. A notice that belongs to a page starts
/// with the page number.
String noticeText(
  AppLocalizations l10n,
  DocumentNotice notice,
  Document document,
) {
  final text = switch (notice) {
    FontSubstitutionNotice(:final requested, :final used) =>
      l10n.noticeFontSubstitution(requested, used),
    MissingAssetNotice(:final hash) => l10n.noticeMissingAsset(_short(hash)),
    UnsupportedAssetFormatNotice(:final hash, :final extension) =>
      l10n.noticeUnsupportedAsset(_short(hash), extension),
    CorruptAssetNotice(:final hash, :final reason) => l10n.noticeCorruptAsset(
      _short(hash),
      corruptReasonText(l10n, reason),
    ),
    MajorVersionNotice(:final fileVersion) => l10n.noticeMajorVersion(
      fileVersion,
    ),
    FormatWarningNotice(:final section, :final message) =>
      l10n.noticeFormatWarning(section, message),
  };
  final index = document.pages.indexWhere((p) => p.id == notice.pageId);
  if (index < 0) return text;
  return '${l10n.noticePage(index + 1)}: $text';
}
