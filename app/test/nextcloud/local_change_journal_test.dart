// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/nextcloud/local_change_journal.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

StoragePath p(String s) => StoragePath.parse(s);

void main() {
  late Directory dir;
  late String path;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('inkflux_journal_');
    path = '${dir.path}/state/journal.json';
  });

  tearDown(() => dir.deleteSync(recursive: true));

  test('a new journal knows nothing: look at everything', () async {
    final j = LocalChangeJournal(path);
    await j.load();
    expect(j.unknown, isTrue);
    expect(j.dirty, isEmpty);
  });

  test('what was saved is there after a restart', () async {
    final j = LocalChangeJournal(path);
    await j.load();
    j.unknown = false;
    j.dirty.addAll([p('A/x.onf'), p('B')]);
    await j.save();

    final again = LocalChangeJournal(path);
    await again.load();
    expect(again.unknown, isFalse);
    expect(again.dirty, {p('A/x.onf'), p('B')});
  });

  test('a state that says unknown stays unknown', () async {
    final j = LocalChangeJournal(path);
    await j.load();
    j.unknown = true;
    j.dirty.add(p('A'));
    await j.save();
    final again = LocalChangeJournal(path);
    await again.load();
    expect(again.unknown, isTrue);
  });

  test('a damaged or foreign file means unknown, not a crash', () async {
    Directory('${dir.path}/state').createSync();
    for (final text in [
      '{{{',
      '',
      '{"format":2,"unknown":false,"paths":[]}',
      '{"format":1,"unknown":false,"paths":["a/../b"]}',
    ]) {
      File(path).writeAsStringSync(text);
      final j = LocalChangeJournal(path);
      await j.load();
      expect(j.unknown, isTrue, reason: text);
    }
  });

  test('paths added before loading are kept', () async {
    final j = LocalChangeJournal(path);
    await (j..unknown = false).save();
    final again = LocalChangeJournal(path)..dirty.add(p('early.onf'));
    await again.load();
    expect(again.dirty, contains(p('early.onf')));
    expect(again.unknown, isFalse);
  });

  test('saves go one after the other and the last wins', () async {
    final j = LocalChangeJournal(path);
    await j.load();
    for (var i = 0; i < 20; i++) {
      j.dirty.add(p('f$i.onf'));
      unawaited(j.save());
    }
    j.unknown = false;
    await j.save();
    final again = LocalChangeJournal(path);
    await again.load();
    expect(again.dirty, hasLength(20));
    expect(again.unknown, isFalse);
  });

  test('a failed write makes the state unknown', () async {
    // The folder of the file cannot be created: a file is in the way.
    File('${dir.path}/state').writeAsStringSync('in the way');
    final j = LocalChangeJournal(path)..unknown = false;
    await j.save();
    expect(j.unknown, isTrue);
  });

  test('deleting forgets everything', () async {
    final j = LocalChangeJournal(path)..unknown = false;
    j.dirty.add(p('a'));
    await j.save();
    await j.delete();
    expect(File(path).existsSync(), isFalse);
    expect(j.unknown, isTrue);
    expect(j.dirty, isEmpty);
  });

  test('an in-memory journal writes nothing', () async {
    final j = LocalChangeJournal.inMemory();
    await j.load();
    j.unknown = false;
    await j.save();
    expect(j.unknown, isFalse);
  });
}
