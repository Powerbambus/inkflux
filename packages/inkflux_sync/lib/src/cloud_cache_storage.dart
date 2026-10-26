// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

library;

import 'dart:async';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';

import 'cloud_files.dart';

/// The cache folder as the library should see it: the files in it, plus the
/// files that are on the server only.
///
/// - [list] and [stat] also return cloud-only files, with
///   `EntryAvailability.cloudOnly`; PDF files that are in the cache and known
///   to the server say `cachedCopy`.
/// - [read] of a cloud-only file downloads it first. It throws `Offline` if
///   that is not possible.
/// - Deleting a cloud-only file deletes it on the server; moving one (or a
///   folder that contains some) downloads it first.
class CloudCacheStorage implements NoteStorage {
  CloudCacheStorage({required this.inner, required this.files, this.onChanged});

  final NoteStorage inner;
  final CloudFiles files;

  /// Called after the user's own changes (a save, a new folder, a move, a
  /// deletion) went through, so that the sync can send them soon. Not called
  /// for downloads and for removing a download.
  final void Function(StoragePath path)? onChanged;

  @override
  StorageCapabilities get capabilities => inner.capabilities;

  @override
  Future<List<StorageEntry>> list(StoragePath folder) async {
    final entries = await inner.list(folder);
    final cached = await files.cachedCopiesIn(folder);
    final names = {for (final e in entries) e.name};
    return [
      for (final e in entries) _mark(cached, e),
      for (final c in await files.cloudEntries(folder))
        if (!names.contains(c.name)) c,
    ];
  }

  StorageEntry _mark(Set<StoragePath> cached, StorageEntry e) =>
      e.kind == EntryKind.pdf && cached.contains(e.path)
      ? e.withAvailability(EntryAvailability.cachedCopy)
      : e;

  @override
  Future<StorageEntry?> stat(StoragePath path) async {
    final found = await inner.stat(path);
    final parent = path.parent;
    if (parent == null) return found;
    if (found != null) {
      return found.kind == EntryKind.pdf
          ? _mark(await files.cachedCopiesIn(parent), found)
          : found;
    }
    for (final e in await files.cloudEntries(parent)) {
      if (e.path == path) return e;
    }
    return null;
  }

  @override
  Future<StorageRead> read(StoragePath path) async {
    if (await files.isCloudOnly(path)) await files.fetch(path);
    return inner.read(path);
  }

  Future<void> _refuseIfCloudOnly(StoragePath path) async {
    if (await files.isCloudOnly(path)) throw AlreadyExists(path.value);
  }

  @override
  Future<VersionToken> write(
    StoragePath path,
    Uint8List bytes, {
    VersionToken? expected,
    bool overwrite = false,
    String? origin,
  }) async {
    // A name that a cloud-only file has is taken, although nothing is here.
    if (!overwrite && expected == null) await _refuseIfCloudOnly(path);
    final version = await inner.write(
      path,
      bytes,
      expected: expected,
      overwrite: overwrite,
      origin: origin,
    );
    onChanged?.call(path);
    return version;
  }

  @override
  Future<void> createFolder(StoragePath path, {String? origin}) async {
    await inner.createFolder(path, origin: origin);
    onChanged?.call(path);
  }

  @override
  Future<void> move(StoragePath from, StoragePath to, {String? origin}) async {
    await _refuseIfCloudOnly(to);
    // Cloud-only files cannot move by moving a local file: get them first.
    for (final p in await files.cloudOnlyUnder(from)) {
      await files.fetch(p);
    }
    if (await files.isCloudOnly(from)) await files.fetch(from);
    await inner.move(from, to, origin: origin);
    onChanged?.call(from);
    onChanged?.call(to);
  }

  @override
  Future<void> deleteFile(StoragePath path, {String? origin}) async {
    if (await files.isCloudOnly(path)) return files.deleteCloudOnly(path);
    await inner.deleteFile(path, origin: origin);
    onChanged?.call(path);
  }

  @override
  Future<void> deleteFolder(
    StoragePath path, {
    bool recursive = false,
    String? origin,
  }) async {
    final cloud = await files.cloudOnlyUnder(path);
    if (cloud.isNotEmpty && !recursive) throw FolderNotEmpty(path.value);
    for (final p in cloud) {
      await files.deleteCloudOnly(p);
    }
    await inner.deleteFolder(path, recursive: recursive, origin: origin);
    onChanged?.call(path);
  }

  @override
  Stream<StorageChange> watch(StoragePath folder) {
    final controller = StreamController<StorageChange>();
    final subs = <StreamSubscription<StorageChange>>[];
    controller.onListen = () {
      subs.add(inner.watch(folder).listen(controller.add));
      subs.add(
        files.changes
            .where((c) => c.path.isWithin(folder))
            .listen(controller.add),
      );
    };
    controller.onCancel = () async {
      for (final s in subs) {
        await s.cancel();
      }
    };
    return controller.stream;
  }

  @override
  Future<void> close() async {
    files.dispose();
    await inner.close();
  }
}
