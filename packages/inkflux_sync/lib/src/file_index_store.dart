// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:inkflux_storage/local.dart';

import 'sync_index.dart';

/// Keeps the index in a JSON file, written atomically.
class FileSyncIndexStore implements SyncIndexStore {
  FileSyncIndexStore(this.path);

  final String path;

  @override
  Future<SyncIndex> load() async {
    final file = File(path);
    if (!await file.exists()) return SyncIndex();
    try {
      return SyncIndex.fromJson(await file.readAsString());
    } on FileSystemException {
      return SyncIndex();
    }
  }

  @override
  Future<void> save(SyncIndex index) async {
    await File(path).parent.create(recursive: true);
    await writeFileAtomically(
      path,
      Uint8List.fromList(utf8.encode(index.toJson())),
    );
  }
}
