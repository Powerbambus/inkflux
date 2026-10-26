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

/// What a run cost.
final class SyncStats {
  const SyncStats({
    this.duration = Duration.zero,
    this.remoteCalls = const {},
    this.localCalls = 0,
    this.bytesDownloaded = 0,
    this.bytesUploaded = 0,
  });

  final Duration duration;

  /// Requests to the server by kind (`list`, `read`, `write`, ...).
  final Map<String, int> remoteCalls;
  final int localCalls;
  final int bytesDownloaded;
  final int bytesUploaded;

  int get remoteTotal => remoteCalls.values.fold(0, (a, b) => a + b);

  Map<String, Object?> toWire() => {
    'ms': duration.inMilliseconds,
    'remote': remoteCalls,
    'local': localCalls,
    'down': bytesDownloaded,
    'up': bytesUploaded,
  };

  static SyncStats fromWire(Map<Object?, Object?> w) => SyncStats(
    duration: Duration(milliseconds: w['ms'] as int? ?? 0),
    remoteCalls: {
      for (final e
          in (w['remote'] as Map<Object?, Object?>? ?? const {}).entries)
        e.key! as String: e.value! as int,
    },
    localCalls: w['local'] as int? ?? 0,
    bytesDownloaded: w['down'] as int? ?? 0,
    bytesUploaded: w['up'] as int? ?? 0,
  );

  SyncStats operator +(SyncStats o) => SyncStats(
    duration: duration + o.duration,
    remoteCalls: {
      for (final k in {...remoteCalls.keys, ...o.remoteCalls.keys})
        k: (remoteCalls[k] ?? 0) + (o.remoteCalls[k] ?? 0),
    },
    localCalls: localCalls + o.localCalls,
    bytesDownloaded: bytesDownloaded + o.bytesDownloaded,
    bytesUploaded: bytesUploaded + o.bytesUploaded,
  );

  @override
  String toString() =>
      '${duration.inMilliseconds} ms, $remoteTotal server calls '
      '$remoteCalls, $localCalls local calls, '
      '$bytesDownloaded B down, $bytesUploaded B up';
}

/// What one run did.
final class SyncReport {
  final uploaded = <StoragePath>[];
  final downloaded = <StoragePath>[];
  final deletedLocally = <StoragePath>[];
  final deletedRemotely = <StoragePath>[];

  /// Files that are on the server and were not downloaded (on request only).
  final deferred = <StoragePath>[];
  final conflicts = <SyncConflictInfo>[];
  final problems = <SyncProblem>[];

  /// What the run cost.
  SyncStats stats = const SyncStats();

  /// The token of each synced folder on the server when the run began. A later
  /// look at the same tokens tells whether anything changed since.
  final topTokens = <StoragePath, VersionToken?>{};

  /// Adds everything [other] did to this report.
  void addAll(SyncReport other) {
    uploaded.addAll(other.uploaded);
    downloaded.addAll(other.downloaded);
    deletedLocally.addAll(other.deletedLocally);
    deletedRemotely.addAll(other.deletedRemotely);
    deferred.addAll(other.deferred);
    conflicts.addAll(other.conflicts);
    problems.addAll(other.problems);
    stats = stats + other.stats;
    topTokens.addAll(other.topTokens);
  }

  bool get isClean => problems.isEmpty;

  /// The report as plain data, to send it to another isolate.
  Map<String, Object?> toWire() => {
    'uploaded': [for (final p in uploaded) p.value],
    'downloaded': [for (final p in downloaded) p.value],
    'deletedLocally': [for (final p in deletedLocally) p.value],
    'deletedRemotely': [for (final p in deletedRemotely) p.value],
    'deferred': [for (final p in deferred) p.value],
    'conflicts': [
      for (final c in conflicts)
        {
          'path': c.path.value,
          'outcome': c.outcome.name,
          'copy': c.copy?.value,
        },
    ],
    'problems': [
      for (final p in problems)
        {'path': p.path.value, 'error': p.error.toWire()},
    ],
    'stats': stats.toWire(),
    'tokens': {for (final e in topTokens.entries) e.key.value: e.value?.value},
  };

  static SyncReport fromWire(Map<Object?, Object?> w) {
    List<StoragePath> paths(String key) => [
      for (final p in (w[key] as List<Object?>? ?? const []))
        StoragePath.parse(p! as String),
    ];
    final report = SyncReport()
      ..uploaded.addAll(paths('uploaded'))
      ..downloaded.addAll(paths('downloaded'))
      ..deletedLocally.addAll(paths('deletedLocally'))
      ..deletedRemotely.addAll(paths('deletedRemotely'))
      ..deferred.addAll(paths('deferred'));
    for (final c in (w['conflicts'] as List<Object?>? ?? const [])) {
      final m = c! as Map<Object?, Object?>;
      report.conflicts.add(
        SyncConflictInfo(
          StoragePath.parse(m['path']! as String),
          ConflictOutcome.values.byName(m['outcome']! as String),
          copy: m['copy'] == null
              ? null
              : StoragePath.parse(m['copy']! as String),
        ),
      );
    }
    for (final p in (w['problems'] as List<Object?>? ?? const [])) {
      final m = p! as Map<Object?, Object?>;
      report.problems.add(
        SyncProblem(
          StoragePath.parse(m['path']! as String),
          StorageException.fromWire(m['error']! as Map<Object?, Object?>),
        ),
      );
    }
    report.stats = SyncStats.fromWire(
      w['stats'] as Map<Object?, Object?>? ?? const {},
    );
    for (final e
        in (w['tokens'] as Map<Object?, Object?>? ?? const {}).entries) {
      report.topTokens[StoragePath.parse(e.key! as String)] = e.value == null
          ? null
          : VersionToken(e.value! as String);
    }
    return report;
  }

  bool get changedAnything =>
      uploaded.isNotEmpty ||
      downloaded.isNotEmpty ||
      deletedLocally.isNotEmpty ||
      deletedRemotely.isNotEmpty ||
      conflicts.isNotEmpty;
}
