// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Issues found while reading, validating or writing an ONF file.
library;

/// How serious an [OnfIssue] is.
enum OnfSeverity {
  /// The file, or the affected page, cannot be used.
  error,

  /// Recoverable: the data is usable, but not exactly as the spec wants it.
  warning,
}

/// Where an error applies (spec Section 12.3.1).
enum OnfScope { file, page }

/// One spec violation or notable condition.
class OnfIssue {
  const OnfIssue({
    required this.severity,
    required this.section,
    required this.message,
    this.scope = OnfScope.file,
    this.pageId,
  });

  final OnfSeverity severity;

  /// Spec section number, for example `7.3.2`.
  final String section;
  final String message;
  final OnfScope scope;

  /// Page directory name (`p00001`) for page-scoped issues.
  final String? pageId;

  bool get isError => severity == OnfSeverity.error;

  @override
  String toString() {
    final where = pageId == null ? '' : ' [$pageId]';
    return '${severity.name} (spec $section)$where: $message';
  }
}

/// Thrown for file-level errors (and by the writer for invalid documents).
class OnfFormatException implements Exception {
  OnfFormatException(this.issue);

  final OnfIssue issue;

  factory OnfFormatException.file(String section, String message) =>
      OnfFormatException(
        OnfIssue(
          severity: OnfSeverity.error,
          section: section,
          message: message,
        ),
      );

  @override
  String toString() => 'OnfFormatException: $issue';
}

/// Internal: a page-level malformed condition, caught per page by the reader.
class PageFormatException implements Exception {
  PageFormatException(this.section, this.message);

  final String section;
  final String message;

  @override
  String toString() => 'PageFormatException (spec $section): $message';
}
