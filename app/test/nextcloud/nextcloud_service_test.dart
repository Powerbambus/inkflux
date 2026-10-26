// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/nextcloud/nextcloud_service.dart';
import 'package:inkflux/nextcloud/sync_controller.dart';
import 'package:inkflux/settings/app_settings.dart';
import 'package:inkflux/settings/credential_store.dart';
import 'package:inkflux/settings/sync_interfaces.dart';
import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_sync/inkflux_sync.dart';

class _Store implements SettingsStore {
  AppSettings saved = const AppSettings();

  @override
  Future<AppSettings> load() async => saved;

  @override
  Future<void> save(AppSettings settings) async => saved = settings;
}

class _Passwords implements CredentialStore {
  _Passwords([this.password]);

  String? password;

  @override
  Future<String?> readAppPassword() async => password;

  @override
  Future<void> writeAppPassword(String p) async => password = p;

  @override
  Future<void> deleteAppPassword() async => password = null;
}

/// A service whose server side is replaced by [onSync].
class _TestService extends NextcloudService {
  _TestService({
    required super.settings,
    required super.credentials,
    required super.supportPath,
    required super.replaceSession,
    required this.onSync,
  });

  Future<SyncReport> Function() onSync;
  int syncs = 0;

  @override
  Future<SyncReport> syncOnce() {
    syncs++;
    return onSync();
  }
}

AppSettings _configured({
  StorageMode mode = StorageMode.local,
  String server = 'cloud.example.org',
  String user = 'alice',
  String base = 'InkFlux',
  SyncSettings sync = const SyncSettings(),
}) => AppSettings(
  storageMode: mode,
  localFolderPath: '/notes',
  nextcloud: NextcloudSettings(
    serverUrl: server,
    username: user,
    baseFolder: base,
  ),
  sync: sync,
);

void main() {
  late Directory support;
  late SettingsController settings;
  late _Passwords passwords;
  late int replaced;
  late _TestService service;

  Future<void> replace(Future<void> Function() change) async {
    replaced++;
    await change();
  }

  void make({AppSettings? initial, String? password = 'secret'}) {
    final store = _Store()..saved = initial ?? _configured();
    settings = SettingsController(store, store.saved);
    passwords = _Passwords(password);
    service = _TestService(
      settings: settings,
      credentials: passwords,
      supportPath: support.path,
      replaceSession: replace,
      onSync: () async => SyncReport(),
    );
  }

  setUp(() {
    support = Directory.systemTemp.createTempSync('inkflux_nc_');
    replaced = 0;
    make();
  });

  tearDown(() => support.deleteSync(recursive: true));

  group('parseServerUrl', () {
    test('adds https, drops slashes, keeps a sub-folder and a port', () {
      expect(
        parseServerUrl('cloud.example.org/'),
        Uri.parse('https://cloud.example.org'),
      );
      expect(
        parseServerUrl(' http://localhost:8080// '),
        Uri.parse('http://localhost:8080'),
      );
      expect(parseServerUrl('https://example.org/nextcloud/')!.pathSegments, [
        'nextcloud',
      ]);
    });

    test('rejects what is no address', () {
      expect(parseServerUrl(''), isNull);
      expect(parseServerUrl('ftp://example.org'), isNull);
      expect(parseServerUrl('https://'), isNull);
    });
  });

  group('the cache folder', () {
    test('is stable and belongs to one account', () async {
      final id = service.accountId;
      expect(service.accountId, id);
      expect(service.cachePath, startsWith(support.path));
      expect(service.indexPath, '${service.cachePath}.index.json');

      await settings.update(
        (s) => s.copyWith(nextcloud: s.nextcloud.copyWith(username: 'bob')),
      );
      expect(service.accountId, isNot(id));
      await settings.update(
        (s) => s.copyWith(nextcloud: s.nextcloud.copyWith(username: 'alice')),
      );
      expect(service.accountId, id);
    });

    test('the folder on the server is part of the account', () async {
      final id = service.accountId;
      await settings.update(
        (s) => s.copyWith(nextcloud: s.nextcloud.copyWith(baseFolder: 'Other')),
      );
      expect(service.accountId, isNot(id));
    });

    test('a blank app folder is the default one', () async {
      final id = service.accountId;
      await settings.update(
        (s) => s.copyWith(nextcloud: s.nextcloud.copyWith(baseFolder: ' / ')),
      );
      expect(service.accountId, id);
    });

    test('each scope and each choice of folders is its own cache', () async {
      Future<String> idFor(
        NextcloudScope scope, [
        List<String> f = const [],
      ]) async {
        await settings.update(
          (s) => s.copyWith(
            nextcloud: s.nextcloud.copyWith(scope: scope, folders: f),
          ),
        );
        return service.accountId;
      }

      final app = await idFor(NextcloudScope.appFolder);
      final root = await idFor(NextcloudScope.root);
      final a = await idFor(NextcloudScope.selected, ['Uni']);
      final ab = await idFor(NextcloudScope.selected, ['Uni', 'Work']);
      expect({app, root, a, ab}, hasLength(4));
      // The order and slashes of the list do not matter.
      expect(await idFor(NextcloudScope.selected, ['/Work/', 'Uni']), ab);
      // A folder inside a chosen one adds nothing.
      expect(
        await idFor(NextcloudScope.selected, ['Uni', 'Work', 'Uni/Math']),
        ab,
      );
    });
  });

  group('switching', () {
    test('to Nextcloud needs address, user and password', () async {
      for (final setup in [
        () => make(password: null),
        () => make(password: ''),
        () => make(initial: _configured(server: '')),
        () => make(initial: _configured(user: ' ')),
      ]) {
        setup();
        await expectLater(
          service.switchTo(StorageMode.nextcloud),
          throwsA(
            isA<StorageActionException>().having(
              (e) => e.problem,
              'problem',
              ActionProblem.incomplete,
            ),
          ),
        );
        expect(settings.value.storageMode, StorageMode.local);
        expect(replaced, 0);
      }
    });

    test('to the device keeps the cache and changes the mode', () async {
      make(initial: _configured(mode: StorageMode.nextcloud));
      Directory(service.cachePath).createSync(recursive: true);
      File('${service.cachePath}/A.onf').writeAsStringSync('a');

      await service.switchTo(StorageMode.local);

      expect(settings.value.storageMode, StorageMode.local);
      expect(replaced, 1);
      expect(service.syncs, 1, reason: 'sends the last changes first');
      expect(File('${service.cachePath}/A.onf').existsSync(), isTrue);
    });

    test('to the device works offline', () async {
      make(initial: _configured(mode: StorageMode.nextcloud));
      service.onSync = () async => throw const Offline();
      await service.switchTo(StorageMode.local);
      expect(settings.value.storageMode, StorageMode.local);
    });
  });

  group('clear cache', () {
    void fillCache() {
      Directory(service.cachePath).createSync(recursive: true);
      File('${service.cachePath}/A.onf').writeAsStringSync('a');
      File(service.indexPath).writeAsStringSync('{}');
    }

    test('syncs first, then deletes the cache and the index', () async {
      fillCache();
      await service.clear();
      expect(service.syncs, 1);
      expect(Directory(service.cachePath).existsSync(), isFalse);
      expect(File(service.indexPath).existsSync(), isFalse);
      expect(replaced, 1);
    });

    test('keeps everything if changes could not be sent', () async {
      fillCache();
      service.onSync = () async => SyncReport()
        ..problems.add(
          SyncProblem(StoragePath.parse('A.onf'), const NoSpace()),
        );
      await expectLater(
        service.clear(),
        throwsA(
          isA<StorageActionException>().having(
            (e) => e.problem,
            'problem',
            ActionProblem.unsynced,
          ),
        ),
      );
      expect(File('${service.cachePath}/A.onf').existsSync(), isTrue);
      expect(replaced, 0);
    });

    test('keeps everything while the server is offline', () async {
      fillCache();
      service.onSync = () async => throw const Offline();
      await expectLater(
        service.clear(),
        throwsA(isA<StorageActionException>()),
      );
      expect(File('${service.cachePath}/A.onf').existsSync(), isTrue);
    });
  });

  group('sync scopes', () {
    late MemoryStorage cache;
    late MemoryStorage server;

    Future<void> put(MemoryStorage m, String path, String text) async {
      final p = StoragePath.parse(path);
      final parent = p.parent!;
      var folder = StoragePath.root;
      for (final seg in parent.segments) {
        folder = folder.join(seg);
        if (await m.stat(folder) == null) await m.createFolder(folder);
      }
      await m.write(p, Uint8List.fromList(text.codeUnits), overwrite: true);
    }

    Future<Set<String>> files(MemoryStorage m, [String folder = '']) async {
      final out = <String>{};
      for (final e in await m.list(StoragePath.parse(folder))) {
        final p = e.path.value;
        if (e.isFolder) {
          out.addAll(await files(m, p));
        } else {
          out.add(p);
        }
      }
      return out;
    }

    setUp(() async {
      cache = MemoryStorage();
      server = MemoryStorage();
      await put(server, 'Uni/A.onf', 'a');
      await put(server, 'Work/Notes/B.onf', 'b');
      await put(server, 'Other/C.onf', 'c');
      await put(server, 'Top.onf', 't');
    });

    Future<void> scope(NextcloudScope s, [List<String> f = const []]) =>
        settings.update(
          (x) => x.copyWith(
            nextcloud: x.nextcloud.copyWith(scope: s, folders: f),
          ),
        );

    test('the whole Nextcloud mirrors everything', () async {
      await scope(NextcloudScope.root);
      final report = await service.syncStorages(cache, server);
      expect(report.isClean, isTrue);
      expect(await files(cache), {
        'Uni/A.onf',
        'Work/Notes/B.onf',
        'Other/C.onf',
        'Top.onf',
      });
    });

    test('the app folder is the whole root of its storage', () async {
      // The server storage of this scope is rooted at the folder already.
      await scope(NextcloudScope.appFolder);
      await service.syncStorages(cache, server);
      expect(await files(cache), await files(server));
    });

    test('chosen folders keep their place and nothing else comes', () async {
      await scope(NextcloudScope.selected, ['Uni', 'Work/Notes']);
      await service.syncStorages(cache, server);
      expect(await files(cache), {'Uni/A.onf', 'Work/Notes/B.onf'});
    });

    test('changes go both ways inside a chosen folder only', () async {
      await scope(NextcloudScope.selected, ['Uni']);
      await service.syncStorages(cache, server);
      await put(cache, 'Uni/New.onf', 'n');
      await put(cache, 'Elsewhere.onf', 'e');
      await service.syncStorages(cache, server);
      expect(await files(server), contains('Uni/New.onf'));
      expect(await files(server), isNot(contains('Elsewhere.onf')));
    });

    test('a chosen folder that vanished keeps the local copy', () async {
      await scope(NextcloudScope.selected, ['Uni']);
      await service.syncStorages(cache, server);
      await server.deleteFile(StoragePath.parse('Uni/A.onf'));
      await server.deleteFolder(StoragePath.parse('Uni'));
      await expectLater(
        service.syncStorages(cache, server),
        throwsA(isA<NotFound>()),
      );
      expect(await files(cache), {'Uni/A.onf'});
      expect(await server.stat(StoragePath.parse('Uni')), isNull);
    });

    test('the chosen folders are cleaned', () async {
      await scope(NextcloudScope.selected, [
        ' /Work/ ',
        '',
        'Work/Notes',
        'a//b',
      ]);
      expect(service.selectedFolders.map((f) => f.value), ['Work']);
    });

    test('Nextcloud with no chosen folder is not complete', () async {
      await scope(NextcloudScope.selected);
      await expectLater(
        service.switchTo(StorageMode.nextcloud),
        throwsA(
          isA<StorageActionException>().having(
            (e) => e.problem,
            'problem',
            ActionProblem.incomplete,
          ),
        ),
      );
    });
  });

  group('conflict behavior', () {
    final earlier = DateTime.utc(2026, 1, 1);
    final later = DateTime.utc(2026, 1, 2);

    SyncConflict conflict(DateTime local, DateTime remote) => SyncConflict(
      notePath: 'A.onf',
      localModified: local,
      remoteModified: remote,
    );

    test('the settings map to the engine policies', () {
      expect(
        conflictPolicyFor(ConflictBehavior.keepBoth),
        ConflictPolicy.keepBoth,
      );
      expect(
        conflictPolicyFor(ConflictBehavior.newerWins),
        ConflictPolicy.newerWins,
      );
    });

    test('keepBoth always keeps both', () async {
      const resolver = PolicyConflictResolver();
      expect(
        await resolver.resolve(
          conflict(later, earlier),
          ConflictBehavior.keepBoth,
        ),
        ConflictResolution.keepBoth,
      );
    });

    test('newerWins picks the later side, equal times keep both', () async {
      const resolver = PolicyConflictResolver();
      const b = ConflictBehavior.newerWins;
      expect(
        await resolver.resolve(conflict(later, earlier), b),
        ConflictResolution.useLocal,
      );
      expect(
        await resolver.resolve(conflict(earlier, later), b),
        ConflictResolution.useRemote,
      );
      expect(
        await resolver.resolve(conflict(earlier, earlier), b),
        ConflictResolution.keepBoth,
      );
    });
  });

  group('SyncController', () {
    SyncController controller() =>
        SyncController(service: service, settings: settings);

    test('a clean run is synced', () async {
      final sync = controller();
      final report = await sync.syncNow();
      expect(report, isNotNull);
      expect(sync.status, SyncStatus.synced);
      expect(sync.lastSync, isNotNull);
      sync.dispose();
    });

    test('problems and failures are reported, not thrown', () async {
      final sync = controller();
      service.onSync = () async => throw const Offline();
      expect(await sync.syncNow(), isNull);
      expect(sync.status, SyncStatus.offline);

      service.onSync = () async => throw const NoSpace();
      expect(await sync.syncNow(), isNull);
      expect(sync.status, SyncStatus.failed);

      service.onSync = () async =>
          throw const StorageActionException(ActionProblem.incomplete);
      expect(await sync.syncNow(), isNull);
      expect(sync.status, SyncStatus.failed);

      service.onSync = () async => SyncReport();
      await sync.syncNow();
      expect(sync.status, SyncStatus.synced);
      sync.dispose();
    });

    test('runs at the same time share one sync', () async {
      final sync = controller();
      final a = sync.syncNow();
      final b = sync.syncNow();
      await Future.wait([a, b]);
      expect(service.syncs, 1);
      sync.dispose();
    });

    test('automatic mode syncs at the start, manual mode does not', () async {
      var sync = controller()..start();
      await sync.syncNow();
      expect(service.syncs, 1);
      sync.dispose();

      make(
        initial: _configured(sync: const SyncSettings(mode: SyncMode.manual)),
      );
      sync = controller()..start();
      await Future<void>.delayed(Duration.zero);
      expect(service.syncs, 0);
      await sync.syncIfAutomatic();
      expect(service.syncs, 0);
      await sync.syncNow();
      expect(service.syncs, 1);
      sync.dispose();
    });
  });
}
