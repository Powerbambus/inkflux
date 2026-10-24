// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:test/test.dart';

StoragePath p(String s) => StoragePath.parse(s);
Uint8List b(String s) => Uint8List.fromList(s.codeUnits);

void main() {
  late ManualClock clock;
  late MemoryStorage mem;
  setUp(() {
    clock = ManualClock(DateTime.utc(2026, 10, 24, 12));
    mem = MemoryStorage(clock: clock.call);
  });
  tearDown(() => mem.close());

  group('tokens', () {
    test('are deterministic', () async {
      final a = MemoryStorage();
      final c = MemoryStorage();
      for (final s in [a, c]) {
        await s.write(p('x.onf'), b('1'));
        await s.write(p('y.onf'), b('2'));
      }
      expect(
        await a.read(p('x.onf')).then((r) => r.version),
        await c.read(p('x.onf')).then((r) => r.version),
      );
      expect(
        await a.read(p('y.onf')).then((r) => r.version),
        await c.read(p('y.onf')).then((r) => r.version),
      );
    });

    test('every write gets a new token', () async {
      final t1 = await mem.write(p('x.onf'), b('1'));
      final t2 = await mem.write(p('x.onf'), b('1'), overwrite: true);
      expect(t2, isNot(t1));
    });

    test('a folder token changes when its children change', () async {
      await mem.createFolder(p('d'));
      final t1 = (await mem.stat(p('d')))!.version;
      await mem.write(p('d/a.onf'), b('x'));
      final t2 = (await mem.stat(p('d')))!.version;
      expect(t2, isNot(t1));
      await mem.deleteFile(p('d/a.onf'));
      expect((await mem.stat(p('d')))!.version, isNot(t2));
    });
  });

  group('clock', () {
    test('modified times follow the clock', () async {
      await mem.write(p('a.onf'), b('1'));
      expect(
        (await mem.stat(p('a.onf')))!.modified,
        DateTime.utc(2026, 10, 24, 12),
      );
      clock.advance(const Duration(hours: 2));
      await mem.write(p('a.onf'), b('2'), overwrite: true);
      expect(
        (await mem.stat(p('a.onf')))!.modified,
        DateTime.utc(2026, 10, 24, 14),
      );
      clock.set(DateTime.utc(2030));
      await mem.write(p('b.onf'), b('3'));
      expect((await mem.stat(p('b.onf')))!.modified.year, 2030);
    });
  });

  group('failures', () {
    test('offline makes everything fail with Offline', () async {
      await mem.write(p('a.onf'), b('x'));
      mem.simulateOffline();
      await expectLater(mem.list(StoragePath.root), throwsA(isA<Offline>()));
      await expectLater(mem.stat(p('a.onf')), throwsA(isA<Offline>()));
      await expectLater(mem.read(p('a.onf')), throwsA(isA<Offline>()));
      await expectLater(mem.write(p('b.onf'), b('x')), throwsA(isA<Offline>()));
      await expectLater(mem.deleteFile(p('a.onf')), throwsA(isA<Offline>()));
      mem.clearFailures();
      expect(await mem.stat(p('a.onf')), isNotNull);
    });

    test('a full disk fails writes but not reads', () async {
      await mem.write(p('a.onf'), b('old'));
      mem.simulateDiskFull();
      await expectLater(
        mem.write(p('a.onf'), b('new'), overwrite: true),
        throwsA(isA<NoSpace>()),
      );
      await expectLater(mem.createFolder(p('d')), throwsA(isA<NoSpace>()));
      expect(String.fromCharCodes((await mem.read(p('a.onf'))).bytes), 'old');
    });

    test('a failure can be limited to some operations and a count', () async {
      mem.failWith(const Unavailable(), on: {StorageOperation.write}, times: 2);
      await expectLater(
        mem.write(p('a.onf'), b('x')),
        throwsA(isA<Unavailable>()),
      );
      await expectLater(
        mem.write(p('a.onf'), b('x')),
        throwsA(isA<Unavailable>()),
      );
      await mem.write(p('a.onf'), b('x'));
      expect(await mem.stat(p('a.onf')), isNotNull);
    });

    test('any typed failure can be configured', () async {
      mem.failWith(
        const PermissionDenied('a.onf'),
        on: {StorageOperation.read},
      );
      await mem.write(p('a.onf'), b('x'));
      await expectLater(mem.read(p('a.onf')), throwsA(isA<PermissionDenied>()));
    });

    test('a failed write changes nothing and emits nothing', () async {
      final events = <StorageChange>[];
      final sub = mem.watch(StoragePath.root).listen(events.add);
      mem.simulateDiskFull();
      await expectLater(mem.write(p('a.onf'), b('x')), throwsA(isA<NoSpace>()));
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(events, isEmpty);
      mem.clearFailures();
      expect(await mem.list(StoragePath.root), isEmpty);
    });

    test('watch reports a failure as a stream error', () async {
      mem.simulateOffline();
      await expectLater(
        mem.watch(StoragePath.root),
        emitsError(isA<Offline>()),
      );
    });

    test('watch of a missing folder is a NotFound error', () async {
      await expectLater(mem.watch(p('nope')), emitsError(isA<NotFound>()));
    });
  });

  group('external changes', () {
    test('write, replace, delete and move without a check', () async {
      final t = await mem.write(p('a.onf'), b('mine'));
      mem.externalWrite(p('a.onf'), b('theirs'));
      expect(
        String.fromCharCodes((await mem.read(p('a.onf'))).bytes),
        'theirs',
      );
      await expectLater(
        mem.write(p('a.onf'), b('x'), expected: t),
        throwsA(isA<StorageConflict>()),
      );
      mem.externalMove(p('a.onf'), p('b.onf'));
      expect(await mem.stat(p('a.onf')), isNull);
      mem.externalDelete(p('b.onf'));
      expect(await mem.list(StoragePath.root), isEmpty);
    });

    test('missing folders are created, as a copy tool would', () async {
      mem.externalWrite(p('x/y/z.onf'), b('1'));
      expect((await mem.stat(p('x/y')))!.isFolder, isTrue);
    });

    test('they are reported without origin, in order', () async {
      final events = <StorageChange>[];
      final sub = mem.watch(StoragePath.root).listen(events.add);
      mem.externalWrite(p('d/a.onf'), b('1'));
      mem.externalWrite(p('d/a.onf'), b('2'));
      mem.externalDelete(p('d'));
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(events.map((e) => (e.kind, e.path.value)), [
        (ChangeKind.created, 'd'),
        (ChangeKind.created, 'd/a.onf'),
        (ChangeKind.modified, 'd/a.onf'),
        (ChangeKind.removed, 'd'),
      ]);
      expect(events.every((e) => e.isExternal), isTrue);
    });

    test('they bypass configured failures', () async {
      mem.simulateOffline();
      mem.externalWrite(p('a.onf'), b('x'));
      mem.clearFailures();
      expect(await mem.stat(p('a.onf')), isNotNull);
    });

    test('externalDelete of a missing path is NotFound', () {
      expect(() => mem.externalDelete(p('x')), throwsA(isA<NotFound>()));
      expect(
        () => mem.externalDelete(StoragePath.root),
        throwsA(isA<NotFound>()),
      );
    });
  });

  group('capabilities', () {
    test('the defaults describe a local folder', () {
      expect(mem.capabilities.isRemote, isFalse);
      expect(mem.capabilities.supportsWatch, isTrue);
      expect(mem.capabilities.supportsVersionTokens, isTrue);
      expect(mem.capabilities.supportsServerTrash, isFalse);
    });

    test(
      'a storage without watch throws UnsupportedError and emits no events',
      () async {
        final remote = MemoryStorage(
          capabilities: const StorageCapabilities(
            isRemote: true,
            supportsWatch: false,
            supportsVersionTokens: true,
            supportsServerTrash: true,
          ),
        );
        expect(() => remote.watch(StoragePath.root), throwsUnsupportedError);
        await remote.write(p('a.onf'), b('x'));
        await remote.close();
      },
    );
  });

  test('exceptions carry their data and have readable text', () {
    const e = StorageConflict(
      'a.onf',
      expected: VersionToken('v1'),
      actual: VersionToken('v2'),
    );
    expect(e.expected.value, 'v1');
    expect(e.actual?.value, 'v2');
    expect(e.path, 'a.onf');
    expect(e.toString(), contains('a.onf'));
    expect(const NoSpace().path, isNull);
    // A sealed hierarchy: one exhaustive switch covers every failure.
    String name(StorageException e) => switch (e) {
      NotFound() => 'notFound',
      AlreadyExists() => 'alreadyExists',
      StorageConflict() => 'conflict',
      FolderNotEmpty() => 'notEmpty',
      NoSpace() => 'noSpace',
      PermissionDenied() => 'denied',
      Offline() => 'offline',
      Unavailable() => 'unavailable',
      InvalidPath() => 'invalidPath',
    };
    expect(name(const Offline()), 'offline');
  });
}
