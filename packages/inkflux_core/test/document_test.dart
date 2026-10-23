// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:inkflux_core/inkflux_core.dart';
import 'package:test/test.dart';

void main() {
  test('a new document has an empty title by default', () {
    expect(const InkfluxDocument().title, isEmpty);
  });
}
