// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:test/test.dart';

void main() {
  test('the empty string is the root', () {
    final root = StoragePath.parse('');
    expect(root, StoragePath.root);
    expect(root.isRoot, isTrue);
    expect(root.name, '');
    expect(root.parent, isNull);
    expect(root.value, '');
    expect(root.segments, isEmpty);
  });

  test('name, parent and value', () {
    final p = StoragePath.parse('a/b/Note.onf');
    expect(p.name, 'Note.onf');
    expect(p.parent, StoragePath.parse('a/b'));
    expect(p.parent!.parent!.parent, StoragePath.root);
    expect(p.value, 'a/b/Note.onf');
    expect(p.segments, ['a', 'b', 'Note.onf']);
    expect(StoragePath.parse('top').parent, StoragePath.root);
  });

  test('join', () {
    expect(StoragePath.root.join('a'), StoragePath.parse('a'));
    expect(StoragePath.parse('a').join('b/c'), StoragePath.parse('a/b/c'));
    expect(
      () => StoragePath.parse('a').join('..'),
      throwsA(isA<InvalidPath>()),
    );
    expect(() => StoragePath.parse('a').join(''), returnsNormally);
    expect(StoragePath.parse('a').join(''), StoragePath.parse('a'));
    expect(
      () => StoragePath.parse('a').join('/b'),
      throwsA(isA<InvalidPath>()),
    );
  });

  test('equality and hash', () {
    expect(StoragePath.parse('a/b'), StoragePath.parse('a/b'));
    expect(
      StoragePath.parse('a/b').hashCode,
      StoragePath.parse('a/b').hashCode,
    );
    expect(StoragePath.parse('a/b'), isNot(StoragePath.parse('a/B')));
    expect({StoragePath.parse('x'), StoragePath.parse('x')}, hasLength(1));
  });

  test('isWithin and rebase', () {
    final a = StoragePath.parse('a');
    final ab = StoragePath.parse('a/b');
    expect(ab.isWithin(a), isTrue);
    expect(a.isWithin(a), isTrue);
    expect(a.isWithin(ab), isFalse);
    expect(StoragePath.parse('ab').isWithin(a), isFalse);
    expect(ab.isWithin(StoragePath.root), isTrue);
    expect(ab.rebase(a, StoragePath.parse('x/y')), StoragePath.parse('x/y/b'));
  });

  group('invalid paths', () {
    final bad = {
      '/a': 'leading slash',
      'a/': 'trailing slash',
      'a//b': 'empty segment',
      '..': 'dot dot',
      'a/../b': 'dot dot inside',
      '.': 'dot',
      './a': 'dot first',
      'a/.': 'dot last',
      'a\\b': 'backslash',
      'a\u0000b': 'NUL',
      'a\nb': 'newline',
      'a\u007Fb': 'DEL',
      'x' * 256: 'segment too long',
      List.filled(20, 'x' * 250).join('/'): 'path too long',
    };
    bad.forEach((text, why) {
      test(why, () {
        expect(() => StoragePath.parse(text), throwsA(isA<InvalidPath>()));
      });
    });
  });

  group('valid paths', () {
    for (final text in [
      'a',
      'a b/c d',
      'Übung/日本語.onf',
      '😀.onf',
      '.hidden',
      'a..b',
      '...',
      'a.b.c',
      'x' * 255,
      'ä' * 127,
    ]) {
      test(text.length > 30 ? '${text.length} characters' : text, () {
        expect(StoragePath.parse(text).value, text);
      });
    }
    test('a segment of 255 bytes is the limit, counted in UTF-8 bytes', () {
      expect(() => StoragePath.parse('ä' * 128), throwsA(isA<InvalidPath>()));
    });
  });

  test('InvalidPath carries the text', () {
    try {
      StoragePath.parse('a/../b');
      fail('should throw');
    } on InvalidPath catch (e) {
      expect(e.path, 'a/../b');
    }
  });
}
