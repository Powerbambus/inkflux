// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import 'dart:async';

import 'package:inkflux_storage/inkflux_storage.dart';

import 'cloud_files.dart';
import 'sync_engine.dart';
import 'sync_host.dart';
import 'sync_report.dart';

/// A way to send commands to a [SyncHost] and to hear its events, wherever it
/// lives. Commands and events are plain data. The events that the host sent
/// before it answered a command reach the listener before the answer does.
abstract class HostConnection {
  /// Sends [command]. Throws the [StorageException] that the host threw, or a
  /// [SyncHostError] if the host failed in another way or is gone.
  Future<Map<String, Object?>> call(
    String command, [
    Map<String, Object?> args = const {},
  ]);

  /// The events of the host.
  Stream<Map<String, Object?>> get events;

  Future<void> close();
}

/// The host failed with something that is not a storage failure, or it cannot
/// be reached any more.
class SyncHostError implements Exception {
  const SyncHostError(this.message);

  final String message;

  @override
  String toString() => 'SyncHostError: $message';
}

/// A connection to a host in the same isolate. The data still takes the way
/// through the wire format, so that what is tested is what is sent.
class InProcessConnection implements HostConnection {
  InProcessConnection(
    SyncHost Function(void Function(Map<String, Object?> event) emit) create,
  ) {
    host = create(
      (event) => scheduleMicrotask(() {
        if (!_events.isClosed) _events.add(event);
      }),
    );
  }

  late final SyncHost host;
  final _events = StreamController<Map<String, Object?>>.broadcast();

  @override
  Stream<Map<String, Object?>> get events => _events.stream;

  @override
  Future<Map<String, Object?>> call(
    String command, [
    Map<String, Object?> args = const {},
  ]) async {
    try {
      final answer = await host.handle(command, args);
      // A real connection delivers the events that came before an answer
      // first. Let the events of this one arrive before the answer does.
      await Future<void>.delayed(Duration.zero);
      return answer;
    } on StorageException catch (e) {
      throw StorageException.fromWire(e.toWire());
    } on Object catch (e) {
      throw SyncHostError('$e');
    }
  }

  @override
  Future<void> close() async {
    await host.dispose();
    await _events.close();
  }
}

/// The side of the sync that the app talks to. It sends the work to a
/// [SyncHost] and keeps a small copy of what the library needs to know about
/// PDF files (which are on the server only, which are downloaded), so that the
/// library never has to wait for the host to list a folder.
class SyncClient implements CloudFiles {
  SyncClient(this.connection);

  final HostConnection connection;

  final _mirror = <StoragePath, _Mirrored>{};
  final _below = <StoragePath, Set<StoragePath>>{};
  final _changes = StreamController<StorageChange>.broadcast();
  final _progress = StreamController<SyncProgress>.broadcast();
  StreamSubscription<Map<String, Object?>>? _sub;

  /// How far the run that is going is.
  Stream<SyncProgress> get progress => _progress.stream;

  /// Starts listening and fetches the first copy of what the library needs.
  Future<void> start() async {
    _sub = connection.events.listen(_onEvent);
    await connection.call('snapshot');
  }

  void _onEvent(Map<String, Object?> event) {
    switch (event['event']) {
      case 'mirror':
        for (final p in event['removals']! as List<Object?>) {
          _forget(StoragePath.parse(p! as String));
        }
        for (final u in event['upserts']! as List<Object?>) {
          final m = u! as Map<Object?, Object?>;
          final path = StoragePath.parse(m['path']! as String);
          if (!_mirror.containsKey(path)) {
            final parent = path.parent;
            if (parent != null) (_below[parent] ??= {}).add(path);
          }
          final ms = m['modified'] as int?;
          _mirror[path] = _Mirrored(
            placeholder: m['placeholder']! as bool,
            size: m['size'] as int? ?? 0,
            modified: ms == null
                ? null
                : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true),
            remote: m['remote'] as String?,
          );
        }
      case 'removed':
        _changes.add(
          StorageChange(
            kind: ChangeKind.removed,
            path: StoragePath.parse(event['path']! as String),
          ),
        );
      case 'progress':
        _progress.add(
          SyncProgress(event['visited']! as int, event['changes']! as int),
        );
    }
  }

  void _forget(StoragePath path) {
    if (_mirror.remove(path) == null) return;
    final parent = path.parent;
    if (parent == null) return;
    final set = _below[parent];
    set?.remove(path);
    if (set != null && set.isEmpty) _below.remove(parent);
  }

  // --- the sync ---------------------------------------------------------------

  /// One run in the host. Throws `Offline` and the like.
  Future<SyncReport> sync({
    bool full = false,
    Set<StoragePath>? localChanges,
    ConflictPolicy policy = ConflictPolicy.keepBoth,
  }) async {
    final answer = await connection.call('sync', {
      'full': full,
      'changes': localChanges == null
          ? null
          : [for (final p in localChanges) p.value],
      'policy': policy.name,
    });
    return SyncReport.fromWire(answer['report']! as Map<Object?, Object?>);
  }

  /// The tokens of the synced folders on the server now.
  Future<Map<StoragePath, VersionToken?>> currentTokens() async {
    final answer = await connection.call('tokens');
    return {
      for (final e in (answer['tokens']! as Map<Object?, Object?>).entries)
        StoragePath.parse(e.key! as String): e.value == null
            ? null
            : VersionToken(e.value! as String),
    };
  }

  // --- CloudFiles: answered from the copy ------------------------------------------

  @override
  Future<bool> isCloudOnly(StoragePath path) async =>
      _mirror[path]?.placeholder ?? false;

  @override
  Future<List<StorageEntry>> cloudEntries(StoragePath folder) async => [
    for (final p in _below[folder] ?? const <StoragePath>{})
      if (_mirror[p]!.placeholder)
        StorageEntry(
          path: p,
          kind: EntryKind.pdf,
          size: _mirror[p]!.size,
          modified:
              _mirror[p]!.modified ??
              DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
          version: VersionToken(_mirror[p]!.remote ?? ''),
          availability: EntryAvailability.cloudOnly,
        ),
  ];

  @override
  Future<Set<StoragePath>> cachedCopiesIn(StoragePath folder) async => {
    for (final p in _below[folder] ?? const <StoragePath>{})
      if (!_mirror[p]!.placeholder) p,
  };

  @override
  Future<List<StoragePath>> cloudOnlyUnder(StoragePath folder) async => [
    for (final e in _mirror.entries)
      if (e.value.placeholder && e.key.isWithin(folder) && e.key != folder)
        e.key,
  ];

  // --- CloudFiles: done by the host ----------------------------------------------------

  @override
  Future<void> fetch(StoragePath path) =>
      connection.call('fetch', {'path': path.value});

  @override
  Future<void> evict(StoragePath path) =>
      connection.call('evict', {'path': path.value});

  @override
  Future<void> deleteCloudOnly(StoragePath path) =>
      connection.call('deleteCloud', {'path': path.value});

  @override
  Future<bool> refreshIfNewer(
    StoragePath path, {
    Duration timeout = const Duration(seconds: 4),
  }) async {
    try {
      final answer = await connection
          .call('refresh', {'path': path.value})
          .timeout(timeout + const Duration(seconds: 2));
      return answer['value'] == true;
    } on TimeoutException {
      return false;
    } on StorageException {
      return false;
    } on SyncHostError {
      return false;
    }
  }

  @override
  Stream<StorageChange> get changes => _changes.stream;

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    unawaited(_changes.close());
    unawaited(_progress.close());
  }
}

/// How far a sync run is: paths looked at, files transferred or deleted.
class SyncProgress {
  const SyncProgress(this.visited, this.changes);

  final int visited;
  final int changes;
}

class _Mirrored {
  const _Mirrored({
    required this.placeholder,
    required this.size,
    required this.modified,
    required this.remote,
  });

  final bool placeholder;
  final int size;
  final DateTime? modified;
  final String? remote;
}
