// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Paths inside a storage.
library;

import 'dart:convert';

import 'exceptions.dart';

/// A relative path inside a storage: segments joined by `/`, without a
/// leading or trailing slash. The root is the empty path.
///
/// A segment is not empty, is not `.` or `..`, contains no `/`, `\`, NUL or
/// other control character, and is at most 255 UTF-8 bytes; the whole path is
/// at most 4096 UTF-8 bytes. Comparison is case-sensitive: whether two names
/// that differ only by case can exist side by side is up to the backend (see
/// `uniqueName`, which treats them as equal).
final class StoragePath {
  const StoragePath._(this._segments);

  /// The root folder.
  static const root = StoragePath._([]);

  static const maxSegmentBytes = 255;
  static const maxPathBytes = 4096;

  /// Parses [text]. Throws [InvalidPath] if it is not a valid path. The empty
  /// string is the root.
  factory StoragePath.parse(String text) {
    if (text.isEmpty) return root;
    if (text.startsWith('/')) {
      throw InvalidPath(text, 'a path must not start with a slash');
    }
    if (utf8.encode(text).length > maxPathBytes) {
      throw InvalidPath(text, 'the path is too long');
    }
    final segments = text.split('/');
    for (final s in segments) {
      _checkSegment(s, text);
    }
    return StoragePath._(List.unmodifiable(segments));
  }

  final List<String> _segments;

  static void _checkSegment(String s, String whole) {
    if (s.isEmpty) {
      throw InvalidPath(whole, 'a path must not have empty segments');
    }
    if (s == '.' || s == '..') {
      throw InvalidPath(whole, 'a path must not contain "$s"');
    }
    for (final unit in s.codeUnits) {
      if (unit < 0x20 || unit == 0x7F || unit == 0x5C /* backslash */ ) {
        throw InvalidPath(whole, 'a segment contains a forbidden character');
      }
    }
    if (utf8.encode(s).length > maxSegmentBytes) {
      throw InvalidPath(whole, 'a segment is too long');
    }
  }

  bool get isRoot => _segments.isEmpty;

  List<String> get segments => _segments;

  /// The last segment; empty for the root.
  String get name => isRoot ? '' : _segments.last;

  /// The folder that contains this path; null for the root.
  StoragePath? get parent => isRoot
      ? null
      : StoragePath._(
          List.unmodifiable(_segments.sublist(0, _segments.length - 1)),
        );

  /// Appends [relative], a name or a path of several segments. Throws
  /// [InvalidPath] for anything that is not a valid relative path.
  StoragePath join(String relative) {
    final tail = StoragePath.parse(relative);
    return StoragePath.parse([..._segments, ...tail._segments].join('/'));
  }

  /// True if this path is [folder] or lies below it.
  bool isWithin(StoragePath folder) {
    if (folder._segments.length > _segments.length) return false;
    for (var i = 0; i < folder._segments.length; i++) {
      if (folder._segments[i] != _segments[i]) return false;
    }
    return true;
  }

  /// This path with the prefix [from] replaced by [to]. Requires
  /// `isWithin(from)`.
  StoragePath rebase(StoragePath from, StoragePath to) {
    assert(isWithin(from));
    return StoragePath._([
      ...to._segments,
      ..._segments.sublist(from._segments.length),
    ]);
  }

  /// The path as text: segments joined by `/`; empty for the root.
  String get value => _segments.join('/');

  @override
  bool operator ==(Object other) =>
      other is StoragePath && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => isRoot ? '<root>' : value;
}
