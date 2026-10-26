// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the last sync knew about each path.
library;

import 'dart:convert';

import 'package:inkflux_storage/inkflux_storage.dart';

/// The state of one path at the end of the last successful sync of it.
final class SyncRecord {
  const SyncRecord({
    required this.kind,
    this.local,
    this.remote,
    this.size,
    this.modified,
  });

  final EntryKind kind;

  /// The token of the cache copy when the sync finished; null for a folder.
  final VersionToken? local;

  /// The token of the server copy when the sync finished; null for a folder.
  final VersionToken? remote;

  /// Size and time on the server, kept for a file that is not downloaded so
  /// that the library can show it.
  final int? size;
  final DateTime? modified;

  bool get isFolder => kind == EntryKind.folder;

  @override
  bool operator ==(Object other) =>
      other is SyncRecord &&
      other.kind == kind &&
      other.local == local &&
      other.remote == remote &&
      other.size == size &&
      other.modified == modified;

  @override
  int get hashCode => Object.hash(kind, local, remote, size, modified);

  /// A file that is on the server only: known, but not downloaded. (A record
  /// of a downloaded file always has a local token.)
  bool get isPlaceholder => !isFolder && local == null;
}

/// The records of all synced paths: the "base" of the three-way comparison.
///
/// A path with no record is new on whichever side has it. **Losing the index
/// never loses a note**: with no record, a file that exists on both sides is
/// compared by content and kept as a conflict copy if it differs.
class SyncIndex {
  SyncIndex([Map<StoragePath, SyncRecord>? records]) : _records = {} {
    records?.forEach((path, record) => this[path] = record);
  }

  final Map<StoragePath, SyncRecord> _records;

  // The paths directly below each folder, kept up to date by []= and remove,
  // so that nobody has to go through all records to list one folder.
  final Map<StoragePath, Set<StoragePath>> _below = {};

  /// Paths that are being fetched, evicted or deleted on request right now.
  /// A sync run leaves them alone. Not saved.
  final Set<StoragePath> busy = {};

  int _revision = 0;

  /// Called after every change of a record: with the new record, or null if it
  /// was removed. Used to tell another isolate what changed.
  void Function(StoragePath path, SyncRecord? record)? onChange;

  /// Changes whenever a record is set or removed; for caches built on top.
  int get revision => _revision;

  static const _format = 1;

  SyncRecord? operator [](StoragePath path) => _records[path];

  void operator []=(StoragePath path, SyncRecord record) {
    final old = _records[path];
    if (old == null) {
      final parent = path.parent;
      if (parent != null) (_below[parent] ??= {}).add(path);
    } else if (old == record) {
      return; // nothing changes, so nothing needs to be saved
    }
    _records[path] = record;
    _revision++;
    onChange?.call(path, record);
  }

  void remove(StoragePath path) {
    if (_records.remove(path) == null) return;
    final parent = path.parent;
    if (parent != null) {
      final set = _below[parent];
      set?.remove(path);
      if (set != null && set.isEmpty) _below.remove(parent);
    }
    _revision++;
    onChange?.call(path, null);
  }

  /// The paths with a record directly below [folder].
  Iterable<StoragePath> childrenOf(StoragePath folder) =>
      _below[folder] ?? const <StoragePath>{};

  Iterable<StoragePath> get paths => _records.keys;

  int get length => _records.length;

  String toJson() => jsonEncode({
    'format': _format,
    'records': [
      for (final e in _records.entries)
        {
          'path': e.key.value,
          'kind': e.value.kind.name,
          if (e.value.local != null) 'local': e.value.local!.value,
          if (e.value.remote != null) 'remote': e.value.remote!.value,
          if (e.value.size != null) 'size': e.value.size,
          if (e.value.modified != null)
            'modified': e.value.modified!.millisecondsSinceEpoch,
        },
    ],
  });

  /// Parses [text]. Returns an empty index if it is not a valid index of this
  /// format (see the class comment for why that is safe).
  static SyncIndex fromJson(String text) {
    try {
      final data = jsonDecode(text) as Map<String, Object?>;
      if (data['format'] != _format) return SyncIndex();
      final records = <StoragePath, SyncRecord>{};
      for (final item in data['records']! as List<Object?>) {
        final m = item! as Map<String, Object?>;
        final local = m['local'] as String?;
        final remote = m['remote'] as String?;
        final size = m['size'] as int?;
        final modified = m['modified'] as int?;
        records[StoragePath.parse(m['path']! as String)] = SyncRecord(
          kind: EntryKind.values.byName(m['kind']! as String),
          local: local == null ? null : VersionToken(local),
          remote: remote == null ? null : VersionToken(remote),
          size: size,
          modified: modified == null
              ? null
              : DateTime.fromMillisecondsSinceEpoch(modified, isUtc: true),
        );
      }
      return SyncIndex(records);
    } on Object {
      return SyncIndex();
    }
  }
}

/// Where the index is kept between runs. It must not be inside the synced
/// cache folder.
abstract class SyncIndexStore {
  Future<SyncIndex> load();

  /// Replaces the stored index. Must be atomic.
  Future<void> save(SyncIndex index);
}

/// Keeps one [SyncIndex] in memory and hands the same object to everybody:
/// the sync runs, and the code that downloads a file on request. They then
/// see each other's changes at once and cannot overwrite them with an old
/// copy. Saves are written one after the other.
class CachedIndexStore implements SyncIndexStore {
  CachedIndexStore(this.inner);

  final SyncIndexStore inner;
  SyncIndex? _index;
  Future<SyncIndex>? _loading;
  Future<void> _saving = Future.value();
  SyncIndex? _savedIndex;
  int _savedRevision = -1;

  /// The index if it has been loaded.
  SyncIndex? get current => _index;

  @override
  Future<SyncIndex> load() async {
    final ready = _index;
    if (ready != null) return ready;
    return _index = await (_loading ??= inner.load());
  }

  @override
  Future<void> save(SyncIndex index) {
    // Nothing changed since the last write: do not encode and write it again.
    if (identical(index, _savedIndex) && index.revision == _savedRevision) {
      return _saving;
    }
    _savedIndex = index;
    _savedRevision = index.revision;
    final done = _saving.then((_) => inner.save(index));
    _saving = done.then<void>((_) {}, onError: (Object _) {});
    return done;
  }

  /// Forgets the index in memory (the files were deleted).
  void reset() {
    _index = null;
    _loading = null;
    _savedIndex = null;
  }
}

class MemorySyncIndexStore implements SyncIndexStore {
  String? _text;

  @override
  Future<SyncIndex> load() async =>
      _text == null ? SyncIndex() : SyncIndex.fromJson(_text!);

  @override
  Future<void> save(SyncIndex index) async => _text = index.toJson();
}
