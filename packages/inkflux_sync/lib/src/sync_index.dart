// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// What the last sync knew about each path.
library;

import 'dart:convert';

import 'package:inkflux_storage/inkflux_storage.dart';

/// The state of one path at the end of the last successful sync of it.
final class SyncRecord {
  const SyncRecord({required this.kind, this.local, this.remote});

  final EntryKind kind;

  /// The token of the cache copy when the sync finished; null for a folder.
  final VersionToken? local;

  /// The token of the server copy when the sync finished; null for a folder.
  final VersionToken? remote;

  bool get isFolder => kind == EntryKind.folder;
}

/// The records of all synced paths: the "base" of the three-way comparison.
///
/// A path with no record is new on whichever side has it. **Losing the index
/// never loses a note**: with no record, a file that exists on both sides is
/// compared by content and kept as a conflict copy if it differs.
class SyncIndex {
  SyncIndex([Map<StoragePath, SyncRecord>? records]) : _records = {...?records};

  final Map<StoragePath, SyncRecord> _records;

  static const _format = 1;

  SyncRecord? operator [](StoragePath path) => _records[path];

  void operator []=(StoragePath path, SyncRecord record) =>
      _records[path] = record;

  void remove(StoragePath path) => _records.remove(path);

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
        records[StoragePath.parse(m['path']! as String)] = SyncRecord(
          kind: EntryKind.values.byName(m['kind']! as String),
          local: local == null ? null : VersionToken(local),
          remote: remote == null ? null : VersionToken(remote),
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

class MemorySyncIndexStore implements SyncIndexStore {
  String? _text;

  @override
  Future<SyncIndex> load() async =>
      _text == null ? SyncIndex() : SyncIndex.fromJson(_text!);

  @override
  Future<void> save(SyncIndex index) async => _text = index.toJson();
}
