// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The real sync isolate (`syncWorkerEntry`) against the fake Nextcloud and a
/// real folder, as the app uses it.
library;

import 'dart:async';
import 'dart:io';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_storage/local.dart';
import 'package:inkflux_sync/inkflux_sync.dart';
import 'package:inkflux_sync/io.dart';
import 'package:inkflux_webdav/worker.dart';
import 'package:test/test.dart';

import 'support/fake_webdav_server.dart';

StoragePath p(String s) => StoragePath.parse(s);

void main() {
  late FakeWebDavServer fake;
  late Directory dir;
  late IsolateConnection connection;
  late SyncClient client;

  Map<String, Object?> config({String password = FakeWebDavServer.password}) =>
      {
        'cachePath': '${dir.path}/cache',
        'indexPath': '${dir.path}/index.json',
        'server': fake.server.toString(),
        'username': FakeWebDavServer.user,
        'password': password,
        'remoteRoot': '',
        'folders': [''],
      };

  Future<void> open({String password = FakeWebDavServer.password}) async {
    connection = await IsolateConnection.spawn(
      syncWorkerEntry,
      config(password: password),
    );
    client = SyncClient(connection);
    await client.start();
  }

  String read(String path) =>
      File('${dir.path}/cache/$path').readAsStringSync();

  bool exists(String path) => File('${dir.path}/cache/$path').existsSync();

  setUp(() async {
    fake = await FakeWebDavServer.start();
    dir = Directory.systemTemp.createTempSync('inkflux_worker_');
    Directory('${dir.path}/cache').createSync();
    fake.externalWrite('Notes/A.onf', 'note a'.codeUnits);
    fake.externalWrite('Docs/Big.pdf', 'pdf bytes'.codeUnits);
  });

  tearDown(() async {
    client.dispose();
    await connection.close();
    await fake.stop();
    dir.deleteSync(recursive: true);
  });

  test('notes are downloaded, PDFs wait, and the report says so', () async {
    await open();
    final report = await client.sync();
    expect(report.isClean, isTrue);
    expect(read('Notes/A.onf'), 'note a');
    expect(exists('Docs/Big.pdf'), isFalse);
    expect(report.deferred, [p('Docs/Big.pdf')]);
    expect(report.stats.remoteCalls['list'], greaterThan(0));
    expect(await client.isCloudOnly(p('Docs/Big.pdf')), isTrue);
    expect(File('${dir.path}/index.json').existsSync(), isTrue);
  });

  test('opening a PDF downloads it; removing the download keeps it', () async {
    await open();
    await client.sync();
    final view = CloudCacheStorage(
      inner: await _local('${dir.path}/cache'),
      files: client,
    );
    final bytes = (await view.read(p('Docs/Big.pdf'))).bytes;
    expect(String.fromCharCodes(bytes), 'pdf bytes');
    expect(exists('Docs/Big.pdf'), isTrue);

    await client.evict(p('Docs/Big.pdf'));
    expect(exists('Docs/Big.pdf'), isFalse);
    expect(fake.exists('Docs/Big.pdf'), isTrue);
    expect((await client.sync()).deletedRemotely, isEmpty);
  });

  test('a change in the cache is sent when it is named', () async {
    await open();
    await client.sync();
    File('${dir.path}/cache/Notes/New.onf').writeAsStringSync('new');
    final report = await client.sync(localChanges: {p('Notes/New.onf')});
    expect(report.uploaded, [p('Notes/New.onf')]);
    expect(fake.exists('Notes/New.onf'), isTrue);
    // The upload changed the folders on the server, so the next run looks at
    // them once; after that a run asks the server one thing.
    await client.sync(localChanges: {});
    final quiet = await client.sync(localChanges: {});
    expect(quiet.stats.remoteTotal, 1);
  });

  test('a change on the server is found by the quick check', () async {
    await open();
    final first = await client.sync();
    final before = first.topTokens[StoragePath.root];
    expect((await client.currentTokens())[StoragePath.root], before);
    fake.externalWrite('Notes/B.onf', 'b'.codeUnits);
    expect((await client.currentTokens())[StoragePath.root], isNot(before));
  });

  test('a note is refreshed before it is opened', () async {
    await open();
    await client.sync();
    fake.externalWrite('Notes/A.onf', 'note a, newer'.codeUnits);
    expect(await client.refreshIfNewer(p('Notes/A.onf')), isTrue);
    expect(read('Notes/A.onf'), 'note a, newer');
  });

  test('a wrong password arrives as PermissionDenied', () async {
    await open(password: 'wrong');
    await expectLater(client.sync(), throwsA(isA<PermissionDenied>()));
  });

  test('a server that is gone arrives as Offline', () async {
    await open();
    await fake.stop();
    await expectLater(client.sync(), throwsA(isA<Offline>()));
    fake = await FakeWebDavServer.start();
  });

  test('the app stays free while a big sync runs', () async {
    for (var i = 0; i < 400; i++) {
      fake.externalWrite('Many/d${i % 20}/f$i.onf', 'x$i'.codeUnits);
    }
    await open();
    final ticks = <int>[];
    final timer = Timer.periodic(
      const Duration(milliseconds: 5),
      (t) => ticks.add(t.tick),
    );
    final report = await client.sync();
    timer.cancel();
    expect(report.downloaded.length, greaterThan(300));
    expect(ticks.length, greaterThan(10));
  });
}

/// The same kind of storage the app shows.
Future<NoteStorage> _local(String path) async => LocalFolderStorage(path);
