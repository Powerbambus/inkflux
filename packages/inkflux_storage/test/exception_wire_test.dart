// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:test/test.dart';

void main() {
  StorageException roundTrip(StorageException e) =>
      StorageException.fromWire(e.toWire());

  test('every failure survives the trip as the same type', () {
    final all = <StorageException>[
      const NotFound('a/b', 'gone'),
      const AlreadyExists('a'),
      const StorageConflict(
        'a',
        expected: VersionToken('x'),
        actual: VersionToken('y'),
      ),
      const FolderNotEmpty('d'),
      const NoSpace('full'),
      const PermissionDenied('a'),
      const Offline('no network'),
      const Unavailable('maintenance'),
      const InvalidPath('a/..'),
    ];
    for (final e in all) {
      final back = roundTrip(e);
      expect(back.runtimeType, e.runtimeType);
      expect(back.path, e.path);
      expect(back.message, e.message);
    }
  });

  test('a conflict keeps both tokens, also a missing one', () {
    final back = roundTrip(
      const StorageConflict('a', expected: VersionToken('x')),
    ) as StorageConflict;
    expect(back.expected, const VersionToken('x'));
    expect(back.actual, isNull);
  });

  test('the wire form is plain data', () {
    final wire = const Offline('x').toWire();
    expect(wire.values.every((v) => v == null || v is String), isTrue);
  });

  test('an unknown type is not taken for success', () {
    expect(
      StorageException.fromWire({'type': 'from the future'}),
      isA<Unavailable>(),
    );
  });
}
