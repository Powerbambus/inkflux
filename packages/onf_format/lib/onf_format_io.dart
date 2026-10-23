// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

/// File-system helpers for `onf_format` (requires `dart:io`).
library;

import 'dart:io';
import 'dart:typed_data';

import 'onf_format.dart';

/// Reads and parses the ONF file at [path].
Future<OnfReadResult> readOnfFile(
  String path, {
  OnfReadOptions options = const OnfReadOptions(),
}) async => readOnf(await File(path).readAsBytes(), options: options);

/// Writes [bytes] to [path] atomically: temporary file in the same directory,
/// flush to disk, then rename. A failure leaves any existing file untouched.
Future<void> writeFileAtomic(String path, Uint8List bytes) async {
  final target = File(path);
  final tmp = File('$path.${pid}_${DateTime.now().microsecondsSinceEpoch}.tmp');
  try {
    final raf = await tmp.open(mode: FileMode.writeOnly);
    try {
      await raf.writeFrom(bytes);
      await raf.flush();
    } finally {
      await raf.close();
    }
    await tmp.rename(target.path);
  } catch (_) {
    if (await tmp.exists()) await tmp.delete();
    rethrow;
  }
}

/// Serialises [doc] and writes it to [path] atomically.
Future<void> writeOnfFile(String path, OnfDocument doc) async =>
    writeFileAtomic(path, writeOnf(doc));
