// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:test/test.dart';

StorageEntry _file(String name) => StorageEntry(
  path: StoragePath.parse(name),
  kind: EntryKind.ofFileName(name),
  size: 0,
  modified: DateTime.utc(2026),
  version: const VersionToken('v'),
);

void main() {
  group('fileNameForTitle', () {
    test('a plain title gets the extension', () {
      expect(fileNameForTitle('Shopping list'), 'Shopping list.onf');
    });

    test('keeps Unicode', () {
      expect(fileNameForTitle('Übung für Größe'), 'Übung für Größe.onf');
      expect(fileNameForTitle('日本語のノート'), '日本語のノート.onf');
      expect(fileNameForTitle('Café 😀'), 'Café 😀.onf');
    });

    test('replaces characters that Windows forbids', () {
      expect(
        fileNameForTitle('a<b>c:d"e/f\\g|h?i*j'),
        'a_b_c_d_e_f_g_h_i_j.onf',
      );
    });

    test('removes control and invisible characters', () {
      expect(fileNameForTitle('a\u0000b\u0007c\u001Fd'), 'abcd.onf');
      expect(fileNameForTitle('a\u200Bb\u202Ec\uFEFFd'), 'abcd.onf');
      expect(fileNameForTitle('a\u007Fb'), 'ab.onf');
    });

    test('white space is collapsed and trimmed', () {
      expect(fileNameForTitle('  a   b \t c\n d  '), 'a b c d.onf');
    });

    test('trailing dots and spaces are removed', () {
      expect(fileNameForTitle('Notes...'), 'Notes.onf');
      expect(fileNameForTitle('Notes . . '), 'Notes.onf');
      expect(fileNameForTitle('a.b'), 'a.b.onf');
    });

    test('leading dots are removed (no hidden files)', () {
      expect(fileNameForTitle('.secret'), 'secret.onf');
      expect(fileNameForTitle('...'), 'Untitled note.onf');
    });

    test('Windows device names are made safe', () {
      for (final n in [
        'CON',
        'con',
        'PRN',
        'AUX',
        'NUL',
        'COM1',
        'com9',
        'LPT1',
        'LPT9',
        'COM\u00B9',
      ]) {
        expect(fileNameForTitle(n), '${n}_.onf', reason: n);
      }
      expect(fileNameForTitle('CON.backup'), 'CON_.backup.onf');
      expect(fileNameForTitle('Console'), 'Console.onf');
      expect(fileNameForTitle('COM10'), 'COM10.onf');
      expect(fileNameForTitle('AUX notes'), 'AUX notes.onf');
    });

    test('an empty or unusable title becomes the default', () {
      for (final t in ['', '   ', '\u0000', '. . .', '\u200B']) {
        expect(fileNameForTitle(t), 'Untitled note.onf', reason: t);
      }
    });

    test('long titles are cut to the limit at a character boundary', () {
      final long = fileNameForTitle('x' * 1000);
      expect(utf8.encode(long).length, lessThanOrEqualTo(maxNameBytes));
      expect(long, '${'x' * maxTitleBytes}.onf');
      final umlauts = fileNameForTitle('ä' * 500);
      expect(utf8.encode(umlauts).length, lessThanOrEqualTo(maxNameBytes));
      expect(umlauts, '${'ä' * (maxTitleBytes ~/ 2)}.onf');
      final emoji = fileNameForTitle('😀' * 100);
      expect(utf8.encode(emoji).length, lessThanOrEqualTo(maxNameBytes));
      expect(emoji.endsWith('.onf'), isTrue);
      expect(emoji.runes.where((r) => r == 0xFFFD), isEmpty);
    });

    test('a cut that ends in a dot or space is trimmed', () {
      final title = '${'x' * (maxTitleBytes - 1)}. more';
      final name = fileNameForTitle(title);
      expect(name, '${'x' * (maxTitleBytes - 1)}.onf');
    });

    test('the result is always a valid single path segment', () {
      for (final t in [
        'a/b',
        '../x',
        '..',
        '.',
        'CON',
        'x' * 400,
        '\u0000',
        'a\\b',
      ]) {
        expect(
          () => StoragePath.parse(fileNameForTitle(t)),
          returnsNormally,
          reason: t,
        );
      }
    });

    test('another extension can be given', () {
      expect(fileNameForTitle('Report', extension: '.pdf'), 'Report.pdf');
    });

    test('is stable: a name made from a title maps to itself', () {
      final once = fileNameForTitle('Weird: name?');
      expect(fileNameForTitle(once.substring(0, once.length - 4)), once);
    });
  });

  group('uniqueName', () {
    test('a free name is returned unchanged', () {
      expect(uniqueName([], 'Untitled note.onf'), 'Untitled note.onf');
      expect(
        uniqueName([_file('Other.onf')], 'Untitled note.onf'),
        'Untitled note.onf',
      );
    });

    test('counts up from 2', () {
      expect(
        uniqueName([_file('Untitled note.onf')], 'Untitled note.onf'),
        'Untitled note 2.onf',
      );
      expect(
        uniqueName([
          _file('Untitled note.onf'),
          _file('Untitled note 2.onf'),
        ], 'Untitled note.onf'),
        'Untitled note 3.onf',
      );
    });

    test('fills a gap', () {
      expect(
        uniqueName([
          _file('Untitled note.onf'),
          _file('Untitled note 3.onf'),
        ], 'Untitled note.onf'),
        'Untitled note 2.onf',
      );
    });

    test('names that differ only by case are equal', () {
      expect(
        uniqueName([_file('untitled NOTE.onf')], 'Untitled note.onf'),
        'Untitled note 2.onf',
      );
      expect(
        uniqueName([
          _file('Untitled note.onf'),
          _file('UNTITLED NOTE 2.ONF'),
        ], 'untitled note.onf'),
        'untitled note 3.onf',
      );
      expect(uniqueName([_file('ÜBUNG.onf')], 'übung.onf'), 'übung 2.onf');
    });

    test('folders share the namespace', () {
      final folder = StorageEntry(
        path: StoragePath.parse('Ideas'),
        kind: EntryKind.folder,
        size: 0,
        modified: DateTime.utc(2026),
        version: const VersionToken('v'),
      );
      expect(uniqueName([folder], 'Ideas'), 'Ideas 2');
    });

    test('a name without extension and a dotfile', () {
      expect(uniqueName([_file('README')], 'README'), 'README 2');
      expect(uniqueName([_file('.hidden')], '.hidden'), '.hidden 2');
    });

    test('only the last dot starts the extension', () {
      expect(uniqueName([_file('a.b.onf')], 'a.b.onf'), 'a.b 2.onf');
    });

    test('the result stays within the length limit', () {
      final name = fileNameForTitle('x' * 400);
      final result = uniqueName([_file(name)], name);
      expect(utf8.encode(result).length, lessThanOrEqualTo(maxNameBytes));
      expect(result.endsWith(' 2.onf'), isTrue);
      expect(result, isNot(name));
    });

    test('works for many entries', () {
      final entries = [
        _file('N.onf'),
        for (var i = 2; i <= 200; i++) _file('N $i.onf'),
      ];
      expect(uniqueName(entries, 'N.onf'), 'N 201.onf');
    });
  });

  group('conflictCopyName', () {
    final t = DateTime(2026, 10, 24, 12, 25, 59);

    test('the format of the spec of the task', () {
      expect(
        conflictCopyName('Name.onf', t),
        'Name (conflict 2026-10-24 12-25).onf',
      );
    });

    test('pads numbers', () {
      expect(
        conflictCopyName('N.onf', DateTime(2026, 1, 2, 3, 4)),
        'N (conflict 2026-01-02 03-04).onf',
      );
    });

    test('has no colon, which Windows forbids', () {
      expect(conflictCopyName('N.onf', t).contains(':'), isFalse);
    });

    test('keeps Unicode and the last extension only', () {
      expect(
        conflictCopyName('Übung.v2.onf', t),
        'Übung.v2 (conflict 2026-10-24 12-25).onf',
      );
    });

    test('a name without extension', () {
      expect(conflictCopyName('Name', t), 'Name (conflict 2026-10-24 12-25)');
    });

    test('an existing suffix is replaced, not stacked', () {
      final first = conflictCopyName('Name.onf', t);
      final second = conflictCopyName(first, DateTime(2026, 10, 25, 8, 0));
      expect(second, 'Name (conflict 2026-10-25 08-00).onf');
    });

    test('the result stays within the length limit', () {
      final name = fileNameForTitle('x' * 400);
      final copy = conflictCopyName(name, t);
      expect(utf8.encode(copy).length, lessThanOrEqualTo(maxNameBytes));
      expect(copy.endsWith(' (conflict 2026-10-24 12-25).onf'), isTrue);
    });

    test('two in the same minute are told apart by uniqueName', () {
      final first = conflictCopyName('Name.onf', t);
      final second = uniqueName([
        _file(first),
      ], conflictCopyName('Name.onf', t));
      expect(second, 'Name (conflict 2026-10-24 12-25) 2.onf');
    });

    test('is a valid path segment', () {
      expect(
        () => StoragePath.parse(conflictCopyName('Name.onf', t)),
        returnsNormally,
      );
    });
  });
}
