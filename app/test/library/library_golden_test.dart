// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import 'helpers.dart';

// The library on a tablet and on a phone, in light and dark. Text is set in
// the test font (Ahem), so glyphs are plain boxes; the layout, spacing and
// colours are what is checked. Update with: flutter test --update-goldens
Future<MemoryStorage> sampleStorage() async {
  final clock = ManualClock(testNow);
  final s = MemoryStorage(clock: clock.call);
  for (final f in [
    'Uni',
    'Uni/Semester 5',
    'Uni/Semester 5/Halbleiterphysik',
    'Uni/Semester 5/Schaltungstechnik',
    'Uni/Semester 5/Übungen',
  ]) {
    await s.createFolder(p(f));
  }
  Future<void> note(String name, Duration ago) async {
    clock.set(testNow.subtract(ago));
    await addNote(s, 'Uni/Semester 5/$name.onf', title: name);
  }

  await note('Übersicht Klausur', Duration.zero);
  await note('Formelsammlung', const Duration(days: 1));
  await note('Vorlesung 12', const Duration(days: 5));
  await note('Übungsblatt 4', const Duration(days: 9));
  clock.set(testNow.subtract(const Duration(days: 12)));
  await s.write(p('Uni/Semester 5/Skript_Kap3.pdf'), noteBytes('pdf'));
  for (var i = 0; i < 6; i++) {
    clock.set(testNow);
    await addNote(s, 'Uni/Semester 5/Halbleiterphysik/Note $i.onf');
  }
  for (var i = 0; i < 4; i++) {
    await addNote(s, 'Uni/Semester 5/Schaltungstechnik/Note $i.onf');
  }
  return s;
}

Future<void> openSample(WidgetTester tester, Size size, ThemeMode mode) async {
  final storage = await sampleStorage();
  await pumpApp(tester, storage: storage, size: size, themeMode: mode);
  Future<void> into(String path) async {
    final card = find.byKey(ValueKey(p(path)));
    await tester.tap(card);
    await tester.pumpAndSettle();
  }

  await into('Uni');
  await into('Uni/Semester 5');
}

void main() {
  for (final (name, size) in [('tablet', tablet), ('phone', phone)]) {
    for (final (themeName, mode) in [
      ('light', ThemeMode.light),
      ('dark', ThemeMode.dark),
    ]) {
      testWidgets('library on a $name, $themeName', (tester) async {
        await openSample(tester, size, mode);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/library_${name}_$themeName.png'),
        );
      });
    }
  }
}
