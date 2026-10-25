// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_storage/local.dart';
import 'package:inkflux_storage/testing.dart';

class LocalHarness implements StorageHarness {
  LocalHarness._(this.dir, this.local);

  static Future<LocalHarness> create() async {
    final dir = await Directory.systemTemp.createTemp('inkflux_storage_');
    return LocalHarness._(dir, LocalFolderStorage(dir.path));
  }

  final Directory dir;
  final LocalFolderStorage local;

  @override
  NoteStorage get storage => local;

  String absolute(StoragePath p) => '${local.rootPath}/${p.value}';

  @override
  Future<void> externalWrite(StoragePath path, Uint8List bytes) async {
    // A different program: plain writes, no temporary file, no tokens.
    final file = File(absolute(path));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
  }

  @override
  Future<void> externalDelete(StoragePath path) async {
    await File(absolute(path)).delete();
  }

  @override
  Future<void> dispose() async {
    await local.close();
    await dir.delete(recursive: true);
  }
}

void main() {
  runStorageContract('LocalFolderStorage', LocalHarness.create);
}
