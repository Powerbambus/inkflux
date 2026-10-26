// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_sync/inkflux_sync.dart';
import 'package:inkflux_sync/io.dart';
import 'package:test/test.dart';

StoragePath p(String s) => StoragePath.parse(s);

Uint8List bytes(String s) => Uint8List.fromList(utf8.encode(s));

const _subtree = StorageCapabilities(
  isRemote: true,
  supportsWatch: false,
  supportsVersionTokens: true,
  supportsServerTrash: false,
  folderTokensCoverSubtree: true,
);

class _Shared extends LimitedStorage {
  _Shared(NoteStorage inner) : super(inner, 100);

  @override
  Future<void> close() async {}
}

Future<void> put(NoteStorage s, String path, String text) async {
  var folder = StoragePath.root;
  for (final seg in p(path).parent!.segments) {
    folder = folder.join(seg);
    if (await s.stat(folder) == null) await s.createFolder(folder);
  }
  await s.write(p(path), bytes(text), overwrite: true);
}

Future<String?> text(NoteStorage s, String path) async {
  if (await s.stat(p(path)) == null) return null;
  return utf8.decode((await s.read(p(path))).bytes);
}

/// Fills a server the same way for the in-process and the isolate test.
Future<void> fill(NoteStorage server) async {
  await put(server, 'Notes/A.onf', 'note a');
  await put(server, 'Docs/Big.pdf', 'pdf bytes');
  await put(server, 'Docs/Other.pdf', 'other');
}

/// The entry of a host isolate whose "storages" are in memory, so that the
/// transport can be tested without a server and without files.
void memoryHostEntry(List<Object?> start) {
  late MemoryStorage server;
  runSyncHostInIsolate(start, (config, emit) {
    final local = MemoryStorage();
    server = MemoryStorage(capabilities: _subtree);
    // Fill it before the first command can arrive (a few writes in memory).
    unawaited(fill(server));
    final many = config['files'] as int? ?? 0;
    unawaited(() async {
      for (var i = 0; i < many; i++) {
        await put(server, 'Many/d${i % 50}/f$i.onf', 'x$i');
      }
    }());
    return SyncHost(
      local: local,
      openRemote: () async => _Shared(server),
      indexStore: MemorySyncIndexStore(),
      folders: [StoragePath.root],
      emit: emit,
    );
  });
}

void main() {
  group('in one isolate', () {
    late MemoryStorage local;
    late MemoryStorage server;
    late ManualClock serverClock;
    late InProcessConnection connection;
    late SyncClient client;
    late CloudCacheStorage view;

    setUp(() async {
      local = MemoryStorage();
      serverClock = ManualClock(DateTime.utc(2026, 1, 1));
      server = MemoryStorage(capabilities: _subtree, clock: serverClock.call);
      await fill(server);
      connection = InProcessConnection(
        (emit) => SyncHost(
          local: local,
          openRemote: () async => _Shared(server),
          indexStore: MemorySyncIndexStore(),
          folders: [StoragePath.root],
          emit: emit,
          mirrorDelay: const Duration(milliseconds: 5),
        ),
      );
      client = SyncClient(connection);
      await client.start();
      view = CloudCacheStorage(inner: local, files: client);
    });

    tearDown(() async {
      client.dispose();
      await connection.close();
    });

    test('a run is done by the host and reported in full', () async {
      final report = await client.sync();
      expect(report.isClean, isTrue);
      expect(report.downloaded, [p('Notes/A.onf')]);
      expect(report.deferred, [p('Docs/Big.pdf'), p('Docs/Other.pdf')]);
      expect(report.stats.remoteTotal, greaterThan(0));
      expect(report.topTokens, contains(StoragePath.root));
      expect(await text(local, 'Notes/A.onf'), 'note a');
    });

    test('the library sees the PDFs of the host without asking it', () async {
      await client.sync();
      final docs = await view.list(p('Docs'));
      expect(docs.map((e) => e.availability).toSet(), {
        EntryAvailability.cloudOnly,
      });
      expect(docs.first.size, greaterThan(0));
    });

    test('fetching goes through the host and the copy follows', () async {
      await client.sync();
      final read = await view.read(p('Docs/Big.pdf'));
      expect(utf8.decode(read.bytes), 'pdf bytes');
      expect(await text(local, 'Docs/Big.pdf'), 'pdf bytes');
      final docs = {
        for (final e in await view.list(p('Docs'))) e.name: e.availability,
      };
      expect(docs['Big.pdf'], EntryAvailability.cachedCopy);
      expect(docs['Other.pdf'], EntryAvailability.cloudOnly);
    });

    test('removing a download and deleting a cloud file', () async {
      await client.sync();
      await view.read(p('Docs/Big.pdf'));
      await client.evict(p('Docs/Big.pdf'));
      expect(await local.stat(p('Docs/Big.pdf')), isNull);
      expect(await client.isCloudOnly(p('Docs/Big.pdf')), isTrue);

      final events = <StorageChange>[];
      final sub = view.watch(StoragePath.root).listen(events.add);
      await view.deleteFile(p('Docs/Other.pdf'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sub.cancel();
      expect(await server.stat(p('Docs/Other.pdf')), isNull);
      expect((await view.list(p('Docs'))).map((e) => e.name), ['Big.pdf']);
      expect(events.single.path, p('Docs/Other.pdf'));
    });

    test('storage failures keep their type on the way back', () async {
      await expectLater(
        client.fetch(p('Docs/Nope.pdf')),
        throwsA(isA<NotFound>()),
      );
      await client.sync();
      await serverDelete(server, 'Docs/Big.pdf');
      await expectLater(view.read(p('Docs/Big.pdf')), throwsA(isA<NotFound>()));
    });

    test('an offline server arrives as Offline', () async {
      server.simulateOffline();
      await expectLater(client.sync(), throwsA(isA<Offline>()));
      await expectLater(client.currentTokens(), throwsA(isA<Offline>()));
    });

    test('a note is refreshed through the host', () async {
      await client.sync();
      await put(server, 'Notes/A.onf', 'newer');
      expect(await client.refreshIfNewer(p('Notes/A.onf')), isTrue);
      expect(await text(local, 'Notes/A.onf'), 'newer');
    });

    test('tokens, local changes and the policy arrive', () async {
      final first = await client.sync();
      final tokens = await client.currentTokens();
      expect(tokens[StoragePath.root], first.topTokens[StoragePath.root]);

      await put(local, 'Notes/B.onf', 'b');
      final report = await client.sync(localChanges: {p('Notes/B.onf')});
      expect(report.uploaded, [p('Notes/B.onf')]);
      expect(await text(server, 'Notes/B.onf'), 'b');

      // Both sides edit; the policy of the call decides. The server edit is
      // later.
      await local.write(p('Notes/A.onf'), bytes('mine'), overwrite: true);
      serverClock.advance(const Duration(hours: 1));
      await server.write(p('Notes/A.onf'), bytes('theirs'), overwrite: true);
      final later = await client.sync(policy: ConflictPolicy.newerWins);
      expect(later.conflicts.single.outcome, ConflictOutcome.remoteWon);
    });

    test('progress is passed on', () async {
      for (var i = 0; i < 30; i++) {
        await put(server, 'Many/f$i.onf', 'x');
      }
      final seen = <int>[];
      final sub = client.progress.listen((p) => seen.add(p.visited));
      await client.sync();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sub.cancel();
      expect(seen, isNotEmpty);
    });

    test('an unknown command is a host error, not a storage one', () async {
      await expectLater(
        connection.call('nonsense'),
        throwsA(isA<SyncHostError>()),
      );
    });
  });

  group('in a background isolate', () {
    late IsolateConnection connection;
    late SyncClient client;

    setUp(() async {
      connection = await IsolateConnection.spawn(memoryHostEntry, const {});
      client = SyncClient(connection);
      // The entry fills its server in the background; give it a moment.
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await client.start();
    });

    tearDown(() async {
      client.dispose();
      await connection.close();
    });

    test('a run goes through the port and comes back as a report', () async {
      final report = await client.sync();
      expect(report.isClean, isTrue);
      expect(report.downloaded, [p('Notes/A.onf')]);
      expect(report.deferred, hasLength(2));
      expect(report.stats.remoteTotal, greaterThan(0));
    });

    test('the copy for the library is filled by events', () async {
      await client.sync();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      final entries = await client.cloudEntries(p('Docs'));
      expect(entries.map((e) => e.name).toSet(), {'Big.pdf', 'Other.pdf'});
      expect(await client.isCloudOnly(p('Docs/Big.pdf')), isTrue);
    });

    test('fetch and evict work and the copy follows', () async {
      await client.sync();
      await client.fetch(p('Docs/Big.pdf'));
      expect(await client.isCloudOnly(p('Docs/Big.pdf')), isFalse);
      expect(await client.cachedCopiesIn(p('Docs')), {p('Docs/Big.pdf')});
      await client.evict(p('Docs/Big.pdf'));
      expect(await client.isCloudOnly(p('Docs/Big.pdf')), isTrue);
    });

    test('a storage failure is the same type on this side', () async {
      await expectLater(
        client.fetch(p('Docs/Nope.pdf')),
        throwsA(isA<NotFound>()),
      );
    });

    test('a bug in the host is reported, and the host goes on', () async {
      await expectLater(
        connection.call('nonsense'),
        throwsA(isA<SyncHostError>()),
      );
      expect((await client.sync()).isClean, isTrue);
    });

    test('commands after close fail cleanly', () async {
      await connection.close();
      await expectLater(client.sync(), throwsA(isA<SyncHostError>()));
    });

    test('the main isolate stays free while the host works', () async {
      final busy = await IsolateConnection.spawn(memoryHostEntry, {
        'files': 3000,
      });
      final other = SyncClient(busy);
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await other.start();
      // The host is busy for a while; a timer here must keep firing.
      final ticks = <int>[];
      final timer = Timer.periodic(
        const Duration(milliseconds: 5),
        (t) => ticks.add(t.tick),
      );
      final report = await other.sync();
      timer.cancel();
      expect(report.downloaded.length, greaterThan(2000));
      expect(ticks.length, greaterThan(5));
      other.dispose();
      await busy.close();
    });
  });
}

Future<void> serverDelete(NoteStorage server, String path) =>
    server.deleteFile(p(path));
