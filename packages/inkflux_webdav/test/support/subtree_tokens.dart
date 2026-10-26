// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:test/test.dart';

// The sync skips a folder whose token is unchanged, which is only right if
// the token of every folder above a changed file changes too.
Future<void> expectSubtreeTokens(NoteStorage storage) async {
  await storage.createFolder(StoragePath.parse('a'));
  await storage.createFolder(StoragePath.parse('a/b'));
  final file = StoragePath.parse('a/b/c.onf');
  await storage.write(file, Uint8List.fromList([1]));
  Future<Map<String, String>> tokens() async => {
    for (final f in ['', 'a', 'a/b'])
      f: (await storage.stat(StoragePath.parse(f)))!.version.value,
  };

  var before = await tokens();
  await storage.write(file, Uint8List.fromList([2]), overwrite: true);
  var after = await tokens();
  for (final f in before.keys) {
    expect(after[f], isNot(before[f]), reason: 'rewrite changes "$f"');
  }

  before = after;
  await storage.write(StoragePath.parse('a/b/d.onf'), Uint8List.fromList([3]));
  after = await tokens();
  for (final f in before.keys) {
    expect(after[f], isNot(before[f]), reason: 'new file changes "$f"');
  }

  before = after;
  await storage.deleteFile(file);
  after = await tokens();
  for (final f in before.keys) {
    expect(after[f], isNot(before[f]), reason: 'deletion changes "$f"');
  }
}
