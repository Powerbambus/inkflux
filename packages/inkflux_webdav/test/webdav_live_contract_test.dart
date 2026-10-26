// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The storage contract against a real Nextcloud server. Skipped unless
/// these environment variables are set:
///
/// - `INKFLUX_NC_URL`: the server, for example `http://localhost:8080`
/// - `INKFLUX_NC_USER`: a throw-away test user
/// - `INKFLUX_NC_PASSWORD`: its password or app password
///
/// Every test works in its own folder `inkflux-test-<random>` in the files
/// of that user and deletes it afterwards. Use a test server and a test user,
/// never your own account.
@Timeout(Duration(minutes: 5))
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_storage/testing.dart';
import 'package:inkflux_webdav/inkflux_webdav.dart';
import 'package:test/test.dart';

import 'support/subtree_tokens.dart';

class _LiveHarness implements StorageHarness {
  _LiveHarness(this._parent, this._folder, this.storage, this._other);

  final WebDavStorage _parent;
  final StoragePath _folder;
  final WebDavStorage _other;

  @override
  final WebDavStorage storage;

  @override
  Future<void> externalWrite(StoragePath path, Uint8List bytes) =>
      // A second client, as another device would be.
      _other.write(path, bytes, overwrite: true);

  @override
  Future<void> externalDelete(StoragePath path) => _other.deleteFile(path);

  @override
  Future<void> dispose() async {
    try {
      await _parent.deleteFolder(_folder, recursive: true);
    } finally {
      await storage.close();
      await _other.close();
      await _parent.close();
    }
  }
}

void main() {
  final env = Platform.environment;
  final url = env['INKFLUX_NC_URL'];
  final user = env['INKFLUX_NC_USER'];
  final password = env['INKFLUX_NC_PASSWORD'];

  if (url == null || user == null || password == null) {
    test(
      'live Nextcloud contract',
      () {},
      skip: 'set INKFLUX_NC_URL, INKFLUX_NC_USER and INKFLUX_NC_PASSWORD',
    );
    return;
  }

  final server = Uri.parse(url);
  final random = Random.secure();

  WebDavStorage open(StoragePath base) => WebDavStorage.nextcloud(
    server: server,
    username: user,
    appPassword: password,
    baseFolder: base,
  );

  test('folder tokens cover the whole subtree on a real Nextcloud', () async {
    final name = 'inkflux-test-${random.nextInt(1 << 32).toRadixString(36)}';
    final folder = StoragePath.parse(name);
    final parent = open(StoragePath.root);
    final storage = open(folder);
    await storage.ensureRoot();
    try {
      await expectSubtreeTokens(storage);
    } finally {
      await parent.deleteFolder(folder, recursive: true);
      await storage.close();
      await parent.close();
    }
  });

  runStorageContract('WebDavStorage on a real Nextcloud', () async {
    final name = 'inkflux-test-${random.nextInt(1 << 32).toRadixString(36)}';
    final folder = StoragePath.parse(name);
    final parent = open(StoragePath.root);
    final storage = open(folder);
    await storage.ensureRoot();
    return _LiveHarness(parent, folder, storage, open(folder));
  });
}
