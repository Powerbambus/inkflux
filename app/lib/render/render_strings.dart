// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Texts drawn inside pages. The painter has no BuildContext, so the host
/// passes the localized strings in.
class RenderStrings {
  const RenderStrings({
    required this.missingAsset,
    required this.unsupportedAsset,
    required this.corruptAsset,
    required this.pdfNotSupported,
  });

  /// Labels of the asset placeholders.
  final String missingAsset;
  final String unsupportedAsset;
  final String corruptAsset;

  /// Marker on a PDF page (spec Section 9.4.4: the reader cannot render PDF).
  final String pdfNotSupported;

  static const english = RenderStrings(
    missingAsset: 'Missing file',
    unsupportedAsset: 'Unsupported format',
    corruptAsset: 'Damaged file',
    pdfNotSupported: 'PDF pages are not supported yet',
  );
}
