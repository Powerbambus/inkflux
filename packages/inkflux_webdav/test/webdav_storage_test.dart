// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_sync/inkflux_sync.dart';
import 'package:inkflux_webdav/inkflux_webdav.dart';
import 'package:test/test.dart';

import 'support/fake_webdav_server.dart';
import 'support/subtree_tokens.dart';

StoragePath p(String s) => StoragePath.parse(s);

Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

void main() {
  late FakeWebDavServer fake;
  late WebDavStorage storage;

  WebDavStorage make({
    String password = FakeWebDavServer.password,
    StoragePath base = StoragePath.root,
    Uri? server,
  }) => WebDavStorage.nextcloud(
    server: server ?? fake.server,
    username: FakeWebDavServer.user,
    appPassword: password,
    baseFolder: base,
    timeout: const Duration(seconds: 2),
  );

  setUp(() async {
    fake = await FakeWebDavServer.start();
    storage = make();
  });

  tearDown(() async {
    await storage.close();
    await fake.stop();
  });

  test('folder tokens cover the whole subtree', () async {
    await expectSubtreeTokens(storage);
  });

  group('failures', () {
    test('a wrong app password is PermissionDenied', () async {
      final bad = make(password: 'wrong');
      addTearDown(bad.close);
      await expectLater(
        bad.list(StoragePath.root),
        throwsA(isA<PermissionDenied>()),
      );
    });

    test('a server that is gone is Offline', () async {
      final url = fake.server;
      await fake.stop();
      final gone = make(server: url);
      addTearDown(gone.close);
      await expectLater(gone.stat(p('a.onf')), throwsA(isA<Offline>()));
      fake = await FakeWebDavServer.start();
    });

    test('507 is NoSpace', () async {
      fake.failNext(507);
      await expectLater(
        storage.write(p('a.onf'), bytes('x')),
        throwsA(isA<NoSpace>()),
      );
    });

    test('503 (maintenance) and 429 are Unavailable', () async {
      fake.failNext(503);
      await expectLater(
        storage.list(StoragePath.root),
        throwsA(isA<Unavailable>()),
      );
      fake.failNext(429);
      await expectLater(
        storage.list(StoragePath.root),
        throwsA(isA<Unavailable>()),
      );
    });

    test('a redirect is not followed and is Unavailable', () async {
      fake.failNext(301);
      await expectLater(
        storage.list(StoragePath.root),
        throwsA(isA<Unavailable>()),
      );
    });
  });

  group('requests', () {
    test('a create sends no read before it', () async {
      await storage.write(p('a.onf'), bytes('x'));
      expect(fake.log, ['PUT ${_files('a.onf')}']);
    });

    test('tokens do not contain the gzip suffix of a GET answer', () async {
      final written = await storage.write(p('a.onf'), bytes('x'));
      final read = await storage.read(p('a.onf'));
      expect(read.version, written);
      expect((await storage.stat(p('a.onf')))!.version, written);
    });

    test('names with special characters round trip', () async {
      const name = 'Übung #1 & 100% ? [a]+b.onf';
      await storage.write(p(name), bytes('x'));
      expect(fake.exists(name), isTrue);
      expect((await storage.list(StoragePath.root)).single.name, name);
      expect(utf8.decode((await storage.read(p(name))).bytes), 'x');
      await storage.move(p(name), p('Ö #2.onf'));
      expect(fake.exists('Ö #2.onf'), isTrue);
    });
  });

  group('base folder', () {
    test('ensureRoot creates the folder and its parents, once', () async {
      final base = make(base: p('Apps/InkFlux'));
      addTearDown(base.close);
      await base.ensureRoot();
      expect(fake.exists('Apps/InkFlux'), isTrue);
      await base.ensureRoot();
      await base.write(p('a.onf'), bytes('x'));
      expect(fake.exists('Apps/InkFlux/a.onf'), isTrue);
      expect(fake.exists('a.onf'), isFalse);
    });

    test('the storage only sees its own folder', () async {
      fake.externalWrite('outside.onf', bytes('o'));
      final base = make(base: p('Apps'));
      addTearDown(base.close);
      await base.ensureRoot();
      await base.write(p('in.onf'), bytes('i'));
      expect((await base.list(StoragePath.root)).map((e) => e.name), [
        'in.onf',
      ]);
    });

    test('without the folder, list is NotFound', () async {
      final base = make(base: p('Missing'));
      addTearDown(base.close);
      await expectLater(base.list(StoragePath.root), throwsA(isA<NotFound>()));
    });
  });

  test('syncing a cache with the server end to end', () async {
    final cache = MemoryStorage();
    final engine = SyncEngine(
      local: cache,
      remote: storage,
      indexStore: MemorySyncIndexStore(),
      clock: () => DateTime.utc(2026, 10, 26, 12, 30),
    );
    await cache.createFolder(p('Uni'));
    await cache.write(p('Uni/Math.onf'), bytes('math'));
    fake.externalWrite('Todo.onf', bytes('todo'));

    var report = await engine.sync();
    expect(report.isClean, isTrue);
    expect(fake.exists('Uni/Math.onf'), isTrue);
    expect(utf8.decode((await cache.read(p('Todo.onf'))).bytes), 'todo');

    expect((await engine.sync()).changedAnything, isFalse);

    // Both sides edit the same note.
    await cache.write(p('Todo.onf'), bytes('mine'), overwrite: true);
    fake.externalWrite('Todo.onf', bytes('theirs'));
    report = await engine.sync();
    expect(report.conflicts.single.outcome, ConflictOutcome.keptBoth);
    expect(utf8.decode((await cache.read(p('Todo.onf'))).bytes), 'theirs');
    expect(fake.exists('Todo (conflict 2026-10-26 12-30).onf'), isTrue);
    expect((await engine.sync()).changedAnything, isFalse);

    // A deletion on the server reaches the cache.
    fake.externalDelete('Uni/Math.onf');
    report = await engine.sync();
    expect(report.deletedLocally, [p('Uni/Math.onf')]);
  });
}

String _files(String path) => '${FakeWebDavServer.prefix.join('/')}/$path';
