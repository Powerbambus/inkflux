// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:inkflux_core/inkflux_core.dart';
import 'package:test/test.dart';

Uint8List fixture(String name) =>
    File('../onf_format/tool/fixtures/$name').readAsBytesSync();

void main() {
  test('reads the size of PNG, JPEG and WebP', () {
    for (final (ext, file) in [
      ('png', 'pattern.png'),
      ('jpg', 'pattern.jpg'),
      ('webp', 'pattern.webp'),
    ]) {
      final r = probeImage(ext, fixture(file));
      expect(r.size, (width: 240, height: 160), reason: ext);
    }
  });

  test('the magic number must match the extension', () {
    expect(
      probeImage('png', fixture('pattern.jpg')).failure,
      ProbeFailure.wrongMagic,
    );
    expect(
      probeImage('jpg', fixture('pattern.webp')).failure,
      ProbeFailure.wrongMagic,
    );
    expect(
      probeImage('webp', fixture('pattern.png')).failure,
      ProbeFailure.wrongMagic,
    );
    expect(probeImage('gif', Uint8List(40)).failure, ProbeFailure.wrongMagic);
  });

  test('truncated headers are malformed, not a crash', () {
    expect(
      probeImage('png', fixture('pattern.png').sublist(0, 20)).failure,
      ProbeFailure.malformedHeader,
    );
    expect(
      probeImage('jpg', fixture('pattern.jpg').sublist(0, 10)).failure,
      ProbeFailure.malformedHeader,
    );
    expect(
      probeImage('webp', fixture('pattern.webp').sublist(0, 20)).failure,
      ProbeFailure.malformedHeader,
    );
    expect(probeImage('png', Uint8List(0)).failure, ProbeFailure.wrongMagic);
  });
}
