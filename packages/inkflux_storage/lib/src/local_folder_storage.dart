// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// [NoteStorage] for a folder on the local file system (uses `dart:io`).
///
/// # Guarantees and their limits
///
/// **Atomic writes.** Content is written to a temporary file in the same
/// folder (`.<name>.<unique>.inkflux-tmp`), flushed to disk, then renamed
/// over the target. A reader sees the old or the new file. A crash leaves at
/// most a stale temporary file; [cleanStaleTemporaryFiles] removes them, and
/// `list` never shows them.
///
/// **The check and the rename are two steps.** `dart:io` has no atomic
/// "rename unless it exists" and no compare-and-swap. `write` compares the
/// expected token (or checks that the file is absent) right before the
/// rename, but another program that changes the file in the microseconds
/// between check and rename is overwritten without notice. This window cannot
/// be closed with `dart:io`; it is small and needs a writer that hits that
/// exact moment.
///
/// **Version tokens** are made from the modification time (microseconds) and
/// the size: `<mtime>:<size>`. They are weak: an edit that keeps the size
/// and lands in the same timestamp tick (FAT has 2 s, many Android file
/// systems 1 s or 1 ms), or a tool that restores the old modification time
/// (`rsync -t`, `git checkout`, `touch -r`), is not noticed. Equal tokens
/// therefore mean "very probably unchanged", different tokens mean "changed".
/// A folder's token is its modification time; it changes when entries are
/// added, removed or renamed in it.
///
/// **Paths cannot leave the root.** A path is checked after resolving
/// symbolic links; a link that points outside the root is refused
/// (`PermissionDenied`) when it is used and left out of `list`.
///
/// **Watching** (see [watch]) is debounced and works from file system
/// notifications:
/// - Linux: inotify, one watch per folder (`dart:io` has no recursive watch
///   there). The kernel limit `fs.inotify.max_user_watches` (often 8192 to
///   524288) bounds the number of folders; when it is exceeded the stream
///   fails with `Unavailable`. Events can be lost when many files change at
///   once (queue overflow). A folder moved from one watched folder into
///   another by someone else is reported as a removal and a creation.
/// - macOS and Windows: one recursive watcher; events can be coalesced or
///   reordered, and moves are reported as a removal and a creation.
/// - Android: inotify as on Linux. Watching works only inside the app's own
///   directories; folders reached through the system file access (Storage
///   Access Framework) are not paths and are not supported by this class.
///   Some devices deliver no events for changes by other apps; callers should
///   also refresh when the app comes to the foreground.
/// - Network and FUSE file systems (NFS, SMB, cloud mounts) often deliver no
///   events for changes by other machines.
/// Changes the app makes itself carry the `origin` tag it passed (recognised
/// by the token of the write for files); everything else has no origin.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'entry.dart';
import 'exceptions.dart';
import 'note_storage.dart';
import 'storage_path.dart';

/// Suffix of temporary files written by [LocalFolderStorage].
const temporaryFileSuffix = '.inkflux-tmp';

/// Thrown by a test hook to imitate a crash. [LocalFolderStorage] leaves its
/// temporary file in place, as a crash would.
class SimulatedCrash implements Exception {
  const SimulatedCrash([this.message = 'simulated crash']);

  final String message;

  @override
  String toString() => 'SimulatedCrash: $message';
}

/// Points inside `write` where a test can stop the operation.
enum LocalWriteStage {
  /// The temporary file is complete and flushed; the target is untouched.
  afterTemporaryFile,

  /// The conflict check passed; the rename follows.
  beforeRename,
}

bool _isTemporaryName(String name) => name.endsWith(temporaryFileSuffix);

/// Writes [bytes] to [path] atomically (temporary file, flush, rename). The
/// folder of [path] must exist. A failure leaves an existing file as it was.
Future<void> writeFileAtomically(String path, Uint8List bytes) async {
  final target = File(path);
  final tmp = File(_temporaryPathFor(path));
  try {
    final raf = await tmp.open(mode: FileMode.writeOnly);
    try {
      await raf.writeFrom(bytes);
      await raf.flush();
    } finally {
      await raf.close();
    }
    await tmp.rename(target.path);
  } catch (_) {
    try {
      if (await tmp.exists()) await tmp.delete();
    } on FileSystemException {
      // The original error is the one that matters.
    }
    rethrow;
  }
}

final _random = Random.secure();
int _counter = 0;

String _temporaryPathFor(String targetPath) {
  final sep = Platform.pathSeparator;
  final slash = targetPath.lastIndexOf(sep);
  final dir = slash < 0 ? '' : targetPath.substring(0, slash + 1);
  final name = slash < 0 ? targetPath : targetPath.substring(slash + 1);
  final unique = '${_random.nextInt(1 << 32).toRadixString(36)}-${++_counter}';
  return '$dir.$name.$unique$temporaryFileSuffix';
}

class _Known {
  const _Known(this.isFolder, this.token);

  final bool isFolder;
  final String token;
}

enum _OwnKind { written, folderCreated, removed, moved }

class _Own {
  _Own(this.kind, this.origin, this.expires, {this.token, this.oldPath});

  final _OwnKind kind;
  final String origin;
  final DateTime expires;
  final String? token;
  final String? oldPath;
}

/// A [NoteStorage] backed by a directory.
class LocalFolderStorage implements NoteStorage {
  /// Uses the directory at [rootPath], which must exist. Symbolic links in
  /// the root path are resolved once, here.
  LocalFolderStorage(
    String rootPath, {
    this.watchDebounce = const Duration(milliseconds: 100),
    this.testHook,
  }) : _root = _resolveRoot(rootPath);

  static String _resolveRoot(String rootPath) {
    try {
      return Directory(rootPath).resolveSymbolicLinksSync();
    } on FileSystemException {
      throw NotFound(rootPath, 'the storage folder does not exist');
    }
  }

  final String _root;

  /// Quiet time after the last file system event before changes are
  /// reported.
  final Duration watchDebounce;

  /// Called at the stages of [LocalWriteStage]; may throw to stop the write.
  /// For tests.
  final FutureOr<void> Function(LocalWriteStage stage, StoragePath path)?
  testHook;

  final _own = <String, _Own>{};

  /// The absolute, link-free path of the root.
  String get rootPath => _root;

  @override
  StorageCapabilities get capabilities => const StorageCapabilities(
    isRemote: false,
    supportsWatch: true,
    supportsVersionTokens: true,
    supportsServerTrash: false,
  );

  // --- paths ------------------------------------------------------------

  String _abs(StoragePath p) => p.isRoot
      ? _root
      : '$_root${Platform.pathSeparator}${p.segments.join(Platform.pathSeparator)}';

  StoragePath _rel(String absolute) {
    if (absolute == _root) return StoragePath.root;
    final tail = absolute.substring(_root.length + 1);
    return StoragePath.parse(tail.split(Platform.pathSeparator).join('/'));
  }

  bool _insideRoot(String resolved) =>
      resolved == _root ||
      resolved.startsWith('$_root${Platform.pathSeparator}');

  /// Throws [PermissionDenied] if [p] would leave the root through a link.
  void _checkEscape(StoragePath p) {
    if (p.isRoot) return;
    final abs = _abs(p);
    final parent = p.parent!;
    if (!parent.isRoot) {
      final String resolvedParent;
      try {
        resolvedParent = Directory(_abs(parent)).resolveSymbolicLinksSync();
      } on FileSystemException {
        return; // missing parent: the caller reports NotFound
      }
      if (!_insideRoot(resolvedParent)) {
        throw PermissionDenied(p.value, 'the path leaves the storage root');
      }
    }
    if (FileSystemEntity.typeSync(abs, followLinks: false) ==
        FileSystemEntityType.link) {
      try {
        final target = File(abs).resolveSymbolicLinksSync();
        if (!_insideRoot(target)) {
          throw PermissionDenied(p.value, 'the link leaves the storage root');
        }
      } on FileSystemException {
        // A dangling link: it points nowhere, and so not outside either.
      }
    }
  }

  // --- errors -----------------------------------------------------------

  StorageException _map(FileSystemException e, StoragePath p) {
    final code = e.osError?.errorCode;
    switch (code) {
      case 2 || 3: // ENOENT, ERROR_PATH_NOT_FOUND
        return NotFound(p.value);
      case 17 || 80 || 183: // EEXIST, ERROR_FILE_EXISTS, ERROR_ALREADY_EXISTS
        return AlreadyExists(p.value);
      case 1 || 5 || 13 || 30: // EPERM, ACCESS_DENIED, EACCES, EROFS
        return PermissionDenied(p.value);
      case 28 || 112 || 122: // ENOSPC, ERROR_DISK_FULL, EDQUOT
        return const NoSpace();
      case 20 || 21 || 267: // ENOTDIR, EISDIR, ERROR_DIRECTORY
        return InvalidPath(p.value, 'wrong kind of entry');
      case 39 || 66 || 145: // ENOTEMPTY (Linux, macOS), ERROR_DIR_NOT_EMPTY
        return FolderNotEmpty(p.value);
      default:
        return Unavailable('${e.message} (${e.osError?.message ?? 'no code'})');
    }
  }

  Future<T> _guard<T>(StoragePath p, Future<T> Function() body) async {
    try {
      return await body();
    } on FileSystemException catch (e) {
      throw _map(e, p);
    }
  }

  // --- tokens and entries -----------------------------------------------

  String _fileToken(FileStat s) =>
      '${s.modified.microsecondsSinceEpoch}:${s.size}';

  String _folderToken(FileStat s) => 'd${s.modified.microsecondsSinceEpoch}';

  VersionToken _tokenOf(FileStat s) => VersionToken(
    s.type == FileSystemEntityType.directory ? _folderToken(s) : _fileToken(s),
  );

  StorageEntry? _entryOf(StoragePath p, FileStat s) {
    switch (s.type) {
      case FileSystemEntityType.directory:
        return StorageEntry(
          path: p,
          kind: EntryKind.folder,
          size: 0,
          modified: s.modified.toUtc(),
          version: _tokenOf(s),
        );
      case FileSystemEntityType.file:
        return StorageEntry(
          path: p,
          kind: EntryKind.ofFileName(p.name),
          size: s.size,
          modified: s.modified.toUtc(),
          version: _tokenOf(s),
        );
      default:
        return null;
    }
  }

  // --- NoteStorage ------------------------------------------------------

  @override
  Future<List<StorageEntry>> list(StoragePath folder) =>
      _guard(folder, () async {
        _checkEscape(folder);
        final dir = Directory(_abs(folder));
        final type = await FileSystemEntity.type(dir.path);
        if (type == FileSystemEntityType.notFound) throw NotFound(folder.value);
        if (type != FileSystemEntityType.directory) {
          throw InvalidPath(folder.value, 'is a file, not a folder');
        }
        final entries = <StorageEntry>[];
        // The stats of a big folder are asked for in groups, not one after the
        // other: every one is a round trip to the file system's thread, which
        // adds up on a phone.
        final found = <FileSystemEntity>[];
        await for (final e in dir.list(followLinks: false)) {
          final name = e.path.substring(
            e.path.lastIndexOf(Platform.pathSeparator) + 1,
          );
          if (!_isTemporaryName(name)) found.add(e);
        }
        Future<StorageEntry?> entryOf(FileSystemEntity e) async {
          final name = e.path.substring(
            e.path.lastIndexOf(Platform.pathSeparator) + 1,
          );
          try {
            final child = folder.isRoot
                ? StoragePath.parse(name)
                : folder.join(name);
            if (e is Link) {
              final target = await File(e.path).resolveSymbolicLinks();
              if (!_insideRoot(target)) return null;
            }
            return _entryOf(child, await FileStat.stat(e.path));
          } on FileSystemException {
            // Gone between listing and stat, or a dangling link: not listed.
            return null;
          } on InvalidPath {
            // A name that is not a valid StoragePath (for example with a
            // backslash on Linux) cannot be addressed; it is not listed.
            return null;
          }
        }

        const group = 32;
        for (var i = 0; i < found.length; i += group) {
          final batch = found.sublist(
            i,
            i + group > found.length ? found.length : i + group,
          );
          for (final entry in await Future.wait(batch.map(entryOf))) {
            if (entry != null) entries.add(entry);
          }
        }
        return entries;
      });

  @override
  Future<StorageEntry?> stat(StoragePath path) => _guard(path, () async {
    _checkEscape(path);
    final s = await FileStat.stat(_abs(path));
    return _entryOf(path, s);
  });

  @override
  Future<StorageRead> read(StoragePath path) => _guard(path, () async {
    _checkEscape(path);
    final file = File(_abs(path));
    final type = await FileSystemEntity.type(file.path);
    if (type == FileSystemEntityType.notFound) throw NotFound(path.value);
    if (type == FileSystemEntityType.directory) {
      throw InvalidPath(path.value, 'is a folder, not a file');
    }
    // The bytes and the token must belong together: read again if the file
    // changed while it was read. If it keeps changing, the older token is
    // returned, so that a later write with it ends as a conflict.
    late Uint8List bytes;
    late FileStat before;
    for (var attempt = 0; attempt < 5; attempt++) {
      before = await file.stat();
      bytes = await file.readAsBytes();
      final after = await file.stat();
      if (_fileToken(before) == _fileToken(after)) break;
    }
    return StorageRead(bytes, _tokenOf(before));
  });

  @override
  Future<VersionToken> write(
    StoragePath path,
    Uint8List bytes, {
    VersionToken? expected,
    bool overwrite = false,
    String? origin,
  }) async {
    if (expected != null && overwrite) {
      throw ArgumentError('expected and overwrite exclude each other');
    }
    if (path.isRoot) throw InvalidPath(path.value, 'the root is a folder');
    final target = _abs(path);
    final tmp = File(_temporaryPathFor(target));
    var cleanUp = true;
    try {
      return await _guard(path, () async {
        _checkEscape(path);
        await _checkWriteTarget(path, expected, overwrite);

        final raf = await tmp.open(mode: FileMode.writeOnly);
        try {
          await raf.writeFrom(bytes);
          await raf.flush();
        } finally {
          await raf.close();
        }
        await testHook?.call(LocalWriteStage.afterTemporaryFile, path);

        // Check again as late as possible (see the class comment).
        await _checkWriteTarget(path, expected, overwrite);
        await testHook?.call(LocalWriteStage.beforeRename, path);
        await tmp.rename(target);

        final token = _tokenOf(await FileStat.stat(target));
        _remember(
          path.value,
          _Own(_OwnKind.written, origin ?? '', _expiry(), token: token.value),
          origin,
        );
        return token;
      });
    } on SimulatedCrash {
      cleanUp = false; // a crash cleans nothing up
      rethrow;
    } finally {
      if (cleanUp) {
        try {
          if (await tmp.exists()) await tmp.delete();
        } on FileSystemException {
          // Best effort: [cleanStaleTemporaryFiles] gets it later.
        }
      }
    }
  }

  Future<void> _checkWriteTarget(
    StoragePath path,
    VersionToken? expected,
    bool overwrite,
  ) async {
    final parent = path.parent!;
    final parentType = await FileSystemEntity.type(_abs(parent));
    if (parentType == FileSystemEntityType.notFound) {
      throw NotFound(parent.value, 'folder does not exist');
    }
    if (parentType != FileSystemEntityType.directory) {
      throw InvalidPath(parent.value, 'is a file, not a folder');
    }
    final s = await FileStat.stat(_abs(path));
    final exists = s.type != FileSystemEntityType.notFound;
    if (s.type == FileSystemEntityType.directory) {
      throw AlreadyExists(path.value, 'a folder has this name');
    }
    if (expected != null) {
      if (!exists || _tokenOf(s) != expected) {
        throw StorageConflict(
          path.value,
          expected: expected,
          actual: exists ? _tokenOf(s) : null,
        );
      }
    } else if (exists && !overwrite) {
      throw AlreadyExists(path.value);
    }
  }

  @override
  Future<void> createFolder(StoragePath path, {String? origin}) =>
      _guard(path, () async {
        if (path.isRoot) throw AlreadyExists(path.value, 'the root exists');
        _checkEscape(path);
        final parentType = await FileSystemEntity.type(_abs(path.parent!));
        if (parentType == FileSystemEntityType.notFound) {
          throw NotFound(path.parent!.value, 'folder does not exist');
        }
        if (parentType != FileSystemEntityType.directory) {
          throw InvalidPath(path.parent!.value, 'is a file, not a folder');
        }
        if (await FileSystemEntity.type(_abs(path), followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw AlreadyExists(path.value);
        }
        await Directory(_abs(path)).create();
        _remember(
          path.value,
          _Own(_OwnKind.folderCreated, origin ?? '', _expiry()),
          origin,
        );
      });

  @override
  Future<void> move(StoragePath from, StoragePath to, {String? origin}) =>
      _guard(from, () async {
        if (from.isRoot) {
          throw InvalidPath(from.value, 'the root cannot be moved');
        }
        _checkEscape(from);
        final fromType = await FileSystemEntity.type(
          _abs(from),
          followLinks: false,
        );
        if (fromType == FileSystemEntityType.notFound) {
          throw NotFound(from.value);
        }
        if (to.isRoot || to == from) throw AlreadyExists(to.value);
        if (to.isWithin(from)) {
          throw InvalidPath(to.value, 'a folder cannot move into itself');
        }
        _checkEscape(to);
        final toParent = await FileSystemEntity.type(_abs(to.parent!));
        if (toParent == FileSystemEntityType.notFound) {
          throw NotFound(to.parent!.value, 'folder does not exist');
        }
        if (toParent != FileSystemEntityType.directory) {
          throw InvalidPath(to.parent!.value, 'is a file, not a folder');
        }
        final toType = await FileSystemEntity.type(
          _abs(to),
          followLinks: false,
        );
        if (toType != FileSystemEntityType.notFound) {
          // On a case-insensitive file system a rename that only changes the
          // case finds the entry under the new name: it is the same entry.
          final sameEntry =
              from.value.toLowerCase() == to.value.toLowerCase() &&
              await FileSystemEntity.identical(_abs(from), _abs(to));
          if (!sameEntry) throw AlreadyExists(to.value);
        }
        if (fromType == FileSystemEntityType.directory) {
          await Directory(_abs(from)).rename(_abs(to));
        } else if (fromType == FileSystemEntityType.link) {
          await Link(_abs(from)).rename(_abs(to));
        } else {
          await File(_abs(from)).rename(_abs(to));
        }
        _remember(
          to.value,
          _Own(_OwnKind.moved, origin ?? '', _expiry(), oldPath: from.value),
          origin,
        );
      });

  @override
  Future<void> deleteFile(StoragePath path, {String? origin}) => _guard(
    path,
    () async {
      if (path.isRoot) throw InvalidPath(path.value, 'the root is a folder');
      _checkEscape(path);
      final type = await FileSystemEntity.type(_abs(path), followLinks: false);
      if (type == FileSystemEntityType.notFound) throw NotFound(path.value);
      if (type == FileSystemEntityType.directory) {
        throw InvalidPath(path.value, 'is a folder, not a file');
      }
      if (type == FileSystemEntityType.link &&
          await FileSystemEntity.isDirectory(_abs(path))) {
        throw InvalidPath(path.value, 'is a folder, not a file');
      }
      await File(_abs(path)).delete();
      _remember(
        path.value,
        _Own(_OwnKind.removed, origin ?? '', _expiry()),
        origin,
      );
    },
  );

  @override
  Future<void> deleteFolder(
    StoragePath path, {
    bool recursive = false,
    String? origin,
  }) => _guard(path, () async {
    if (path.isRoot) {
      throw InvalidPath(path.value, 'the root cannot be deleted');
    }
    _checkEscape(path);
    final type = await FileSystemEntity.type(_abs(path), followLinks: false);
    if (type == FileSystemEntityType.notFound) throw NotFound(path.value);
    if (type != FileSystemEntityType.directory) {
      throw InvalidPath(path.value, 'is a file, not a folder');
    }
    final dir = Directory(_abs(path));
    if (!recursive && !await dir.list().isEmpty) {
      throw FolderNotEmpty(path.value);
    }
    await dir.delete(recursive: recursive);
    _remember(
      path.value,
      _Own(_OwnKind.removed, origin ?? '', _expiry()),
      origin,
    );
  });

  @override
  Future<void> close() async {
    for (final w in List.of(_watches)) {
      await w.stop();
    }
  }

  // --- maintenance ------------------------------------------------------

  /// Deletes temporary files left by crashed writes that are older than
  /// [olderThan]. Returns how many were removed. Call it when the storage is
  /// opened.
  Future<int> cleanStaleTemporaryFiles({
    Duration olderThan = const Duration(hours: 1),
  }) async {
    var removed = 0;
    final limit = DateTime.now().subtract(olderThan);
    Future<void> walk(Directory dir) async {
      try {
        await for (final e in dir.list(followLinks: false)) {
          if (e is Directory) {
            await walk(e);
          } else if (e is File &&
              _isTemporaryName(
                e.path.substring(
                  e.path.lastIndexOf(Platform.pathSeparator) + 1,
                ),
              )) {
            final stat = await e.stat();
            if (!stat.modified.isAfter(limit)) {
              await e.delete();
              removed++;
            }
          }
        }
      } on FileSystemException {
        // A folder that vanished or cannot be read is skipped.
      }
    }

    await walk(Directory(_root));
    return removed;
  }

  // --- own changes ------------------------------------------------------

  DateTime _expiry() => DateTime.now().add(const Duration(seconds: 5));

  void _remember(String key, _Own own, String? origin) {
    if (origin == null) return;
    final now = DateTime.now();
    _own.removeWhere((_, o) => o.expires.isBefore(now));
    _own[key] = own;
  }

  String? _originOf(
    StoragePath path,
    ChangeKind kind, {
    String? token,
    StoragePath? oldPath,
    required bool isFolder,
  }) {
    final own = _own[path.value];
    if (own == null || own.expires.isBefore(DateTime.now())) return null;
    final ok = switch (kind) {
      ChangeKind.created || ChangeKind.modified =>
        isFolder
            ? own.kind == _OwnKind.folderCreated
            : own.kind == _OwnKind.written && own.token == token,
      ChangeKind.removed => own.kind == _OwnKind.removed,
      ChangeKind.moved =>
        own.kind == _OwnKind.moved && own.oldPath == oldPath?.value,
    };
    return ok ? own.origin : null;
  }

  // --- watching -----------------------------------------------------------

  final _watches = <_FolderWatch>[];

  @override
  Stream<StorageChange> watch(StoragePath folder) {
    late final _FolderWatch w;
    final controller = StreamController<StorageChange>(
      onListen: () => w.start(),
      onCancel: () => w.stop(),
    );
    w = _FolderWatch(this, folder, controller);
    return controller.stream;
  }
}

/// The state of one [LocalFolderStorage.watch] subscription.
class _FolderWatch {
  _FolderWatch(this._storage, this._folder, this._controller);

  final LocalFolderStorage _storage;
  final StoragePath _folder;
  final StreamController<StorageChange> _controller;

  final _known = <String, _Known>{};
  final _dirty = <String>{};
  final _moves = <(String, String)>[];
  final _subs = <String, StreamSubscription<FileSystemEvent>>{};
  Timer? _timer;
  bool _flushing = false;
  bool _again = false;
  bool _stopped = false;

  // dart:io has no recursive watch on Linux (and Android).
  bool get _perFolder => Platform.isLinux || Platform.isAndroid;

  Future<void> start() async {
    _storage._watches.add(this);
    try {
      _storage._checkEscape(_folder);
      final type = await FileSystemEntity.type(_storage._abs(_folder));
      if (type == FileSystemEntityType.notFound) {
        throw NotFound(_folder.value, 'folder does not exist');
      }
      if (type != FileSystemEntityType.directory) {
        throw InvalidPath(_folder.value, 'is a file, not a folder');
      }
      // Watch first, then scan, so that nothing in between is lost.
      if (_perFolder) {
        await _watchTree(_storage._abs(_folder));
      } else {
        _addWatcher(_storage._abs(_folder), recursive: true);
      }
      await _scan(_storage._abs(_folder));
    } on StorageException catch (e) {
      _fail(e);
    } on FileSystemException catch (e) {
      _fail(_storage._map(e, _folder));
    }
  }

  void _fail(StorageException e) {
    if (_stopped) return;
    _controller.addError(e);
  }

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _timer?.cancel();
    for (final s in _subs.values) {
      await s.cancel();
    }
    _subs.clear();
    _storage._watches.remove(this);
    if (!_controller.isClosed) await _controller.close();
  }

  void _addWatcher(String dir, {required bool recursive}) {
    if (_subs.containsKey(dir)) return;
    try {
      _subs[dir] = Directory(dir)
          .watch(recursive: recursive)
          .listen(
            _onEvent,
            onError: (Object e) =>
                _fail(Unavailable('the file system watcher failed: $e')),
          );
    } on FileSystemException catch (e) {
      // For example the inotify watch limit.
      _fail(
        Unavailable(
          'cannot watch $dir: ${e.message} (${e.osError?.message ?? ''})',
        ),
      );
    }
  }

  Future<void> _watchTree(String dir) async {
    _addWatcher(dir, recursive: false);
    try {
      await for (final e in Directory(dir).list(followLinks: false)) {
        if (e is Directory) await _watchTree(e.path);
      }
    } on FileSystemException {
      // The folder vanished while scanning.
    }
  }

  /// Records the current state of the tree below [dir] without reporting it.
  Future<void> _scan(String dir) async {
    try {
      await for (final e in Directory(dir).list(followLinks: false)) {
        final name = e.path.substring(
          e.path.lastIndexOf(Platform.pathSeparator) + 1,
        );
        if (_isTemporaryName(name)) continue;
        final stat = await FileStat.stat(e.path);
        final isDir = stat.type == FileSystemEntityType.directory;
        if (stat.type == FileSystemEntityType.notFound) continue;
        _known[_storage._rel(e.path).value] = _Known(
          isDir,
          _storage._tokenOf(stat).value,
        );
        if (e is Directory) await _scan(e.path);
      }
    } on FileSystemException {
      // The folder vanished while scanning.
    } on InvalidPath {
      // Not an addressable name.
    }
  }

  bool _isTemporary(String path) => _isTemporaryName(
    path.substring(path.lastIndexOf(Platform.pathSeparator) + 1),
  );

  void _onEvent(FileSystemEvent e) {
    if (_stopped) return;
    try {
      final destination = e is FileSystemMoveEvent ? e.destination : null;
      if (destination != null) {
        // A write renames its temporary file onto the target: the temporary
        // name is the source of the move, the target is what changed.
        if (!_isTemporary(destination)) {
          _dirty.add(_storage._rel(destination).value);
          if (!_isTemporary(e.path)) {
            _dirty.add(_storage._rel(e.path).value);
            _moves.add((
              _storage._rel(e.path).value,
              _storage._rel(destination).value,
            ));
          }
        } else if (!_isTemporary(e.path)) {
          _dirty.add(_storage._rel(e.path).value);
        }
      } else if (!_isTemporary(e.path)) {
        _dirty.add(_storage._rel(e.path).value);
      }
    } on InvalidPath {
      return;
    }
    if (_dirty.isEmpty) return;
    _timer?.cancel();
    _timer = Timer(_storage.watchDebounce, _flush);
  }

  Future<void> _flush() async {
    if (_stopped) return;
    if (_flushing) {
      _again = true;
      return;
    }
    _flushing = true;
    try {
      do {
        _again = false;
        await _process();
      } while (_again && !_stopped);
    } finally {
      _flushing = false;
    }
  }

  bool _inScope(StoragePath p) => p.isWithin(_folder) && p != _folder;

  void _emit(StorageChange c) {
    if (_stopped || _controller.isClosed) return;
    if (_inScope(c.path) || (c.oldPath != null && _inScope(c.oldPath!))) {
      _controller.add(c);
    }
  }

  Future<void> _process() async {
    final dirty = _dirty.toList()..sort();
    final moves = List.of(_moves);
    _dirty.clear();
    _moves.clear();

    final changes = <StorageChange>[];

    // 1. Moves that the platform reported as such.
    for (final (from, to) in moves) {
      final fromPath = StoragePath.parse(from);
      final toPath = StoragePath.parse(to);
      final stat = await FileStat.stat(_storage._abs(toPath));
      if (!_known.containsKey(from) ||
          stat.type == FileSystemEntityType.notFound) {
        continue;
      }
      _rebase(from, to);
      dirty
        ..remove(from)
        ..remove(to);
      final isDir = stat.type == FileSystemEntityType.directory;
      changes.add(
        StorageChange(
          kind: ChangeKind.moved,
          path: toPath,
          oldPath: fromPath,
          version: _storage._tokenOf(stat),
          origin: _storage._originOf(
            toPath,
            ChangeKind.moved,
            oldPath: fromPath,
            isFolder: isDir,
          ),
        ),
      );
      if (isDir && _perFolder) await _watchTree(_storage._abs(toPath));
    }

    // 2. Everything else, by comparing with what is known.
    final removed = <String>[];
    final created = <(StoragePath, FileStat)>[];
    final modified = <(StoragePath, FileStat)>[];
    for (final rel in dirty) {
      final path = StoragePath.parse(rel);
      final stat = await FileStat.stat(_storage._abs(path));
      final known = _known[rel];
      if (stat.type == FileSystemEntityType.notFound) {
        if (known != null) removed.add(rel);
        continue;
      }
      final isDir = stat.type == FileSystemEntityType.directory;
      final token = _storage._tokenOf(stat).value;
      if (known == null) {
        created.add((path, stat));
        _known[rel] = _Known(isDir, token);
        if (isDir) await _discover(path, created);
      } else if (!isDir && known.token != token) {
        modified.add((path, stat));
        _known[rel] = _Known(false, token);
      } else if (isDir) {
        _known[rel] = _Known(true, token);
      }
    }

    // Only the top removed folder of a removed tree is reported.
    final removedSet = removed.toSet();
    final topRemoved = [
      for (final r in removed)
        if (!_hasRemovedAncestor(r, removedSet)) r,
    ];
    for (final r in removed) {
      _known.remove(r);
      _known.removeWhere((k, _) => k.startsWith('$r/'));
    }

    // An own move that arrived as removal + creation is one move.
    final handledRemoved = <String>{};
    final handledCreated = <String>{};
    for (final (path, stat) in created) {
      final own = _storage._own[path.value];
      if (own != null &&
          own.kind == _OwnKind.moved &&
          own.expires.isAfter(DateTime.now()) &&
          topRemoved.contains(own.oldPath)) {
        handledRemoved.add(own.oldPath!);
        handledCreated.add(path.value);
        final old = StoragePath.parse(own.oldPath!);
        changes.add(
          StorageChange(
            kind: ChangeKind.moved,
            path: path,
            oldPath: old,
            version: _storage._tokenOf(stat),
            origin: own.origin,
          ),
        );
      }
    }

    for (final (path, stat) in created) {
      if (handledCreated.contains(path.value)) continue;
      final isDir = stat.type == FileSystemEntityType.directory;
      final token = _storage._tokenOf(stat);
      changes.add(
        StorageChange(
          kind: ChangeKind.created,
          path: path,
          version: token,
          origin: _storage._originOf(
            path,
            ChangeKind.created,
            token: token.value,
            isFolder: isDir,
          ),
        ),
      );
      if (isDir && _perFolder) await _watchTree(_storage._abs(path));
    }
    for (final (path, stat) in modified) {
      final token = _storage._tokenOf(stat);
      changes.add(
        StorageChange(
          kind: ChangeKind.modified,
          path: path,
          version: token,
          origin: _storage._originOf(
            path,
            ChangeKind.modified,
            token: token.value,
            isFolder: false,
          ),
        ),
      );
    }
    for (final r in topRemoved) {
      if (handledRemoved.contains(r)) continue;
      final path = StoragePath.parse(r);
      changes.add(
        StorageChange(
          kind: ChangeKind.removed,
          path: path,
          origin: _storage._originOf(path, ChangeKind.removed, isFolder: false),
        ),
      );
    }

    // Stop watching folders that are gone.
    for (final dir in _subs.keys.toList()) {
      if (!await Directory(dir).exists()) {
        await _subs.remove(dir)?.cancel();
      }
    }

    // Report in a stable order: moves and removals first, then the rest by
    // path, so that a folder comes before its content.
    changes.sort(
      (a, b) => _rank(a).compareTo(_rank(b)) != 0
          ? _rank(a).compareTo(_rank(b))
          : a.path.value.compareTo(b.path.value),
    );
    for (final c in changes) {
      _emit(c);
    }
  }

  int _rank(StorageChange c) => switch (c.kind) {
    ChangeKind.moved => 0,
    ChangeKind.removed => 1,
    ChangeKind.created => 2,
    ChangeKind.modified => 3,
  };

  bool _hasRemovedAncestor(String path, Set<String> removed) {
    var p = StoragePath.parse(path).parent;
    while (p != null && !p.isRoot) {
      if (removed.contains(p.value)) return true;
      p = p.parent;
    }
    return false;
  }

  void _rebase(String from, String to) {
    final moved = {
      for (final e in _known.entries)
        if (e.key == from || e.key.startsWith('$from/')) e.key: e.value,
    };
    for (final k in moved.keys) {
      _known.remove(k);
    }
    moved.forEach((k, v) => _known['$to${k.substring(from.length)}'] = v);
  }

  /// A folder that appeared with content: report the content too.
  Future<void> _discover(
    StoragePath dir,
    List<(StoragePath, FileStat)> created,
  ) async {
    try {
      await for (final e in Directory(
        _storage._abs(dir),
      ).list(followLinks: false)) {
        final name = e.path.substring(
          e.path.lastIndexOf(Platform.pathSeparator) + 1,
        );
        if (_isTemporaryName(name)) continue;
        final rel = _storage._rel(e.path);
        if (_known.containsKey(rel.value)) continue;
        final stat = await FileStat.stat(e.path);
        if (stat.type == FileSystemEntityType.notFound) continue;
        _known[rel.value] = _Known(
          stat.type == FileSystemEntityType.directory,
          _storage._tokenOf(stat).value,
        );
        created.add((rel, stat));
        if (e is Directory) await _discover(rel, created);
      }
    } on FileSystemException {
      // Gone again.
    } on InvalidPath {
      // Not addressable.
    }
  }
}
