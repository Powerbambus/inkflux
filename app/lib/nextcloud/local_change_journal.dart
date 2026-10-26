// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_storage/local.dart';

/// What the user changed in the cache since the last sync that finished
/// cleanly, kept in a small file so that it survives closing the app.
///
/// A sync only looks where this says (see `SyncEngine.sync`). Without the file
/// every start of the app would have to look at the whole cache again, which
/// takes minutes for thousands of files.
///
/// [unknown] is the safe state: it says "I cannot tell, look at everything".
/// It is set while a run is going and stays set if the run does not end
/// cleanly (a failure, a kill), when the file is missing or damaged, or when a
/// write of the file fails.
class LocalChangeJournal {
  LocalChangeJournal(this.path);

  /// A journal that is not kept anywhere (tests, and places without files).
  LocalChangeJournal.inMemory() : path = null;

  final String? path;
  bool unknown = true;
  final Set<StoragePath> dirty = {};

  Future<void> _writing = Future.value();

  /// Reads the file. Paths added before are kept.
  Future<void> load() async {
    final p = path;
    if (p == null) return;
    try {
      final file = File(p);
      if (!await file.exists()) return; // first start: unknown stays true
      final data =
          jsonDecode(await file.readAsString()) as Map<String, Object?>;
      if (data['format'] != 1) return;
      final paths = {
        for (final s in data['paths']! as List<Object?>)
          StoragePath.parse(s! as String),
      };
      unknown = data['unknown'] != false;
      dirty.addAll(paths);
    } on Object {
      unknown = true; // damaged: look at everything once
    }
  }

  /// Writes the state. Writes are made one after the other; a failed write
  /// makes the state unknown, because the file may now be wrong.
  Future<void> save() {
    final p = path;
    if (p == null) return Future.value();
    final snapshot = jsonEncode({
      'format': 1,
      'unknown': unknown,
      'paths': [for (final d in dirty) d.value],
    });
    _writing = _writing.then((_) async {
      try {
        await File(p).parent.create(recursive: true);
        await writeFileAtomically(p, Uint8List.fromList(utf8.encode(snapshot)));
      } on Object {
        unknown = true;
      }
    });
    return _writing;
  }

  /// Forgets the file (the cache was deleted).
  Future<void> delete() async {
    final p = path;
    unknown = true;
    dirty.clear();
    if (p == null) return;
    await _writing;
    final f = File(p);
    if (await f.exists()) await f.delete();
  }
}
