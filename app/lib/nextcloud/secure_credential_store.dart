// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../settings/credential_store.dart';

/// Keeps the Nextcloud app password in the platform keystore.
class SecureCredentialStore implements CredentialStore {
  const SecureCredentialStore({this.storage = const FlutterSecureStorage()});

  static const _key = 'nextcloud_app_password';

  final FlutterSecureStorage storage;

  @override
  Future<String?> readAppPassword() => storage.read(key: _key);

  @override
  Future<void> writeAppPassword(String password) =>
      storage.write(key: _key, value: password);

  @override
  Future<void> deleteAppPassword() => storage.delete(key: _key);
}
