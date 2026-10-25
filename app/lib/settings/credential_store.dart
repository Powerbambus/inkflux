// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Where the Nextcloud app password is kept: the platform keystore, never
/// `settings.json` and never a note file.
///
/// This is only the interface. The implementation is written by the
/// maintainer (see docs/settings.md, section "Stubs").
abstract class CredentialStore {
  /// The saved app password, or null if there is none.
  Future<String?> readAppPassword();

  /// Saves the app password, replacing an earlier one.
  Future<void> writeAppPassword(String password);

  /// Removes the saved app password.
  Future<void> deleteAppPassword();
}

/// Placeholder until the real store exists. Every method throws.
class StubCredentialStore implements CredentialStore {
  const StubCredentialStore();

  @override
  Future<String?> readAppPassword() {
    // TODO(user): read the app password from secure storage.
    throw UnimplementedError('CredentialStore.readAppPassword');
  }

  @override
  Future<void> writeAppPassword(String password) {
    // TODO(user): write the app password to secure storage.
    throw UnimplementedError('CredentialStore.writeAppPassword');
  }

  @override
  Future<void> deleteAppPassword() {
    // TODO(user): delete the app password from secure storage.
    throw UnimplementedError('CredentialStore.deleteAppPassword');
  }
}
