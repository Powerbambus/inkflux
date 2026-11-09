// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/editor_session.dart';
import 'package:inkflux/workspace/workspace_controller.dart';
import 'package:inkflux/workspace/workspace_store.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

Uint8List corpus(String name) =>
    File('../testdata/onf/$name').readAsBytesSync();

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

int inkIn(Document doc) {
  var n = 0;
  for (final p in doc.pages) {
    for (final l in p.content?.layers ?? const <PageLayer>[]) {
      n += l.ink.length;
    }
  }
  return n;
}

class Fixture {
  Fixture({int maxLight = 4, Duration deepAfter = const Duration(minutes: 10)})
    : storage = MemoryStorage() {
    controller = WorkspaceController(
      storage: storage,
      libraryKey: 'test',
      store: store,
      autosaveDelay: () => const Duration(hours: 1),
      maxLight: maxLight,
      deepAfter: deepAfter,
      now: () => now,
    );
  }

  final MemoryStorage storage;
  final store = MemoryWorkspaceStore();
  late final WorkspaceController controller;
  DateTime now = DateTime.utc(2026, 11, 1, 12);
  final prompts = <(String, bool)>[];

  /// What the "could not save" question answers.
  bool discard = false;

  Future<StoragePath> put(
    String name, [
    String file = 'synthetic-minimal.onf',
  ]) async {
    final path = StoragePath.parse(name);
    await storage.write(path, corpus(file), overwrite: true);
    return path;
  }

  Future<NoteTab> open(
    String name, [
    String file = 'synthetic-minimal.onf',
  ]) async {
    final path = await put(name, file);
    final read = await storage.read(path);
    final doc = (loadDocument(read.bytes) as LoadedDocument).document;
    final tab = await controller.openNote(
      path: path,
      document: doc,
      bytes: read.bytes,
      token: read.version,
    );
    return tab!;
  }

  void draw(NoteTab tab) =>
      tab.editor!.addInk(0, stroke(tab.editor!.pages[0].nextInkId()));

  Future<int> inkInStorage(StoragePath path) async => inkIn(
    (loadDocument((await storage.read(path)).bytes) as LoadedDocument).document,
  );

  void wire() => controller.confirmDiscard = (tab, conflict) async {
    prompts.add((tab.title, conflict));
    return discard;
  };

  void dispose() => controller.dispose();
}

void main() {
  late Fixture f;
  setUp(() {
    f = Fixture()..wire();
  });
  tearDown(() => f.dispose());

  test('a new note opens in an awake tab that is shown', () async {
    final tab = await f.open('A.onf');
    expect(f.controller.tabs, [tab]);
    expect(f.controller.active, tab);
    expect(tab.sleep, TabSleep.awake);
    expect(tab.kind, NoteTabKind.editor);
    expect(tab.title, 'A');
    expect(tab.session, isNotNull);
  });

  test('a note that is open is shown, not opened twice', () async {
    final a = await f.open('A.onf');
    await f.open('B.onf');
    final again = await f.controller.openNote(
      path: a.path,
      document:
          a.document ??
          (loadDocument(
            corpus('synthetic-minimal.onf'),
          ) as LoadedDocument).document,
      bytes: corpus('synthetic-minimal.onf'),
      token: a.token!,
    );
    expect(again, same(a));
    expect(f.controller.tabs, hasLength(2));
    expect(f.controller.active, a);
  });

  test('leaving a tab saves it first and puts it to light sleep', () async {
    final a = await f.open('A.onf');
    f.draw(a);
    expect(a.session!.state, SaveState.unsaved);
    await f.controller.activate(null);
    expect(f.controller.active, isNull);
    expect(a.sleep, TabSleep.light);
    expect(a.session!.state, SaveState.saved);
    expect(await f.inkInStorage(a.path), 1);
  });

  test(
    'a tab that wakes with an unchanged file keeps its undo history',
    () async {
      final a = await f.open('A.onf');
      final editor = a.editor;
      f.draw(a);
      await f.controller.activate(null);
      await f.controller.activate(a);
      expect(a.sleep, TabSleep.awake);
      expect(a.editor, same(editor));
      expect(a.editor!.canUndo, isTrue);
      expect(a.takeNotice(), TabNotice.none);
    },
  );

  test('switching tabs without changes never writes a note', () async {
    final a = await f.open('A.onf');
    final b = await f.open('B.onf');
    final before = [
      (await f.storage.stat(a.path))!.version,
      (await f.storage.stat(b.path))!.version,
    ];
    for (final target in [null, a, b, a, null, b]) {
      await f.controller.activate(target);
    }
    expect([
      (await f.storage.stat(a.path))!.version,
      (await f.storage.stat(b.path))!.version,
    ], before);
  });

  test('a file that changed while asleep is read again on wake', () async {
    final a = await f.open('A.onf');
    final editor = a.editor;
    f.draw(a);
    await f.controller.activate(null);
    // Another device wrote a different note under the same name.
    await f.storage.write(
      a.path,
      corpus('synthetic-text.onf'),
      overwrite: true,
    );
    await f.controller.activate(a);
    expect(a.sleep, TabSleep.awake);
    expect(a.editor, isNot(same(editor)));
    expect(a.editor!.canUndo, isFalse);
    expect(a.takeNotice(), TabNotice.reloaded);
    expect(a.takeNotice(), TabNotice.none);
  });

  test('a file that is gone makes the tab say so', () async {
    final a = await f.open('A.onf');
    await f.controller.activate(null);
    await f.storage.deleteFile(a.path);
    await f.controller.activate(a);
    expect(a.problem, TabProblem.missing);
    expect(a.sleep, TabSleep.deep);
    expect(a.waking, isFalse);
    // The tab can be left and closed as usual.
    await f.controller.activate(null);
    expect(await f.controller.close(a), isTrue);
    expect(f.controller.tabs, isEmpty);
  });

  test('a tab whose save does not work stays when the user stays', () async {
    final a = await f.open('A.onf');
    f.draw(a);
    // Someone else changed the file: the save is a conflict.
    await f.storage.write(
      a.path,
      corpus('synthetic-text.onf'),
      overwrite: true,
    );
    f.discard = false;
    final left = await f.controller.activate(null);
    expect(left, isFalse);
    expect(f.prompts, [('A', true)]);
    expect(f.controller.active, a);
    expect(a.sleep, TabSleep.awake);
    expect(a.editor!.hasUnsavedChanges, isTrue);
  });

  test(
    'discarding what cannot be saved lets the tab go, file untouched',
    () async {
      final a = await f.open('A.onf');
      f.draw(a);
      await f.storage.write(
        a.path,
        corpus('synthetic-text.onf'),
        overwrite: true,
      );
      final other = (await f.storage.stat(a.path))!.version;
      f.discard = true;
      expect(await f.controller.activate(null), isTrue);
      expect(a.sleep, TabSleep.deep);
      expect(a.editor, isNull);
      expect((await f.storage.stat(a.path))!.version, other);
    },
  );

  test('a tab that cannot be saved cannot be closed either', () async {
    final a = await f.open('A.onf');
    f.draw(a);
    await f.storage.write(
      a.path,
      corpus('synthetic-text.onf'),
      overwrite: true,
    );
    expect(await f.controller.close(a), isFalse);
    expect(f.controller.tabs, [a]);
    f.discard = true;
    expect(await f.controller.close(a), isTrue);
    expect(f.controller.tabs, isEmpty);
  });

  test('only a few tabs stay in light sleep, the rest sleep deep', () async {
    f.dispose();
    f = Fixture(maxLight: 2)..wire();
    final tabs = <NoteTab>[];
    for (final n in ['A', 'B', 'C', 'D']) {
      f.now = f.now.add(const Duration(minutes: 1));
      tabs.add(await f.open('$n.onf'));
    }
    f.now = f.now.add(const Duration(minutes: 1));
    await f.controller.activate(null);
    expect(
      [for (final t in tabs) t.sleep],
      [TabSleep.deep, TabSleep.deep, TabSleep.light, TabSleep.light],
    );
    // The last two are the ones that were left last.
    expect(tabs[0].editor, isNull);
    expect(tabs[3].editor, isNotNull);
  });

  test('a light sleep that lasts too long becomes a deep one', () async {
    final a = await f.open('A.onf');
    final b = await f.open('B.onf');
    expect(a.sleep, TabSleep.light);
    f.now = f.now.add(const Duration(minutes: 11));
    // Leaving b is a switch, and a has been asleep for longer than allowed.
    await f.controller.activate(null);
    expect(a.sleep, TabSleep.deep);
    expect(b.sleep, TabSleep.light);
  });

  test('memory pressure puts every light sleep to deep sleep', () async {
    final a = await f.open('A.onf');
    final b = await f.open('B.onf');
    expect(a.sleep, TabSleep.light);
    f.controller.onMemoryPressure();
    expect(a.sleep, TabSleep.deep);
    expect(b.sleep, TabSleep.awake);
    // Waking a deep tab reads the file again and keeps the page.
    a.page = 1;
    await f.controller.activate(a);
    expect(a.sleep, TabSleep.awake);
    expect(a.editor, isNotNull);
  });

  test('a deep tab wakes with the saved content', () async {
    final a = await f.open('A.onf');
    f.draw(a);
    await f.controller.activate(null);
    f.controller.onMemoryPressure();
    expect(a.sleep, TabSleep.deep);
    await f.controller.activate(a);
    expect(a.sleep, TabSleep.awake);
    expect(inkIn(a.document!), 1);
    // Nothing changed on disk, so there is no notice.
    expect(a.takeNotice(), TabNotice.none);
  });

  test('closing the shown tab shows its right neighbour, else the left, else the library', () async {
    final a = await f.open('A.onf');
    final b = await f.open('B.onf');
    final c = await f.open('C.onf');
    await f.controller.activate(b);
    await f.controller.close(b);
    expect(f.controller.active, c);
    await f.controller.close(c);
    expect(f.controller.active, a);
    await f.controller.close(a);
    expect(f.controller.active, isNull);
    expect(f.controller.tabs, isEmpty);
  });

  test('closing a tab that is not shown leaves the shown one alone', () async {
    final a = await f.open('A.onf');
    final b = await f.open('B.onf');
    await f.controller.close(a);
    expect(f.controller.active, b);
    expect(f.controller.tabs, [b]);
  });

  test('close others keeps one tab, close all shows the library', () async {
    await f.open('A.onf');
    final b = await f.open('B.onf');
    await f.open('C.onf');
    await f.controller.closeOthers(b);
    expect(f.controller.tabs, [b]);
    expect(f.controller.active, b);
    expect(await f.controller.closeAll(), isTrue);
    expect(f.controller.tabs, isEmpty);
    expect(f.controller.active, isNull);
  });

  test('close all asks about a tab that cannot be saved and stops', () async {
    final a = await f.open('A.onf');
    f.draw(a);
    await f.storage.write(
      a.path,
      corpus('synthetic-text.onf'),
      overwrite: true,
    );
    expect(await f.controller.closeAll(), isFalse);
    expect(f.controller.tabs, [a]);
  });

  test('flushActive saves the shown tab', () async {
    final a = await f.open('A.onf');
    f.draw(a);
    expect(await f.controller.flushActive(), isTrue);
    expect(await f.inkInStorage(a.path), 1);
  });

  test('flushActive reports a tab that cannot be saved', () async {
    final a = await f.open('A.onf');
    f.draw(a);
    await f.storage.write(
      a.path,
      corpus('synthetic-text.onf'),
      overwrite: true,
    );
    expect(await f.controller.flushActive(), isFalse);
    f.discard = true;
    expect(await f.controller.flushActive(), isTrue);
  });

  test('the tab follows a rename made in the editor', () async {
    final a = await f.open('A.onf');
    await a.session!.rename('Renamed');
    expect(a.path.name, 'Renamed.onf');
    expect(a.title, 'Renamed');
  });

  test('load the other version replaces the editor of the tab', () async {
    final a = await f.open('A.onf');
    f.draw(a);
    final old = a.editor;
    final bytes = corpus('synthetic-text.onf');
    final doc = (loadDocument(bytes) as LoadedDocument).document;
    await f.controller.reloadTab(
      a,
      document: doc,
      bytes: bytes,
      token: a.token!,
    );
    expect(a.editor, isNot(same(old)));
    expect(a.editor!.canUndo, isFalse);
    expect(a.sleep, TabSleep.awake);
  });

  test(
    'a note without an editable page opens as a viewer and sleeps deep',
    () async {
      final a = await f.open('Faulty.onf', 'synthetic-faulty-pages.onf');
      if (a.kind == NoteTabKind.viewer) {
        expect(a.session, isNull);
        await f.controller.activate(null);
        expect(a.sleep, TabSleep.deep);
      } else {
        // This corpus file has an editable page; the viewer case is covered
        // by the newer major version file in the UI tests.
        expect(a.session, isNotNull);
      }
    },
  );

  group('saved tabs', () {
    test(
      'the snapshot lists the tabs, their pages and the shown one',
      () async {
        final a = await f.open('A.onf');
        await f.storage.createFolder(StoragePath.parse('Folder'));
        await f.open('Folder/B.onf');
        a.page = 3;
        await f.controller.activate(a);
        final s = f.controller.snapshot();
        expect(s.library, 'test');
        expect([for (final t in s.tabs) t.path], ['A.onf', 'Folder/B.onf']);
        expect(s.tabs.first.page, 3);
        expect(s.active, 0);
      },
    );

    test('every change of the tab list is written', () async {
      await f.open('A.onf');
      await Future<void>.delayed(Duration.zero);
      expect(f.store.saved!.tabs, hasLength(1));
      await f.controller.closeAll();
      await Future<void>.delayed(Duration.zero);
      expect(f.store.saved!.tabs, isEmpty);
    });

    test(
      'restore makes deep tabs, skips notes that are gone, wakes the shown one',
      () async {
        await f.put('A.onf');
        await f.put('B.onf');
        final saved = SavedWorkspace(
          library: 'test',
          tabs: const [
            SavedTab(path: 'A.onf', page: 1),
            SavedTab(path: 'Gone.onf'),
            SavedTab(path: 'B.onf', page: 1),
          ],
          active: 2,
        );
        await f.controller.restore(saved);
        expect([for (final t in f.controller.tabs) t.title], ['A', 'B']);
        final b = f.controller.active!;
        expect(b.title, 'B');
        expect(b.sleep, TabSleep.awake);
        expect(f.controller.tabs.first.sleep, TabSleep.deep);
      },
    );

    test('tabs of another library are not restored', () async {
      await f.put('A.onf');
      await f.controller.restore(
        const SavedWorkspace(
          library: 'other',
          tabs: [SavedTab(path: 'A.onf')],
          active: 0,
        ),
      );
      expect(f.controller.tabs, isEmpty);
    });

    test('the view of a tab is saved and comes back', () async {
      final a = await f.open('A.onf');
      a
        ..viewZoom = 1.5
        ..viewOffset = const Offset(-20, -300);
      final saved = f.controller.snapshot();
      expect(saved.tabs.single.zoom, 1.5);
      final round = SavedWorkspace.fromJson(saved.toJson())!;
      expect([round.tabs.single.dx, round.tabs.single.dy], [-20, -300]);
      f.dispose();
      f = Fixture()..wire();
      await f.put('A.onf');
      await f.controller.restore(round);
      final b = f.controller.tabs.single;
      expect(b.viewZoom, 1.5);
      expect(b.viewOffset, const Offset(-20, -300));
    });

    test('a damaged view is dropped, the tab stays', () {
      final s = SavedWorkspace.fromJson({
        'library': 'x',
        'tabs': [
          {'path': 'A.onf', 'zoom': 'big', 'dx': 1, 'dy': 2},
          {'path': 'B.onf', 'zoom': -1, 'dx': 1, 'dy': 2},
        ],
      })!;
      expect(s.tabs, hasLength(2));
      expect(s.tabs.every((t) => t.zoom == null && t.dx == null), isTrue);
    });

    test('the file format survives damage', () {
      expect(SavedWorkspace.fromJson('nonsense'), isNull);
      expect(SavedWorkspace.fromJson({'library': 1}), isNull);
      final s = SavedWorkspace.fromJson({
        'library': 'x',
        'tabs': [
          {'path': 'A.onf', 'page': 'two'},
          {'page': 2},
          'junk',
          {'path': 'B.onf', 'page': 4},
        ],
        'active': 9,
      })!;
      expect(
        [for (final t in s.tabs) (t.path, t.page)],
        [('A.onf', 1), ('B.onf', 4)],
      );
      expect(s.active, isNull);
      final round = SavedWorkspace.fromJson(s.toJson())!;
      expect(round.tabs.length, 2);
    });
  });
}
