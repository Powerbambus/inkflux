// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';

/// What went through a [LimitedStorage]: calls by kind, and bytes read and
/// written.
class CallStats {
  final Map<String, int> calls = {};
  int bytesRead = 0;
  int bytesWritten = 0;

  int get total => calls.values.fold(0, (a, b) => a + b);

  CallStats copy() => CallStats()
    ..calls.addAll(calls)
    ..bytesRead = bytesRead
    ..bytesWritten = bytesWritten;

  /// What happened since [earlier], a copy taken before.
  CallStats since(CallStats earlier) {
    final d = CallStats()
      ..bytesRead = bytesRead - earlier.bytesRead
      ..bytesWritten = bytesWritten - earlier.bytesWritten;
    for (final e in calls.entries) {
      final n = e.value - (earlier.calls[e.key] ?? 0);
      if (n > 0) d.calls[e.key] = n;
    }
    return d;
  }
}

/// Lets only [limit] calls of [inner] run at the same time; the others wait in
/// order. The sync works on many files at once, and a server (or a phone's
/// file descriptors) should not see hundreds of requests together.
///
/// Only single calls hold a slot, never a whole task, so nothing can wait for
/// itself.
class LimitedStorage implements NoteStorage {
  LimitedStorage(this.inner, int limit) : assert(limit > 0), _free = limit;

  final NoteStorage inner;

  /// Counts of the calls made through this object.
  final stats = CallStats();
  int _free;
  final _waiting = Queue<Completer<void>>();

  /// How many calls are running or waiting. For tests.
  int get pending => _waiting.length;

  Future<T> _run<T>(String kind, Future<T> Function() call) async {
    stats.calls[kind] = (stats.calls[kind] ?? 0) + 1;
    if (_free == 0) {
      final slot = Completer<void>();
      _waiting.add(slot);
      await slot.future;
    } else {
      _free--;
    }
    try {
      return await call();
    } finally {
      if (_waiting.isEmpty) {
        _free++;
      } else {
        _waiting.removeFirst().complete(); // the slot passes on directly
      }
    }
  }

  @override
  StorageCapabilities get capabilities => inner.capabilities;

  @override
  Future<List<StorageEntry>> list(StoragePath folder) =>
      _run('list', () => inner.list(folder));

  @override
  Future<StorageEntry?> stat(StoragePath path) =>
      _run('stat', () => inner.stat(path));

  @override
  Future<StorageRead> read(StoragePath path) => _run('read', () async {
    final result = await inner.read(path);
    stats.bytesRead += result.bytes.length;
    return result;
  });

  @override
  Future<VersionToken> write(
    StoragePath path,
    Uint8List bytes, {
    VersionToken? expected,
    bool overwrite = false,
    String? origin,
  }) => _run('write', () {
    stats.bytesWritten += bytes.length;
    return inner.write(
      path,
      bytes,
      expected: expected,
      overwrite: overwrite,
      origin: origin,
    );
  });

  @override
  Future<void> createFolder(StoragePath path, {String? origin}) =>
      _run('mkdir', () => inner.createFolder(path, origin: origin));

  @override
  Future<void> move(StoragePath from, StoragePath to, {String? origin}) =>
      _run('move', () => inner.move(from, to, origin: origin));

  @override
  Future<void> deleteFile(StoragePath path, {String? origin}) =>
      _run('delete', () => inner.deleteFile(path, origin: origin));

  @override
  Future<void> deleteFolder(
    StoragePath path, {
    bool recursive = false,
    String? origin,
  }) => _run(
    'delete',
    () => inner.deleteFolder(path, recursive: recursive, origin: origin),
  );

  @override
  Stream<StorageChange> watch(StoragePath folder) => inner.watch(folder);

  @override
  Future<void> close() => inner.close();
}
