// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// ZIP container access with the checks of spec Section 4.
library;

import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'issues.dart';

/// Size limits of Section 4.7.
class OnfLimits {
  const OnfLimits({
    this.maxEntryBytes = 2147483648,
    this.maxTotalBytes = 10737418240,
    this.maxCompressionRatio = 100,
  });

  final int maxEntryBytes;
  final int maxTotalBytes;
  final int maxCompressionRatio;
}

/// A validated, opened ONF archive. Nothing is decompressed until [read].
class OnfContainer {
  OnfContainer._(this._byName, this.entryNames, this.directoryNames);

  final Map<String, ArchiveFile> _byName;

  /// Names of all file entries.
  final Set<String> entryNames;

  /// Names of explicit directory entries, each ending with `/`.
  final Set<String> directoryNames;

  /// Opens [bytes] as a ZIP archive and applies all container rules of
  /// Sections 4.1, 4.6 and 4.7 to the headers.
  ///
  /// Throws [OnfFormatException] (file-level error) on any violation.
  static OnfContainer open(
    Uint8List bytes, {
    OnfLimits limits = const OnfLimits(),
  }) {
    final decoder = ZipDecoder();
    final Archive archive;
    try {
      archive = decoder.decodeBytes(bytes);
    } on ArchiveException catch (e) {
      throw OnfFormatException.file(
        '4.1',
        'not a readable ZIP archive: ${e.message}',
      );
    } on RangeError {
      throw OnfFormatException.file('4.1', 'truncated or invalid ZIP archive');
    } on FormatException catch (e) {
      throw OnfFormatException.file('4.1', 'invalid ZIP archive: ${e.message}');
    }
    final dir = decoder.directory;
    if (dir.filePosition < 0) {
      throw OnfFormatException.file(
        '4.1',
        'no ZIP end-of-central-directory record',
      );
    }
    if (dir.numberOfThisDisk != 0 ||
        dir.diskWithTheStartOfTheCentralDirectory != 0) {
      throw OnfFormatException.file('4.1', 'archive spans multiple disks');
    }

    final seen = <String>{};
    var total = 0;
    for (final h in dir.fileHeaders) {
      final name = h.filename;
      _checkPath(name);
      if (!seen.add(name)) {
        throw OnfFormatException.file('4.1', 'duplicate entry name "$name"');
      }
      if (h.diskNumberStart != 0) {
        throw OnfFormatException.file('4.1', 'archive spans multiple disks');
      }
      if (h.generalPurposeBitFlag & 0x1 != 0 ||
          h.generalPurposeBitFlag & 0x40 != 0 ||
          h.compressionMethod == 99) {
        throw OnfFormatException.file('4.1', 'entry "$name" is encrypted');
      }
      // SPEC-AMBIGUITY: Section 4.1 does not say how a symbolic link entry is
      // recognised; only Unix mode bits (host 3) are inspected.
      // Unix host (3) with file type bits of a symbolic link.
      if (h.versionMadeBy >> 8 == 3 &&
          ((h.externalFileAttributes >> 16) & 0xF000) == 0xA000) {
        throw OnfFormatException.file(
          '4.1',
          'entry "$name" is a symbolic link',
        );
      }
      if (h.uncompressedSize > limits.maxEntryBytes) {
        throw OnfFormatException.file(
          '4.7',
          'entry "$name" declares ${h.uncompressedSize} bytes, above the limit',
        );
      }
      total += h.uncompressedSize;
      if (total > limits.maxTotalBytes) {
        throw OnfFormatException.file(
          '4.7',
          'total uncompressed size above the limit',
        );
      }
      // SPEC-AMBIGUITY: Section 4.7 gives no minimum size for the 100:1 ratio
      // limit; it is applied to every entry with a non-zero size.
      final compressed = h.compressedSize;
      if (h.uncompressedSize > 0 &&
          (compressed == 0 ||
              h.uncompressedSize > compressed * limits.maxCompressionRatio)) {
        throw OnfFormatException.file(
          '4.7',
          'entry "$name" exceeds the compression ratio limit '
              '${limits.maxCompressionRatio}:1',
        );
      }
    }

    final byName = <String, ArchiveFile>{};
    final files = <String>{};
    final dirs = <String>{};
    for (final f in archive) {
      if (f.isDirectory || f.name.endsWith('/')) {
        dirs.add(f.name);
      } else {
        files.add(f.name);
        byName[f.name] = f;
      }
    }
    return OnfContainer._(byName, files, dirs);
  }

  static void _checkPath(String name) {
    bool bad(String why) =>
        throw OnfFormatException.file('4.6', 'unsafe entry path "$name": $why');
    if (name.isEmpty) bad('empty');
    if (name.contains('\u0000')) bad('null byte');
    if (name.contains(r'\')) bad('backslash');
    if (name.startsWith('/')) bad('absolute path');
    if (RegExp(r'^[A-Za-z]:').hasMatch(name)) bad('drive letter');
    // SPEC-AMBIGUITY: Section 4.6 says "containing `..`"; only a path
    // segment that is exactly `..` is treated as traversal.
    if (name.split('/').contains('..')) bad('parent directory segment');
  }

  /// True if any entry lies below the directory [prefix] (ending with `/`).
  ///
  /// SPEC-AMBIGUITY: Sections 6.1.2 and 12.3.1 speak of a page directory that
  /// "exists" but ZIP files need no directory entries; a directory exists if
  /// any entry has its path as prefix.
  bool hasDirectory(String prefix) =>
      directoryNames.contains(prefix) ||
      entryNames.any((n) => n.startsWith(prefix)) ||
      directoryNames.any((n) => n.startsWith(prefix));

  bool hasFile(String name) => _byName.containsKey(name);

  /// Decompresses the entry [name]; the produced size is checked against the
  /// size declared in the headers (Section 4.7).
  Uint8List read(String name) {
    final f = _byName[name]!;
    final Uint8List data;
    try {
      data = Uint8List.fromList(f.readBytes() ?? const []);
    } on ArchiveException catch (e) {
      throw OnfFormatException.file(
        '4.7',
        'cannot decompress "$name": ${e.message}',
      );
    } on FormatException catch (e) {
      throw OnfFormatException.file(
        '4.1',
        'corrupt entry "$name": ${e.message}',
      );
    }
    if (data.length != f.size) {
      throw OnfFormatException.file(
        '4.7',
        'entry "$name" produced ${data.length} bytes, header declares ${f.size}',
      );
    }
    return data;
  }
}
