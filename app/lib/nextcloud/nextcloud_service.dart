// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_sync/inkflux_sync.dart';
import 'package:inkflux_sync/io.dart';
import 'package:inkflux_webdav/inkflux_webdav.dart';

import '../settings/app_settings.dart';
import '../settings/credential_store.dart';
import '../settings/sync_interfaces.dart';

import 'package:inkflux_webdav/worker.dart';

/// Replaces the open library: the app closes it, runs [change], and opens the
/// library of the (possibly changed) storage mode again.
typedef SessionReplacer = Future<void> Function(Future<void> Function() change);

/// The address from the settings as a URL: https is assumed if the text has no
/// scheme, trailing slashes are dropped. Null if it is not usable.
Uri? parseServerUrl(String text) {
  var t = text.trim();
  if (t.isEmpty) return null;
  if (!t.contains('://')) t = 'https://$t';
  final uri = Uri.tryParse(t);
  if (uri == null || uri.host.isEmpty) return null;
  if (uri.scheme != 'https' && uri.scheme != 'http') return null;
  return Uri(
    scheme: uri.scheme,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    pathSegments: [
      for (final s in uri.pathSegments)
        if (s.isNotEmpty) s,
    ],
  );
}

/// How a conflict is settled, as the settings name it.
ConflictPolicy conflictPolicyFor(ConflictBehavior behavior) =>
    switch (behavior) {
      ConflictBehavior.keepBoth => ConflictPolicy.keepBoth,
      ConflictBehavior.newerWins => ConflictPolicy.newerWins,
    };

/// Applies [ConflictBehavior] to one conflict. The sync engine applies the same
/// rule itself; this is for callers that ask first.
class PolicyConflictResolver implements ConflictResolver {
  const PolicyConflictResolver();

  @override
  Future<ConflictResolution> resolve(
    SyncConflict conflict,
    ConflictBehavior behavior,
  ) async {
    if (behavior == ConflictBehavior.newerWins &&
        conflict.localModified != conflict.remoteModified) {
      return conflict.localModified.isAfter(conflict.remoteModified)
          ? ConflictResolution.useLocal
          : ConflictResolution.useRemote;
    }
    return ConflictResolution.keepBoth;
  }
}

/// Everything the app does with a Nextcloud server: test the connection,
/// switch the storage, sync, clear the cache.
///
/// The notes the app shows are a copy in [cachePath]; [syncOnce] reconciles it
/// with the server. A cache folder belongs to one account (server, user and
/// folder on the server), so another account never mixes with it.
class NextcloudService
    implements
        ConnectionTester,
        RemoteFolders,
        StorageModeSwitcher,
        CacheManager {
  NextcloudService({
    required this.settings,
    required this.credentials,
    required this.supportPath,
    required this.replaceSession,
  });

  final SettingsController settings;
  final CredentialStore credentials;

  /// The app support directory.
  final String supportPath;
  final SessionReplacer replaceSession;

  NextcloudSettings get _account => settings.value.nextcloud;

  /// PDF files are downloaded when they are opened, not by the sync (the
  /// notes always are). A PDF that was downloaded stays up to date.
  static bool lazyDownload(StorageEntry remote) => remote.kind == EntryKind.pdf;

  // --- the background isolate ------------------------------------------------

  SyncClient? _client;
  IsolateConnection? _connection;
  Future<SyncClient>? _starting;

  /// What the background isolate needs to know, as plain data. Throws
  /// [StorageActionException] if the settings or the password are missing.
  Future<Map<String, Object?>> workerConfig() async {
    final a = _account;
    final server = parseServerUrl(a.serverUrl);
    final password = await credentials.readAppPassword();
    if (server == null ||
        a.username.trim().isEmpty ||
        password == null ||
        password.isEmpty ||
        (a.scope == NextcloudScope.selected && selectedFolders.isEmpty)) {
      throw const StorageActionException(ActionProblem.incomplete);
    }
    final StoragePath root;
    try {
      root = _remoteRoot;
    } on InvalidPath {
      throw const StorageActionException(ActionProblem.incomplete);
    }
    return {
      'cachePath': cachePath,
      'indexPath': indexPath,
      'server': server.toString(),
      'username': a.username.trim(),
      'password': password,
      'remoteRoot': root.value,
      'folders': [for (final f in _syncFolders) f.value],
    };
  }

  /// The connection to the sync isolate; started on first use, kept until
  /// [stopSyncClient].
  Future<SyncClient> syncClient() => _starting ??= _startClient();

  Future<SyncClient> _startClient() async {
    try {
      final config = await workerConfig();
      await Directory(cachePath).create(recursive: true);
      final connection = await IsolateConnection.spawn(syncWorkerEntry, config);
      final client = SyncClient(connection);
      await client.start();
      _connection = connection;
      return _client = client;
    } on Object {
      _starting = null; // try again next time
      rethrow;
    }
  }

  /// Ends the sync isolate (when the library closes).
  Future<void> stopSyncClient() async {
    final starting = _starting;
    _starting = null;
    final client = _client;
    final connection = _connection;
    _client = null;
    _connection = null;
    if (starting != null && client == null) {
      try {
        await starting;
      } on Object {
        return;
      }
      return stopSyncClient();
    }
    client?.dispose();
    await connection?.close();
  }

  /// The cache as the library shows it: [local] (the cache folder) plus the
  /// PDF files that are on the server only. Opening such a file downloads it.
  /// Starts the sync isolate.
  ///
  /// [onChanged] hears every change the user makes in the library, so that the
  /// sync can send it soon. Throws [StorageActionException] if the settings are
  /// not complete; the caller then shows [local] as it is.
  Future<CloudCacheStorage> openCache(
    NoteStorage local, {
    void Function(StoragePath path)? onChanged,
  }) async => CloudCacheStorage(
    inner: local,
    onChanged: onChanged,
    files: await syncClient(),
  );

  /// A short stable name for the account and what is kept of it: another
  /// server, user, scope or choice of folders is another cache.
  String get accountId {
    final a = _account;
    final detail = switch (a.scope) {
      NextcloudScope.root => '',
      NextcloudScope.appFolder => _appFolderName,
      NextcloudScope.selected => selectedFolders.map((f) => f.value).join(','),
    };
    final text =
        '${parseServerUrl(a.serverUrl)}|${a.username}|${a.scope.name}|$detail';
    var hash = 0x811c9dc5; // FNV-1a, 32 bit
    for (final unit in text.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  String get _appFolderName {
    final cleaned = _account.baseFolder.trim().replaceAll(
      RegExp(r'^/+|/+$'),
      '',
    );
    return cleaned.isEmpty ? NextcloudSettings.defaultAppFolder : cleaned;
  }

  /// The chosen folders, cleaned: no duplicates, none inside another, sorted.
  List<StoragePath> get selectedFolders {
    final all = <StoragePath>{};
    for (final raw in _account.folders) {
      final cleaned = raw.trim().replaceAll(RegExp(r'^/+|/+$'), '');
      if (cleaned.isEmpty) continue;
      try {
        all.add(StoragePath.parse(cleaned));
      } on InvalidPath {
        continue;
      }
    }
    final result = [
      for (final f in all)
        if (!all.any((other) => other != f && f.isWithin(other))) f,
    ]..sort((a, b) => a.value.compareTo(b.value));
    return result;
  }

  /// The root of the storage on the server for the current scope.
  StoragePath get _remoteRoot => _account.scope == NextcloudScope.appFolder
      ? StoragePath.parse(_appFolderName)
      : StoragePath.root;

  /// The folders (below [_remoteRoot]) that a sync run covers.
  List<StoragePath> get _syncFolders =>
      _account.scope == NextcloudScope.selected
      ? selectedFolders
      : [StoragePath.root];

  String get _root => '$supportPath${Platform.pathSeparator}nextcloud';

  /// The folder with the local copy of the notes.
  String get cachePath => '$_root${Platform.pathSeparator}$accountId';

  /// The sync index; outside the cache folder on purpose.
  String get indexPath => '$cachePath.index.json';

  /// What the library shows as the storage.
  String get label {
    final host = parseServerUrl(_account.serverUrl)?.host ?? '';
    return host;
  }

  // --- the server -----------------------------------------------------------

  /// The storage on the server for the current scope. Throws
  /// [StorageActionException] if the settings or the password are missing.
  Future<WebDavStorage> openRemote() async {
    if (_account.scope == NextcloudScope.selected && selectedFolders.isEmpty) {
      throw const StorageActionException(ActionProblem.incomplete);
    }
    try {
      return await _open(_remoteRoot);
    } on InvalidPath {
      throw const StorageActionException(ActionProblem.incomplete);
    }
  }

  Future<WebDavStorage> _open(StoragePath base) async {
    final a = _account;
    final server = parseServerUrl(a.serverUrl);
    final password = await credentials.readAppPassword();
    if (server == null ||
        a.username.trim().isEmpty ||
        password == null ||
        password.isEmpty) {
      throw const StorageActionException(ActionProblem.incomplete);
    }
    return WebDavStorage.nextcloud(
      server: server,
      username: a.username.trim(),
      appPassword: password,
      baseFolder: base,
    );
  }

  @override
  Future<List<String>> folders(String parent) async {
    final remote = await _open(StoragePath.root);
    try {
      final entries = await remote.list(StoragePath.parse(parent));
      return [
        for (final e in entries)
          if (e.isFolder) e.name,
      ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    } on StorageException catch (e) {
      throw _problemOf(e);
    } finally {
      await remote.close();
    }
  }

  @override
  Future<ConnectionResult> test(
    NextcloudSettings settings,
    String appPassword,
  ) async {
    final server = parseServerUrl(settings.serverUrl);
    if (server == null) return ConnectionResult.unreachable;
    final status = await checkNextcloud(
      server: server,
      username: settings.username.trim(),
      appPassword: appPassword,
    );
    return switch (status) {
      ConnectionStatus.ok => ConnectionResult.ok,
      ConnectionStatus.unreachable => ConnectionResult.unreachable,
      ConnectionStatus.unauthorized => ConnectionResult.unauthorized,
      ConnectionStatus.notNextcloud => ConnectionResult.notNextcloud,
    };
  }

  // --- sync -----------------------------------------------------------------

  /// One sync run of the whole cache, in the sync isolate. Throws a
  /// [StorageException] (`Offline` if the server cannot be reached) or
  /// [StorageActionException].
  ///
  /// With [full] no folder is skipped because its token is unchanged; see
  /// [SyncEngine]. [localChanges] are the paths the user changed since the last
  /// complete run (null: unknown, look at everything). [onProgress] hears how
  /// many paths were looked at and how many files were changed so far.
  Future<SyncReport> syncOnce({
    bool full = false,
    Set<StoragePath>? localChanges,
    void Function(int visited, int changes)? onProgress,
  }) async {
    final client = await syncClient();
    final sub = onProgress == null
        ? null
        : client.progress.listen((p) => onProgress(p.visited, p.changes));
    try {
      final report = await client.sync(
        full: full,
        localChanges: localChanges,
        policy: conflictPolicyFor(settings.value.sync.conflict),
      );
      if (full && report.isClean) await _markFullSync();
      return report;
    } finally {
      await sub?.cancel();
    }
  }

  /// Syncs [local] with [remote] in this isolate, for the current scope: the
  /// whole storage, or each chosen folder. A chosen folder keeps its place:
  /// `Work/Notes` on the server is `Work/Notes` in the cache. The app itself
  /// uses [syncOnce]; this is the same work without the isolate.
  Future<SyncReport> syncStorages(
    NoteStorage local,
    NoteStorage remote, {
    bool full = false,
    Set<StoragePath>? localChanges,
  }) async {
    final host = SyncHost(
      local: local,
      openRemote: () async => _KeepOpen(remote),
      indexStore: FileSyncIndexStore(indexPath),
      folders: _syncFolders,
      emit: (_) {},
    );
    try {
      return await host.runSync(
        full: full,
        localChanges: localChanges,
        policy: conflictPolicyFor(settings.value.sync.conflict),
      );
    } finally {
      await host.dispose();
    }
  }

  /// The tokens of the synced folders on the server right now: one small
  /// request per folder (one in all, except for chosen folders). A sync run
  /// reports the same tokens as `SyncReport.topTokens`; if they differ, something
  /// changed on the server. Throws a [StorageException] if the server cannot be
  /// reached.
  Future<Map<StoragePath, VersionToken?>> currentRemoteTokens() async {
    final client = _client;
    if (client != null) return client.currentTokens();
    final remote = await openRemote();
    try {
      return {
        for (final folder in _syncFolders)
          folder: (await remote.stat(folder))?.version,
      };
    } finally {
      await remote.close();
    }
  }

  /// The file in which the changes the user made are kept between runs.
  String get journalPath => '$indexPath.local';

  /// Whether this cache has been synced before (it has an index).
  bool get hasSynced => File(indexPath).existsSync();

  File get _fullMarker => File('$indexPath.full');

  /// When the last sync that looked at everything finished, or null.
  DateTime? get lastFullSync {
    final f = _fullMarker;
    return f.existsSync() ? f.lastModifiedSync() : null;
  }

  Future<void> _markFullSync() async {
    await _fullMarker.writeAsString(DateTime.now().toIso8601String());
  }

  // --- the services of the settings ----------------------------------------

  @override
  Future<void> switchTo(StorageMode target) async {
    if (target == StorageMode.local) {
      if (settings.value.storageMode == StorageMode.nextcloud) {
        try {
          await syncOnce(); // best effort; the cache is kept anyway
        } on Object {
          // Offline or not configured: nothing is lost, the cache stays.
        }
      }
      await replaceSession(
        () =>
            settings.update((s) => s.copyWith(storageMode: StorageMode.local)),
      );
      return;
    }

    final remote = await openRemote(); // incomplete settings end here
    try {
      final server = parseServerUrl(_account.serverUrl)!;
      final result = await checkNextcloud(
        server: server,
        username: _account.username.trim(),
        appPassword: (await credentials.readAppPassword())!,
      );
      switch (result) {
        case ConnectionStatus.ok:
          break;
        case ConnectionStatus.unreachable:
          throw const StorageActionException(ActionProblem.unreachable);
        case ConnectionStatus.unauthorized:
          throw const StorageActionException(ActionProblem.unauthorized);
        case ConnectionStatus.notNextcloud:
          throw const StorageActionException(ActionProblem.notNextcloud);
      }
      switch (_account.scope) {
        case NextcloudScope.appFolder:
          await remote.ensureRoot();
        case NextcloudScope.root:
          break;
        case NextcloudScope.selected:
          for (final folder in selectedFolders) {
            final entry = await remote.stat(folder);
            if (entry == null || !entry.isFolder) {
              throw const StorageActionException(ActionProblem.folderMissing);
            }
          }
      }
    } on StorageException catch (e) {
      throw _problemOf(e);
    } finally {
      await remote.close();
    }

    // The first sync runs in the background, after the library has opened: a
    // big Nextcloud would keep the user waiting for minutes otherwise.
    await replaceSession(
      () => settings.update(
        (s) => s.copyWith(storageMode: StorageMode.nextcloud),
      ),
    );
  }

  StorageActionException _problemOf(StorageException e) => switch (e) {
    PermissionDenied() => const StorageActionException(
      ActionProblem.unauthorized,
    ),
    _ => const StorageActionException(ActionProblem.unreachable),
  };

  /// Deletes the local copy of the server notes and the sync index. The next
  /// sync downloads everything again.
  ///
  /// The cache can hold changes that are not on the server yet, so it syncs
  /// first and refuses to delete anything if that does not finish cleanly.
  @override
  Future<void> clear() async {
    final SyncReport report;
    try {
      report = await syncOnce();
    } on StorageException catch (e) {
      throw _problemOf(e);
    }
    if (!report.isClean) {
      throw const StorageActionException(ActionProblem.unsynced);
    }
    await replaceSession(() async {
      final dir = Directory(cachePath);
      if (await dir.exists()) await dir.delete(recursive: true);
      for (final f in [File(indexPath), _fullMarker, File(journalPath)]) {
        if (await f.exists()) await f.delete();
      }
    });
  }
}

/// A storage that ignores `close`, for a run on a storage that belongs to the
/// caller.
class _KeepOpen extends LimitedStorage {
  _KeepOpen(NoteStorage inner) : super(inner, 1 << 20);

  @override
  Future<void> close() async {}
}
