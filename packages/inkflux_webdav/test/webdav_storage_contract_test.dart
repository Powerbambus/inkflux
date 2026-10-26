// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_storage/testing.dart';
import 'package:inkflux_webdav/inkflux_webdav.dart';

import 'support/fake_webdav_server.dart';

class _Harness implements StorageHarness {
  _Harness(this.fake, this.storage);

  final FakeWebDavServer fake;

  @override
  final WebDavStorage storage;

  @override
  Future<void> externalWrite(StoragePath path, Uint8List bytes) async =>
      fake.externalWrite(path.value, bytes);

  @override
  Future<void> externalDelete(StoragePath path) async =>
      fake.externalDelete(path.value);

  @override
  Future<void> dispose() async {
    await storage.close();
    await fake.stop();
  }
}

Future<StorageHarness> _create() async {
  final fake = await FakeWebDavServer.start();
  final storage = WebDavStorage.nextcloud(
    server: fake.server,
    username: FakeWebDavServer.user,
    appPassword: FakeWebDavServer.password,
  );
  return _Harness(fake, storage);
}

void main() => runStorageContract('WebDavStorage', _create);
