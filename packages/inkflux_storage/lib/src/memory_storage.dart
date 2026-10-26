// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// A storage that lives in memory, for tests and as the reference for the
/// interface.
library;

import 'dart:async';
import 'dart:typed_data';

import 'entry.dart';
import 'exceptions.dart';
import 'note_storage.dart';
import 'storage_path.dart';

/// The operations of [NoteStorage], for configuring failures.
enum StorageOperation {
  list,
  stat,
  read,
  write,
  createFolder,
  move,
  delete,
  watch,
}

/// A clock that only moves when told to.
class ManualClock {
  ManualClock([DateTime? start]) : _now = start ?? DateTime.utc(2026, 1, 1);

  DateTime _now;

  DateTime get now => _now;

  void advance(Duration d) => _now = _now.add(d);

  void set(DateTime t) => _now = t.toUtc();

  /// Lets an instance be passed where a `DateTime Function()` is expected.
  DateTime call() => _now;
}

class _Node {
  _Node.file(this.bytes, this.version, this.modified) : isFolder = false;

  _Node.folder(this.version, this.modified) : isFolder = true, bytes = null;

  final bool isFolder;
  Uint8List? bytes;
  VersionToken version;
  DateTime modified;
}

class _Failure {
  _Failure(this.error, this.operations, this.remaining);

  final StorageException error;
  final Set<StorageOperation> operations;
  int? remaining;
}

/// A complete in-memory [NoteStorage].
///
/// - Version tokens come from a counter (`v1`, `v2` ...), so tests can rely on
///   them.
/// - Times come from [clock]; pass a [ManualClock] to control them.
/// - [failWith] makes operations throw a chosen failure.
/// - [externalWrite], [externalDelete] and [externalMove] change content
///   as if another program had done it: they bypass failures and tokens
///   the app holds, and are reported by [watch] without an origin.
/// - [capabilities] can be set to imitate a remote backend.
///
/// Names are compared case-sensitively here.
class MemoryStorage implements NoteStorage {
  MemoryStorage({
    DateTime Function()? clock,
    this.capabilities = const StorageCapabilities(
      isRemote: false,
      supportsWatch: true,
      supportsVersionTokens: true,
      supportsServerTrash: false,
    ),
  }) : _clock = clock ?? ManualClock().call {
    _root = _Node.folder(_nextToken(), _clock());
  }

  final DateTime Function() _clock;

  @override
  final StorageCapabilities capabilities;

  late final _Node _root;
  final _nodes = <StoragePath, _Node>{};
  final _failures = <_Failure>[];
  final _changes = StreamController<StorageChange>.broadcast();
  int _counter = 0;

  VersionToken _nextToken() => VersionToken('v${++_counter}');

  // --- failures ---------------------------------------------------------

  /// Makes the given operations (all by default) throw [error], [times]
  /// times (until cleared by default).
  void failWith(
    StorageException error, {
    Set<StorageOperation>? on,
    int? times,
  }) => _failures.add(
    _Failure(error, on ?? StorageOperation.values.toSet(), times),
  );

  /// Every operation fails with `Offline`.
  void simulateOffline() => failWith(const Offline());

  /// Writes, new folders and moves fail with `NoSpace`.
  void simulateDiskFull() => failWith(
    const NoSpace(),
    on: {
      StorageOperation.write,
      StorageOperation.createFolder,
      StorageOperation.move,
    },
  );

  /// Removes all configured failures.
  void clearFailures() => _failures.clear();

  void _enter(StorageOperation op) {
    for (final f in _failures) {
      if (!f.operations.contains(op)) continue;
      final remaining = f.remaining;
      if (remaining != null) {
        f.remaining = remaining - 1;
        if (remaining - 1 <= 0) _failures.remove(f);
      }
      throw f.error;
    }
  }

  // --- helpers ----------------------------------------------------------

  _Node? _lookup(StoragePath path) => path.isRoot ? _root : _nodes[path];

  StorageEntry _entryOf(StoragePath path, _Node n) => StorageEntry(
    path: path,
    kind: n.isFolder ? EntryKind.folder : EntryKind.ofFileName(path.name),
    size: n.bytes?.length ?? 0,
    modified: n.modified,
    version: n.version,
  );

  _Node _requireFolder(StoragePath path) {
    final n = _lookup(path);
    if (n == null) throw NotFound(path.value, 'folder does not exist');
    if (!n.isFolder) throw InvalidPath(path.value, 'is a file, not a folder');
    return n;
  }

  void _folderChanged(StoragePath folder) {
    StoragePath? f = folder;
    while (f != null) {
      final n = _lookup(f);
      if (n != null) {
        n.version = _nextToken();
        n.modified = _clock().toUtc();
      }
      // With subtree tokens the change is visible in every folder above.
      f = capabilities.folderTokensCoverSubtree ? f.parent : null;
    }
  }

  void _emit(StorageChange change) {
    if (capabilities.supportsWatch && !_changes.isClosed) _changes.add(change);
  }

  bool _hasChildren(StoragePath folder) =>
      _nodes.keys.any((p) => p != folder && p.isWithin(folder));

  // --- NoteStorage ------------------------------------------------------

  @override
  Future<List<StorageEntry>> list(StoragePath folder) async {
    _enter(StorageOperation.list);
    _requireFolder(folder);
    final result = [
      for (final e in _nodes.entries)
        if (e.key.parent == folder) _entryOf(e.key, e.value),
    ]..sort((a, b) => a.name.compareTo(b.name));
    return result;
  }

  @override
  Future<StorageEntry?> stat(StoragePath path) async {
    _enter(StorageOperation.stat);
    final n = _lookup(path);
    return n == null ? null : _entryOf(path, n);
  }

  @override
  Future<StorageRead> read(StoragePath path) async {
    _enter(StorageOperation.read);
    final n = _lookup(path);
    if (n == null) throw NotFound(path.value);
    if (n.isFolder) throw InvalidPath(path.value, 'is a folder, not a file');
    return StorageRead(Uint8List.fromList(n.bytes!), n.version);
  }

  @override
  Future<VersionToken> write(
    StoragePath path,
    Uint8List bytes, {
    VersionToken? expected,
    bool overwrite = false,
    String? origin,
  }) async {
    _enter(StorageOperation.write);
    if (expected != null && overwrite) {
      throw ArgumentError('expected and overwrite exclude each other');
    }
    if (path.isRoot) throw InvalidPath(path.value, 'the root is a folder');
    _requireFolder(path.parent!);
    final existing = _nodes[path];
    if (existing != null && existing.isFolder) {
      throw AlreadyExists(path.value, 'a folder has this name');
    }
    if (expected != null) {
      if (existing == null || existing.version != expected) {
        throw StorageConflict(
          path.value,
          expected: expected,
          actual: existing?.version,
        );
      }
    } else if (existing != null && !overwrite) {
      throw AlreadyExists(path.value);
    }
    return _store(path, bytes, origin: origin);
  }

  VersionToken _store(StoragePath path, Uint8List bytes, {String? origin}) {
    final existed = _nodes.containsKey(path);
    final token = _nextToken();
    _nodes[path] = _Node.file(
      Uint8List.fromList(bytes),
      token,
      _clock().toUtc(),
    );
    // Subtree tokens also change when a file below is rewritten.
    if (!existed || capabilities.folderTokensCoverSubtree) {
      _folderChanged(path.parent!);
    }
    _emit(
      StorageChange(
        kind: existed ? ChangeKind.modified : ChangeKind.created,
        path: path,
        version: token,
        origin: origin,
      ),
    );
    return token;
  }

  @override
  Future<void> createFolder(StoragePath path, {String? origin}) async {
    _enter(StorageOperation.createFolder);
    if (path.isRoot) throw AlreadyExists(path.value, 'the root exists');
    _requireFolder(path.parent!);
    if (_nodes.containsKey(path)) throw AlreadyExists(path.value);
    _makeFolder(path, origin: origin);
  }

  void _makeFolder(StoragePath path, {String? origin}) {
    final node = _Node.folder(_nextToken(), _clock().toUtc());
    _nodes[path] = node;
    _folderChanged(path.parent!);
    _emit(
      StorageChange(
        kind: ChangeKind.created,
        path: path,
        version: node.version,
        origin: origin,
      ),
    );
  }

  @override
  Future<void> move(StoragePath from, StoragePath to, {String? origin}) async {
    _enter(StorageOperation.move);
    _doMove(from, to, origin: origin);
  }

  void _doMove(StoragePath from, StoragePath to, {String? origin}) {
    if (from.isRoot) throw InvalidPath(from.value, 'the root cannot be moved');
    final node = _nodes[from];
    if (node == null) throw NotFound(from.value);
    if (to.isRoot || to == from || _nodes.containsKey(to)) {
      throw AlreadyExists(to.value);
    }
    if (to.isWithin(from)) {
      throw InvalidPath(to.value, 'a folder cannot move into itself');
    }
    _requireFolder(to.parent!);
    final moved = [
      for (final p in _nodes.keys)
        if (p.isWithin(from)) p,
    ];
    for (final p in moved) {
      _nodes[p.rebase(from, to)] = _nodes.remove(p)!;
    }
    _folderChanged(from.parent!);
    if (to.parent != from.parent) _folderChanged(to.parent!);
    _emit(
      StorageChange(
        kind: ChangeKind.moved,
        path: to,
        oldPath: from,
        version: node.version,
        origin: origin,
      ),
    );
  }

  @override
  Future<void> deleteFile(StoragePath path, {String? origin}) async {
    _enter(StorageOperation.delete);
    final n = _lookup(path);
    if (n == null) throw NotFound(path.value);
    if (n.isFolder) throw InvalidPath(path.value, 'is a folder, not a file');
    _remove(path, origin: origin);
  }

  @override
  Future<void> deleteFolder(
    StoragePath path, {
    bool recursive = false,
    String? origin,
  }) async {
    _enter(StorageOperation.delete);
    if (path.isRoot) {
      throw InvalidPath(path.value, 'the root cannot be deleted');
    }
    final n = _nodes[path];
    if (n == null) throw NotFound(path.value);
    if (!n.isFolder) throw InvalidPath(path.value, 'is a file, not a folder');
    if (_hasChildren(path) && !recursive) throw FolderNotEmpty(path.value);
    _remove(path, origin: origin);
  }

  void _remove(StoragePath path, {String? origin}) {
    _nodes.removeWhere((p, _) => p.isWithin(path));
    _folderChanged(path.parent!);
    _emit(StorageChange(kind: ChangeKind.removed, path: path, origin: origin));
  }

  @override
  Stream<StorageChange> watch(StoragePath folder) {
    if (!capabilities.supportsWatch) {
      throw UnsupportedError('this storage cannot watch for changes');
    }
    try {
      _enter(StorageOperation.watch);
      _requireFolder(folder);
    } on StorageException catch (e) {
      return Stream.error(e);
    }
    return _changes.stream.where(
      (c) => c.path.isWithin(folder) || (c.oldPath?.isWithin(folder) ?? false),
    );
  }

  @override
  Future<void> close() => _changes.close();

  // --- changes behind the app's back --------------------------------------

  /// Writes a file as another program would: missing folders are created, an
  /// existing file is replaced, no token is checked. Reported without
  /// origin.
  void externalWrite(StoragePath path, Uint8List bytes) {
    if (path.isRoot) throw InvalidPath(path.value, 'the root is a folder');
    final missing = <StoragePath>[];
    for (var p = path.parent; p != null && !p.isRoot; p = p.parent) {
      if (!_nodes.containsKey(p)) missing.add(p);
    }
    for (final p in missing.reversed) {
      _makeFolder(p);
    }
    _store(path, bytes);
  }

  /// Deletes a file or a folder with its content, without any check.
  void externalDelete(StoragePath path) {
    if (_lookup(path) == null || path.isRoot) throw NotFound(path.value);
    _remove(path);
  }

  /// Moves or renames, without failures configured by [failWith].
  void externalMove(StoragePath from, StoragePath to) => _doMove(from, to);
}
