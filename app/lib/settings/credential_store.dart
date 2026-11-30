// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// Where the Nextcloud app password is kept: the platform keystore, never
/// `settings.json` and never a note file.
///
/// This is the interface. The app uses `SecureCredentialStore`
/// (`app/lib/nextcloud/secure_credential_store.dart`).
abstract class CredentialStore {
  /// The saved app password, or null if there is none.
  Future<String?> readAppPassword();

  /// Saves the app password, replacing an earlier one.
  Future<void> writeAppPassword(String password);

  /// Removes the saved app password.
  Future<void> deleteAppPassword();
}

/// Stand-in for tests that do not need a keystore. Every method throws.
class StubCredentialStore implements CredentialStore {
  const StubCredentialStore();

  @override
  Future<String?> readAppPassword() {
    // Stand-in for tests; the app uses the real implementation.
    throw UnimplementedError('CredentialStore.readAppPassword');
  }

  @override
  Future<void> writeAppPassword(String password) {
    // Stand-in for tests; the app uses the real implementation.
    throw UnimplementedError('CredentialStore.writeAppPassword');
  }

  @override
  Future<void> deleteAppPassword() {
    // Stand-in for tests; the app uses the real implementation.
    throw UnimplementedError('CredentialStore.deleteAppPassword');
  }
}
