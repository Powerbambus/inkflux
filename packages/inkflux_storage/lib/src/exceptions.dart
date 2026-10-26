// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Typed failures of a storage backend. Callers match on the type, never on
/// the message.
library;

import 'entry.dart';

/// Base of all storage failures.
sealed class StorageException implements Exception {
  const StorageException(this.message, {this.path});

  /// For logs. Not meant to be shown to the user or matched.
  final String message;

  /// The path the operation was about, as text (it may be an invalid path).
  final String? path;

  @override
  String toString() =>
      '$runtimeType: $message${path == null ? '' : ' ($path)'}';

  /// The failure as plain data (strings and maps), to send it to another
  /// isolate; [StorageException.fromWire] makes it an exception again.
  Map<String, Object?> toWire() => {
    'type': switch (this) {
      NotFound() => 'notFound',
      AlreadyExists() => 'alreadyExists',
      StorageConflict() => 'conflict',
      FolderNotEmpty() => 'folderNotEmpty',
      NoSpace() => 'noSpace',
      PermissionDenied() => 'permissionDenied',
      Offline() => 'offline',
      Unavailable() => 'unavailable',
      InvalidPath() => 'invalidPath',
    },
    'message': message,
    'path': path,
    if (this case final StorageConflict c) ...{
      'expected': c.expected.value,
      'actual': c.actual?.value,
    },
  };

  /// The failure that [toWire] described. An unknown type becomes
  /// [Unavailable], so that nothing is mistaken for success.
  static StorageException fromWire(Map<Object?, Object?> wire) {
    final message = wire['message'] as String? ?? '';
    final path = wire['path'] as String? ?? '';
    return switch (wire['type']) {
      'notFound' => NotFound(path, message),
      'alreadyExists' => AlreadyExists(path, message),
      'conflict' => StorageConflict(
        path,
        expected: VersionToken(wire['expected'] as String? ?? ''),
        actual: wire['actual'] == null
            ? null
            : VersionToken(wire['actual']! as String),
      ),
      'folderNotEmpty' => FolderNotEmpty(path),
      'noSpace' => NoSpace(message),
      'permissionDenied' => PermissionDenied(path, message),
      'offline' => Offline(message),
      'invalidPath' => InvalidPath(path, message),
      _ => Unavailable(message),
    };
  }
}

/// The path (or its parent folder) does not exist.
final class NotFound extends StorageException {
  const NotFound(String path, [super.message = 'does not exist'])
    : super(path: path);
}

/// The target already exists (a write without overwrite, a move, a new
/// folder), or a file would replace a folder.
final class AlreadyExists extends StorageException {
  const AlreadyExists(String path, [super.message = 'already exists'])
    : super(path: path);
}

/// A write used an expected [VersionToken] that is no longer current.
/// Nothing was changed.
final class StorageConflict extends StorageException {
  const StorageConflict(String path, {required this.expected, this.actual})
    : super('the content changed since it was read', path: path);

  final VersionToken expected;

  /// The current token, or null if the file no longer exists.
  final VersionToken? actual;
}

/// A non-empty folder was deleted without the recursive flag.
final class FolderNotEmpty extends StorageException {
  const FolderNotEmpty(String path) : super('folder is not empty', path: path);
}

/// The storage is full or a quota is used up.
final class NoSpace extends StorageException {
  const NoSpace([super.message = 'no space left']);
}

/// The backend refused the operation.
final class PermissionDenied extends StorageException {
  const PermissionDenied(String path, [super.message = 'permission denied'])
    : super(path: path);
}

/// A remote backend cannot be reached. Local changes may still be queued.
final class Offline extends StorageException {
  const Offline([super.message = 'the backend is offline']);
}

/// The backend is reachable but cannot serve the request now (server error,
/// folder not mounted, too many requests).
final class Unavailable extends StorageException {
  const Unavailable([super.message = 'the backend is unavailable']);
}

/// The path is malformed, or not usable for this operation (a file where a
/// folder is needed and the other way round, the root where a name is
/// needed, a folder moved into itself).
final class InvalidPath extends StorageException {
  const InvalidPath(String path, [super.message = 'invalid path'])
    : super(path: path);
}
