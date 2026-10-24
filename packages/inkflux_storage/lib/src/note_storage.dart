// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The interface the rest of the app uses to reach notes.
library;

import 'dart:typed_data';

import 'entry.dart';
import 'storage_path.dart';

/// The bytes of a file together with the token of the version that was read.
final class StorageRead {
  const StorageRead(this.bytes, this.version);

  final Uint8List bytes;
  final VersionToken version;
}

/// What happened to a path (see [StorageChange]).
enum ChangeKind { created, modified, removed, moved }

/// A change reported by [NoteStorage.watch].
final class StorageChange {
  const StorageChange({
    required this.kind,
    required this.path,
    this.oldPath,
    this.version,
    this.origin,
  });

  final ChangeKind kind;

  /// The affected path; for [ChangeKind.moved] the new path.
  final StoragePath path;

  /// For [ChangeKind.moved], the path before the move.
  final StoragePath? oldPath;

  /// The token after the change, if the backend knows it (never for a
  /// removal). A change whose token equals the one returned by the app's own
  /// write is that write.
  final VersionToken? version;

  /// The `origin` tag that the app passed to the call that caused this
  /// change; null for a change made by anyone else (another program, a sync
  /// tool, another device). Compare it with the tag you pass.
  final String? origin;

  bool get isExternal => origin == null;

  @override
  String toString() =>
      'StorageChange(${kind.name}, $path${oldPath == null ? '' : ' from $oldPath'}, origin: $origin)';
}

/// Access to a tree of folders and files, by bytes and paths only.
///
/// Everything above this interface works with it and never with a particular
/// backend; differences show in [capabilities]. Every method can throw the
/// typed exceptions of `exceptions.dart`.
///
/// **Nothing is overwritten or deleted silently.** A write that replaces an
/// existing file needs either the token that was read or an explicit
/// `overwrite`; a delete is a separate call; a non-empty folder needs
/// `recursive`. Callers must ask the user before they pass `overwrite` or
/// `recursive`, and must handle `StorageConflict` by offering a choice (keep
/// both with `conflictCopyName`, take theirs, take mine), never by retrying
/// with `overwrite`.
///
/// The optional `origin` of a mutating call is a tag chosen by the caller. It
/// is reported on the resulting [StorageChange], so that the app can tell its
/// own changes from external ones.
abstract class NoteStorage {
  StorageCapabilities get capabilities;

  /// The direct children of [folder], in no particular order. Throws
  /// `NotFound` if it does not exist and `InvalidPath` if it is a file.
  Future<List<StorageEntry>> list(StoragePath folder);

  /// The entry at [path], or null if there is none. The root is a folder.
  Future<StorageEntry?> stat(StoragePath path);

  /// Reads a file. Throws `NotFound`, or `InvalidPath` for a folder. The
  /// returned bytes and token belong together; the bytes are a copy.
  Future<StorageRead> read(StoragePath path);

  /// Writes [bytes] to the file at [path] and returns its new token.
  ///
  /// Atomic: a reader sees the old or the new content, never a mix, and a
  /// failed write leaves the old content.
  ///
  /// - With [expected]: the file is replaced only if its current token equals
  ///   [expected]; otherwise (also if the file is gone) `StorageConflict` is
  ///   thrown and nothing changes. [overwrite] must be false.
  /// - Without [expected]: the file is created; if it exists
  ///   `AlreadyExists` is thrown, unless [overwrite] is true, which replaces
  ///   it unconditionally. Ask the user first.
  ///
  /// The parent folder must exist (`NotFound`). A path that is a folder gives
  /// `AlreadyExists`; the root gives `InvalidPath`.
  Future<VersionToken> write(
    StoragePath path,
    Uint8List bytes, {
    VersionToken? expected,
    bool overwrite = false,
    String? origin,
  });

  /// Creates a folder. The parent must exist (`NotFound`); an existing entry
  /// of that name gives `AlreadyExists`.
  Future<void> createFolder(StoragePath path, {String? origin});

  /// Moves or renames a file or folder. Fails with `AlreadyExists` if
  /// [to] exists (nothing is replaced), `NotFound` if [from] or the parent of
  /// [to] is missing, and `InvalidPath` for the root or a folder moved into
  /// itself. The content of a moved folder is moved with it.
  Future<void> move(StoragePath from, StoragePath to, {String? origin});

  /// Deletes a file. `NotFound` if missing, `InvalidPath` for a folder. The
  /// caller asks the user first.
  Future<void> deleteFile(StoragePath path, {String? origin});

  /// Deletes a folder. A folder with content needs [recursive]
  /// (`FolderNotEmpty` otherwise); that deletes everything inside, so the
  /// caller asks the user first. `NotFound` if missing, `InvalidPath` for a
  /// file or the root.
  Future<void> deleteFolder(
    StoragePath path, {
    bool recursive = false,
    String? origin,
  });

  /// Changes at or below [folder], after this call. Only when
  /// `capabilities.supportsWatch` is true, otherwise an [UnsupportedError] is
  /// thrown. A moved or deleted folder is reported once, not once per child. Cancel the
  /// subscription to stop watching.
  Stream<StorageChange> watch(StoragePath folder);

  /// Releases resources (watchers, connections).
  Future<void> close();
}
