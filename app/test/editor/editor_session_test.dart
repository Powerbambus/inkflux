// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/editor_session.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

Uint8List corpus(String name) =>
    File('../testdata/onf/$name').readAsBytesSync();

final path = StoragePath.parse('Note.onf');

Stroke stroke(int id) => Stroke(
  id: id,
  tool: PenTool.ballpoint,
  sourceToolType: 0,
  color: InkColor.black,
  baseWidth: 40,
  points: const [
    StrokePoint(x: 100, y: 100, pressure: 255, timestamp: 0),
    StrokePoint(x: 400, y: 300, pressure: 255, timestamp: 8),
  ],
);

class Fixture {
  Fixture._(this.storage, this.editor, this.session);

  final MemoryStorage storage;
  final NoteEditor editor;
  final EditorSession session;

  static Future<Fixture> create() async {
    final storage = MemoryStorage();
    final bytes = corpus('synthetic-minimal.onf');
    final token = await storage.write(path, bytes);
    final doc = (loadDocument(bytes) as LoadedDocument).document;
    final editor = NoteEditor(doc, bytes);
    final session = EditorSession(
      editor: editor,
      storage: storage,
      path: path,
      token: token,
      // The tests save by hand.
      autosaveDelay: const Duration(hours: 1),
    );
    return Fixture._(storage, editor, session);
  }

  void draw() => editor.addInk(0, stroke(editor.pages[0].nextInkId()));

  Future<int> inkInStorage([StoragePath? p]) async {
    final read = await storage.read(p ?? path);
    final doc = (loadDocument(read.bytes) as LoadedDocument).document;
    return doc.pages[0].content!.layers.fold<int>(
      0,
      (n, l) => n + l.ink.length,
    );
  }

  void dispose() {
    session.dispose();
    editor.dispose();
  }
}

void main() {
  late Fixture f;
  setUp(() async => f = await Fixture.create());
  tearDown(() => f.dispose());

  test('starts saved', () {
    expect(f.session.state, SaveState.saved);
  });

  test('an edit makes the state unsaved, flush saves it', () async {
    f.draw();
    expect(f.session.state, SaveState.unsaved);
    await f.session.flush();
    expect(f.session.state, SaveState.saved);
    expect(await f.inkInStorage(), 1);
  });

  test('flush without changes writes nothing', () async {
    final before = (await f.storage.stat(path))!.version;
    await f.session.flush();
    expect((await f.storage.stat(path))!.version, before);
  });

  test(
    'the editor writes with its origin, so the library can ignore it',
    () async {
      final seen = <String?>[];
      final sub = f.storage
          .watch(StoragePath.root)
          .listen((c) => seen.add(c.origin));
      f.draw();
      await f.session.flush();
      await Future<void>.delayed(Duration.zero);
      await sub.cancel();
      expect(seen, contains(editorOrigin));
    },
  );

  test('two saves in a row use the new token', () async {
    f.draw();
    await f.session.flush();
    f.draw();
    await f.session.flush();
    expect(f.session.state, SaveState.saved);
    expect(await f.inkInStorage(), 2);
  });

  test('edits during a save are saved too', () async {
    f.draw();
    final first = f.session.flush();
    f.draw();
    await first;
    await f.session.flush();
    expect(f.session.state, SaveState.saved);
    expect(await f.inkInStorage(), 2);
  });

  test('autosave runs after the delay', () async {
    final storage = MemoryStorage();
    final bytes = corpus('synthetic-minimal.onf');
    final token = await storage.write(path, bytes);
    final doc = (loadDocument(bytes) as LoadedDocument).document;
    final editor = NoteEditor(doc, bytes);
    final session = EditorSession(
      editor: editor,
      storage: storage,
      path: path,
      token: token,
      autosaveDelay: const Duration(milliseconds: 20),
    );
    editor.addInk(0, stroke(1));
    expect(session.state, SaveState.unsaved);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(session.state, SaveState.saved);
    session.dispose();
    editor.dispose();
  });

  group('failures', () {
    test('a full disk keeps the changes and can be retried', () async {
      f.storage.simulateDiskFull();
      f.draw();
      await f.session.flush();
      expect(f.session.state, SaveState.failed);
      expect(f.session.error, isA<NoSpace>());
      expect(f.editor.hasUnsavedChanges, isTrue);
      expect(await f.inkInStorage(), 0);
      f.storage.clearFailures();
      await f.session.retry();
      expect(f.session.state, SaveState.saved);
      expect(await f.inkInStorage(), 1);
    });

    test('an offline storage is a failure, not a crash', () async {
      f.draw();
      f.storage.simulateOffline();
      await f.session.flush();
      expect(f.session.state, SaveState.failed);
      expect(f.session.error, isA<Offline>());
    });
  });

  group('conflicts', () {
    final theirs = corpus('synthetic-layers.onf');

    test('a change by another program is never overwritten', () async {
      f.storage.externalWrite(path, theirs);
      f.draw();
      await f.session.flush();
      expect(f.session.state, SaveState.conflict);
      expect(f.session.fileMissing, isFalse);
      expect((await f.storage.read(path)).bytes, theirs);
    });

    test('a deleted file is a conflict, not a silent re-create', () async {
      f.storage.externalDelete(path);
      f.draw();
      await f.session.flush();
      expect(f.session.state, SaveState.conflict);
      expect(f.session.fileMissing, isTrue);
      expect(await f.storage.stat(path), isNull);
    });

    test(
      'save as copy keeps both versions and continues on the copy',
      () async {
        f.storage.externalWrite(path, theirs);
        f.draw();
        await f.session.flush();
        final copy = await f.session.saveAsCopy();
        expect(copy.name, contains('conflict'));
        expect((await f.storage.read(path)).bytes, theirs);
        expect(await f.inkInStorage(copy), 1);
        expect(f.session.path, copy);
        expect(f.session.state, SaveState.saved);
        // Later edits go to the copy.
        f.draw();
        await f.session.flush();
        expect(await f.inkInStorage(copy), 2);
        expect((await f.storage.read(path)).bytes, theirs);
      },
    );

    test('overwrite replaces the other version', () async {
      f.storage.externalWrite(path, theirs);
      f.draw();
      await f.session.flush();
      await f.session.overwrite();
      expect(f.session.state, SaveState.saved);
      expect(await f.inkInStorage(), 1);
    });

    test('overwrite after a delete creates the file again', () async {
      f.storage.externalDelete(path);
      f.draw();
      await f.session.flush();
      await f.session.overwrite();
      expect(await f.inkInStorage(), 1);
    });

    test('edits during a conflict stay in memory', () async {
      f.storage.externalWrite(path, theirs);
      f.draw();
      await f.session.flush();
      f.draw();
      expect(f.session.state, SaveState.conflict);
      final copy = await f.session.saveAsCopy();
      expect(await f.inkInStorage(copy), 2);
    });
  });
}
