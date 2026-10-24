// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Names of note files (the file name is the note title).
///
/// These are pure functions. None of them touches a storage, and none of them
/// decides what happens to an existing file: **a caller must never overwrite
/// or delete a file because a name matches.** Where a name is taken, use
/// [uniqueName] or ask the user.
library;

import 'dart:convert';

import 'entry.dart';

/// The extension of note files.
const noteExtension = '.onf';

/// The title that callers use for a note without a title (localized by the
/// caller).
const defaultNoteTitle = 'Untitled note';

/// Longest name in bytes (UTF-8) that common file systems and WebDAV servers
/// accept.
const maxNameBytes = 255;

/// Longest title part of a generated name in bytes. The rest of
/// [maxNameBytes] is left for the extension and for the suffixes that
/// [uniqueName] and [conflictCopyName] add.
const maxTitleBytes = 200;

const _invalidChars = '<>:"/\\|?*';
final _reservedStem = RegExp(
  r'^(con|prn|aux|nul|com[0-9¹²³]|lpt[0-9¹²³])$',
  caseSensitive: false,
);

bool _isControlOrFormat(int rune) =>
    rune < 0x20 ||
    (rune >= 0x7F && rune <= 0x9F) ||
    rune == 0x200B || // zero width space
    (rune >= 0x200C && rune <= 0x200F) ||
    (rune >= 0x202A && rune <= 0x202E) ||
    (rune >= 0x2060 && rune <= 0x2064) ||
    (rune >= 0x2066 && rune <= 0x2069) ||
    rune == 0xFEFF;

/// The file name for a note called [title]: the title with what common file
/// systems do not allow removed or replaced, plus [extension].
///
/// - `< > : " / \ | ? *` become `_`; control and invisible formatting
///   characters are removed; runs of white space become one space.
/// - Leading dots (a hidden file on Unix), and trailing dots and spaces
///   (Windows drops them) are removed.
/// - A Windows device name (`CON`, `NUL`, `COM1` ...) as the part before
///   the first dot gets a `_` appended.
/// - The title part is cut to [maxTitleBytes] bytes, at a character boundary.
/// - Unicode is kept as it is (no normalisation; umlauts stay).
/// - An empty result becomes [defaultNoteTitle].
///
/// The result is only valid as a name; it can still be taken in the folder,
/// see [uniqueName].
String fileNameForTitle(String title, {String extension = noteExtension}) {
  final out = StringBuffer();
  for (final rune in title.runes) {
    if (_isControlOrFormat(rune) && rune != 0x09 && rune != 0x0A) continue;
    final ch = String.fromCharCode(rune);
    out.write(_invalidChars.contains(ch) ? '_' : ch);
  }
  var stem = out.toString().replaceAll(RegExp(r'\s+'), ' ');
  stem = _trimName(stem);
  if (stem.isEmpty) stem = defaultNoteTitle;
  // The device name check looks at the part before the first dot.
  final firstDot = stem.indexOf('.');
  final base = firstDot < 0 ? stem : stem.substring(0, firstDot);
  if (_reservedStem.hasMatch(base)) {
    stem = firstDot < 0
        ? '${stem}_'
        : '${stem.substring(0, firstDot)}_${stem.substring(firstDot)}';
  }
  return '${_cut(stem, maxTitleBytes)}$extension';
}

/// Removes leading dots and white space, trailing dots and white space.
String _trimName(String s) {
  var start = 0;
  var end = s.length;
  bool skippable(String c) => c == '.' || c.trim().isEmpty;
  while (start < end && skippable(s[start])) {
    start++;
  }
  while (end > start && skippable(s[end - 1])) {
    end--;
  }
  return s.substring(start, end);
}

/// Cuts [s] to at most [maxBytes] UTF-8 bytes without splitting a character,
/// then removes trailing dots and spaces that the cut may leave.
String _cut(String s, int maxBytes) {
  if (utf8.encode(s).length <= maxBytes) return s;
  final out = StringBuffer();
  var bytes = 0;
  for (final rune in s.runes) {
    final n = utf8.encode(String.fromCharCode(rune)).length;
    if (bytes + n > maxBytes) break;
    out.writeCharCode(rune);
    bytes += n;
  }
  return _trimName(out.toString());
}

/// Splits `Name.onf` into `Name` and `.onf`; a name without a dot (or with
/// only a leading dot) has no extension.
(String stem, String extension) _splitName(String name) {
  final dot = name.lastIndexOf('.');
  if (dot <= 0) return (name, '');
  return (name.substring(0, dot), name.substring(dot));
}

/// Joins [stem], [suffix] and [extension] and shortens the stem if the whole
/// name would be longer than [maxNameBytes].
String _assemble(String stem, String suffix, String extension) {
  final room =
      maxNameBytes - utf8.encode(suffix).length - utf8.encode(extension).length;
  return '${_cut(stem, room)}$suffix$extension';
}

/// A name for [desiredName] that no entry of [folderEntries] has: the name
/// itself if it is free, otherwise `Name 2.onf`, `Name 3.onf` ...
///
/// Names that differ only by case count as equal, because common file systems
/// (Windows, macOS) and many servers treat them so. Folders count too, they
/// share the namespace. [folderEntries] is the current listing of the target
/// folder; the result is a suggestion and the write itself must still fail
/// instead of overwriting (`write` without `overwrite`).
String uniqueName(Iterable<StorageEntry> folderEntries, String desiredName) {
  final taken = {for (final e in folderEntries) e.name.toLowerCase()};
  if (!taken.contains(desiredName.toLowerCase())) return desiredName;
  final (stem, extension) = _splitName(desiredName);
  for (var n = 2; ; n++) {
    final candidate = _assemble(stem, ' $n', extension);
    if (!taken.contains(candidate.toLowerCase())) return candidate;
  }
}

/// The name for the copy that keeps a version of [name] that lost a conflict:
/// `Name (conflict 2026-10-24 12-25).onf`. The time is written as given
/// ([timestamp] decides UTC or local time); it has no colon, which Windows
/// forbids. If [name] already has such a suffix it is replaced, so repeated
/// conflicts do not pile up.
///
/// Two conflicts in the same minute give the same name, so pass the result to
/// [uniqueName]. Writing the copy never replaces a file: the caller creates
/// it without `overwrite`.
String conflictCopyName(String name, DateTime timestamp) {
  String two(int v) => v.toString().padLeft(2, '0');
  final stamp =
      '${timestamp.year.toString().padLeft(4, '0')}-${two(timestamp.month)}-'
      '${two(timestamp.day)} ${two(timestamp.hour)}-${two(timestamp.minute)}';
  final (stem, extension) = _splitName(name);
  final base = stem.replaceFirst(
    RegExp(r' \(conflict \d{4}-\d{2}-\d{2} \d{2}-\d{2}\)$'),
    '',
  );
  return _assemble(base, ' (conflict $stamp)', extension);
}
