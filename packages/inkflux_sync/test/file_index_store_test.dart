// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_sync/inkflux_sync.dart';
import 'package:inkflux_sync/io.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('inkflux_sync_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('a missing file is an empty index', () async {
    final store = FileSyncIndexStore('${dir.path}/state/index.json');
    expect((await store.load()).length, 0);
  });

  test('saves into a new folder and loads back', () async {
    final store = FileSyncIndexStore('${dir.path}/state/index.json');
    final path = StoragePath.parse('A.onf');
    await store.save(
      SyncIndex({
        path: const SyncRecord(
          kind: EntryKind.note,
          local: VersionToken('l'),
          remote: VersionToken('r'),
        ),
      }),
    );
    final back = await store.load();
    expect(back[path]!.local, const VersionToken('l'));
    expect(Directory('${dir.path}/state').listSync(), hasLength(1));
  });

  test('a corrupt file is an empty index', () async {
    final file = File('${dir.path}/index.json')..writeAsStringSync('{{{');
    expect((await FileSyncIndexStore(file.path).load()).length, 0);
  });
}
