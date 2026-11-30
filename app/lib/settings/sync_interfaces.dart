// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'credential_store.dart';
import 'settings_model.dart';

// Interfaces and stubs for everything that touches a server, a cache or the
// choice of the storage. The settings screen calls these and nothing else; the
// implementations are written by the maintainer (see docs/settings.md,
// section "Stubs"). Each stub throws UnimplementedError.

/// Why a storage action (switching, clearing the cache) did not happen. The
/// UI shows a message for each; nothing was changed.
enum ActionProblem {
  /// Server address, user name or app password is missing or unusable.
  incomplete,
  unreachable,
  unauthorized,
  notNextcloud,

  /// The cache holds changes that are not on the server yet.
  unsynced,

  /// A folder the user chose no longer exists on the server.
  folderMissing,
}

/// Thrown by the services below when an action cannot be done; the settings
/// screen shows the message for [problem].
class StorageActionException implements Exception {
  const StorageActionException(this.problem);

  final ActionProblem problem;

  @override
  String toString() => 'StorageActionException(${problem.name})';
}

/// The result of a connection test.
enum ConnectionResult { ok, unreachable, unauthorized, notNextcloud }

/// "Test connection" in the Nextcloud settings.
abstract class ConnectionTester {
  /// Checks that [settings] and [appPassword] reach a Nextcloud server.
  Future<ConnectionResult> test(NextcloudSettings settings, String appPassword);
}

/// The folders on the server, for the folder picker.
abstract class RemoteFolders {
  /// The names of the folders directly inside [parent], a path on the server
  /// (empty for the top). Throws [StorageActionException] if the server cannot
  /// be used.
  Future<List<String>> folders(String parent);
}

/// "Clear cache" in the Nextcloud settings.
abstract class CacheManager {
  /// Deletes the local copy of the server notes.
  Future<void> clear();
}

/// The switch between local and Nextcloud storage. The settings screen asks
/// for it only after the confirmation dialog.
abstract class StorageModeSwitcher {
  /// Switches to [target]: changes the saved mode and deals with the cache.
  Future<void> switchTo(StorageMode target);
}

/// A note changed on both sides since the last sync.
class SyncConflict {
  const SyncConflict({
    required this.notePath,
    required this.localModified,
    required this.remoteModified,
  });

  final String notePath;
  final DateTime localModified;
  final DateTime remoteModified;
}

/// What to do with a [SyncConflict].
enum ConflictResolution { keepBoth, useLocal, useRemote }

/// Applies [ConflictBehavior] to a conflict.
abstract class ConflictResolver {
  Future<ConflictResolution> resolve(
    SyncConflict conflict,
    ConflictBehavior behavior,
  );
}

class StubConnectionTester implements ConnectionTester {
  const StubConnectionTester();

  @override
  Future<ConnectionResult> test(
    NextcloudSettings settings,
    String appPassword,
  ) {
    // Stand-in for tests; the app uses the real implementation.
    throw UnimplementedError('ConnectionTester.test');
  }
}

class StubRemoteFolders implements RemoteFolders {
  const StubRemoteFolders();

  @override
  Future<List<String>> folders(String parent) {
    // Stand-in for tests; the app uses the real implementation.
    throw UnimplementedError('RemoteFolders.folders');
  }
}

class StubCacheManager implements CacheManager {
  const StubCacheManager();

  @override
  Future<void> clear() {
    // Stand-in for tests; the app uses the real implementation.
    throw UnimplementedError('CacheManager.clear');
  }
}

class StubStorageModeSwitcher implements StorageModeSwitcher {
  const StubStorageModeSwitcher();

  @override
  Future<void> switchTo(StorageMode target) {
    // Stand-in for tests; the app uses the real implementation.
    throw UnimplementedError('StorageModeSwitcher.switchTo');
  }
}

class StubConflictResolver implements ConflictResolver {
  const StubConflictResolver();

  @override
  Future<ConflictResolution> resolve(
    SyncConflict conflict,
    ConflictBehavior behavior,
  ) {
    // Stand-in for tests; the app uses the real implementation.
    throw UnimplementedError('ConflictResolver.resolve');
  }
}

/// The services behind the storage and sync settings. The defaults are the
/// stubs.
class StorageServices {
  const StorageServices({
    this.credentials = const StubCredentialStore(),
    this.connection = const StubConnectionTester(),
    this.remoteFolders = const StubRemoteFolders(),
    this.cache = const StubCacheManager(),
    this.switcher = const StubStorageModeSwitcher(),
    this.conflicts = const StubConflictResolver(),
  });

  final CredentialStore credentials;
  final ConnectionTester connection;
  final RemoteFolders remoteFolders;
  final CacheManager cache;
  final StorageModeSwitcher switcher;
  final ConflictResolver conflicts;
}
