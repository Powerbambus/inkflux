// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Entries, version tokens and capabilities.
library;

import 'storage_path.dart';

/// An opaque string that stands for one state of the content of a file: an
/// ETag for a remote backend, a stable token for a local one. Two equal
/// tokens of the same path mean the content did not change. Callers compare
/// tokens for equality and never look inside.
final class VersionToken {
  const VersionToken(this.value);

  final String value;

  @override
  bool operator ==(Object other) =>
      other is VersionToken && other.value == value;

  @override
  int get hashCode => value.hashCode;

  @override
  String toString() => 'VersionToken($value)';
}

/// What an entry is, by name: folders, notes (`.onf`), PDF files (`.pdf`)
/// and everything else. The extension is compared without regard to case.
enum EntryKind {
  folder,
  note,
  pdf,
  other;

  /// The kind of a file called [name].
  static EntryKind ofFileName(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.onf')) return note;
    if (lower.endsWith('.pdf')) return pdf;
    return other;
  }
}

/// A file or folder in a storage.
final class StorageEntry {
  const StorageEntry({
    required this.path,
    required this.kind,
    required this.size,
    required this.modified,
    required this.version,
  });

  final StoragePath path;
  final EntryKind kind;

  /// Size in bytes; 0 for a folder.
  final int size;

  /// Last modification, in UTC.
  final DateTime modified;

  /// For a file, the token of its content. For a folder, a token that
  /// changes when the folder's direct children change.
  final VersionToken version;

  bool get isFolder => kind == EntryKind.folder;

  String get name => path.name;

  @override
  bool operator ==(Object other) =>
      other is StorageEntry &&
      other.path == path &&
      other.kind == kind &&
      other.size == size &&
      other.modified == modified &&
      other.version == version;

  @override
  int get hashCode => Object.hash(path, kind, size, modified, version);

  @override
  String toString() => 'StorageEntry($path, ${kind.name}, $size bytes)';
}

/// What a backend can do. UI and sync logic read these and never ask which
/// backend they are talking to.
final class StorageCapabilities {
  const StorageCapabilities({
    required this.isRemote,
    required this.supportsWatch,
    required this.supportsVersionTokens,
    required this.supportsServerTrash,
  });

  /// The data lives on another machine: operations can fail with
  /// `Offline`, and changes by other devices arrive only when asked for.
  final bool isRemote;

  /// `watch` delivers changes.
  final bool supportsWatch;

  /// Tokens are reliable: an equal token proves unchanged content. Without
  /// it callers must compare content.
  final bool supportsVersionTokens;

  /// Deleted files can be restored on the server.
  final bool supportsServerTrash;
}
