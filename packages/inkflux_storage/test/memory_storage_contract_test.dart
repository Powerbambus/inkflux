// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_storage/testing.dart';
import 'package:test/test.dart';

class _MemoryHarness implements StorageHarness {
  _MemoryHarness(this.memory);

  final MemoryStorage memory;

  @override
  NoteStorage get storage => memory;

  @override
  Future<void> externalWrite(StoragePath path, Uint8List bytes) async =>
      memory.externalWrite(path, bytes);

  @override
  Future<void> externalDelete(StoragePath path) async =>
      memory.externalDelete(path);

  @override
  Future<void> dispose() => memory.close();
}

void main() {
  runStorageContract(
    'MemoryStorage',
    () async => _MemoryHarness(MemoryStorage()),
  );

  // The same contract with the capabilities of a remote backend that cannot
  // push changes: the interface must behave the same.
  runStorageContract(
    'MemoryStorage as a remote without watch',
    () async => _MemoryHarness(
      MemoryStorage(
        capabilities: const StorageCapabilities(
          isRemote: true,
          supportsWatch: false,
          supportsVersionTokens: true,
          supportsServerTrash: true,
        ),
      ),
    ),
  );

  test('the contract can be used from outside this package', () {
    expect(runStorageContract, isA<Function>());
  });
}
