// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import 'package:inkflux_storage/inkflux_storage.dart';

/// How a path changed on both sides was settled.
enum ConflictOutcome {
  /// The local version was saved as a conflict copy and the server version
  /// took the original name.
  keptBoth,

  /// The local version was newer and replaced the server version.
  localWon,

  /// The server version was newer and replaced the local version.
  remoteWon,
}

final class SyncConflictInfo {
  const SyncConflictInfo(this.path, this.outcome, {this.copy});

  final StoragePath path;
  final ConflictOutcome outcome;

  /// For [ConflictOutcome.keptBoth], the path of the conflict copy.
  final StoragePath? copy;
}

/// A path that could not be synced this time. It is tried again at the next
/// run; nothing was changed for it.
final class SyncProblem {
  const SyncProblem(this.path, this.error);

  final StoragePath path;
  final StorageException error;

  @override
  String toString() => 'SyncProblem($path: $error)';
}

/// What one run did.
final class SyncReport {
  final uploaded = <StoragePath>[];
  final downloaded = <StoragePath>[];
  final deletedLocally = <StoragePath>[];
  final deletedRemotely = <StoragePath>[];
  final conflicts = <SyncConflictInfo>[];
  final problems = <SyncProblem>[];

  /// Adds everything [other] did to this report.
  void addAll(SyncReport other) {
    uploaded.addAll(other.uploaded);
    downloaded.addAll(other.downloaded);
    deletedLocally.addAll(other.deletedLocally);
    deletedRemotely.addAll(other.deletedRemotely);
    conflicts.addAll(other.conflicts);
    problems.addAll(other.problems);
  }

  bool get isClean => problems.isEmpty;

  bool get changedAnything =>
      uploaded.isNotEmpty ||
      downloaded.isNotEmpty ||
      deletedLocally.isNotEmpty ||
      deletedRemotely.isNotEmpty ||
      conflicts.isNotEmpty;
}
