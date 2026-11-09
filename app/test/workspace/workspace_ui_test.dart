// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/editor_screen.dart';
import 'package:inkflux/editor/editor_viewport.dart';
import 'package:inkflux/workspace/tab_switcher_sheet.dart';
import 'package:inkflux/workspace/workspace_controller.dart';
import 'package:inkflux/workspace/workspace_scope.dart';
import 'package:inkflux/workspace/workspace_store.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../library/helpers.dart';

final _strip = find.byKey(const Key('tab-strip'));
final _title = find.byKey(const Key('file-title'));

Finder inStrip(String text) =>
    find.descendant(of: _strip, matching: find.text(text));

WorkspaceController workspaceOf(WidgetTester tester) =>
    WorkspaceScope.maybeOf(tester.element(find.byType(Scaffold).first))!;

Stroke _stroke(int id) => Stroke(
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

void draw(NoteTab tab) =>
    tab.editor!.addInk(0, _stroke(tab.editor!.pages[0].nextInkId()));

Future<void> openFromLibrary(WidgetTester tester, String name) async {
  await tester.tap(find.text(name).first);
  await tester.pumpAndSettle();
}

Future<void> key(
  WidgetTester tester,
  LogicalKeyboardKey k, {
  bool shift = false,
}) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(k);
  if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pumpAndSettle();
}

/// A storage that can hold back `stat` of one file, like a slow disk.
class SlowStorage extends MemoryStorage {
  SlowStorage({super.clock});

  StoragePath? slowPath;
  Completer<void>? gate;

  @override
  Future<StorageEntry?> stat(StoragePath path) async {
    final g = gate;
    if (g != null && path == slowPath) await g.future;
    return super.stat(path);
  }
}

void main() {
  late MemoryStorage storage;
  setUp(() async {
    storage = newStorage();
    await addNote(storage, 'Alpha.onf');
    await addNote(storage, 'Beta.onf');
  });

  group('wide screen', () {
    testWidgets('a note opens in a tab next to the library', (tester) async {
      await pumpApp(tester, storage: storage);
      expect(_strip, findsNothing);
      await openFromLibrary(tester, 'Alpha');
      expect(_strip, findsOneWidget);
      expect(inStrip('Library'), findsOneWidget);
      expect(inStrip('Alpha'), findsOneWidget);
      expect(_title, findsOneWidget);
    });

    testWidgets('the library tab shows the library, the note tab the note', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      expect(_title, findsNothing);
      expect(find.text('Beta'), findsOneWidget);
      await tester.tap(inStrip('Alpha'));
      await tester.pumpAndSettle();
      expect(_title, findsOneWidget);
      expect(workspaceOf(tester).active!.title, 'Alpha');
    });

    testWidgets('a second note gets a second tab, an open note is only shown', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      await openFromLibrary(tester, 'Beta');
      expect(inStrip('Alpha'), findsOneWidget);
      expect(inStrip('Beta'), findsOneWidget);
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      await openFromLibrary(tester, 'Alpha');
      final c = workspaceOf(tester);
      expect(c.tabs, hasLength(2));
      expect(c.active!.title, 'Alpha');
    });

    testWidgets(
      'the close button closes a tab, the last one removes the strip',
      (tester) async {
        await pumpApp(tester, storage: storage);
        await openFromLibrary(tester, 'Alpha');
        await tester.tap(find.byKey(const Key('tab-close')));
        await tester.pumpAndSettle();
        expect(_strip, findsNothing);
        expect(_title, findsNothing);
        expect(find.text('Alpha'), findsOneWidget);
      },
    );

    testWidgets('back leaves the note for the library and keeps the tab', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(_title, findsNothing);
      expect(inStrip('Alpha'), findsOneWidget);
      expect(workspaceOf(tester).active, isNull);
    });

    testWidgets('the tab shows unsaved changes until they are saved', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      expect(find.byKey(const Key('tab-mark-unsaved')), findsNothing);
      draw(workspaceOf(tester).active!);
      await tester.pump();
      expect(find.byKey(const Key('tab-mark-unsaved')), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tab-mark-unsaved')), findsNothing);
    });

    testWidgets('a tab comes back on the page it was left on', (tester) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const Key('more-menu')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add page'));
        await tester.pumpAndSettle();
      }
      String counter() =>
          tester.widget<Text>(find.byKey(const Key('page-counter'))).data!;
      expect(counter(), '3 / 3');
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      // Light sleep: the editor is kept.
      await tester.tap(inStrip('Alpha'));
      await tester.pumpAndSettle();
      expect(counter(), '3 / 3');
      // Deep sleep: the file is read again.
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      workspaceOf(tester).onMemoryPressure();
      expect(workspaceOf(tester).tabs.single.sleep, TabSleep.deep);
      await tester.tap(inStrip('Alpha'));
      await tester.pumpAndSettle();
      expect(counter(), '3 / 3');
    });

    testWidgets('leaving a note saves it first', (tester) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      draw(workspaceOf(tester).active!);
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      final doc = (loadDocument(
        (await storage.read(p('Alpha.onf'))).bytes,
      ) as LoadedDocument).document;
      expect(doc.pages.first.content!.layers.first.ink, hasLength(1));
    });

    testWidgets('fullscreen hides the strip and brings it back', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      await tester.tap(find.byKey(const Key('fullscreen-button')));
      await tester.pumpAndSettle();
      expect(_strip, findsNothing);
      expect(_title, findsNothing);
      await tester.tap(find.byKey(const Key('fullscreen-exit')));
      await tester.pumpAndSettle();
      expect(_strip, findsOneWidget);
      expect(_title, findsOneWidget);
    });

    testWidgets('a note that is gone says so, and can be closed', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      await storage.deleteFile(p('Alpha.onf'));
      await tester.tap(inStrip('Alpha'));
      await tester.pumpAndSettle();
      expect(find.text('This note is gone'), findsOneWidget);
      expect(find.byKey(const Key('tab-mark-missing')), findsOneWidget);
      await tester.tap(find.byKey(const Key('tab-gone-library')));
      await tester.pumpAndSettle();
      expect(find.text('This note is gone'), findsNothing);
      expect(inStrip('Alpha'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tab-close')));
      await tester.pumpAndSettle();
      expect(_strip, findsNothing);
    });

    testWidgets('a note that changed while it was asleep is read again', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      await storage.write(p('Alpha.onf'), noteBytes('Alpha'), overwrite: true);
      await tester.tap(inStrip('Alpha'));
      await tester.pumpAndSettle();
      expect(_title, findsOneWidget);
      expect(find.textContaining('changed on another device'), findsOneWidget);
    });

    testWidgets('a conflict is resolved in the note before it is left', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      draw(workspaceOf(tester).active!);
      await storage.write(p('Alpha.onf'), noteBytes('Other'), overwrite: true);
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      expect(find.textContaining('was changed elsewhere'), findsOneWidget);
      expect(workspaceOf(tester).active!.title, 'Alpha');
      // "Decide later" keeps everything; leaving asks again.
      await tester.tap(find.text('Decide later'));
      await tester.pumpAndSettle();
      expect(find.textContaining('was changed elsewhere'), findsNothing);
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      expect(find.textContaining('was changed elsewhere'), findsOneWidget);
      expect(workspaceOf(tester).active!.title, 'Alpha');
    });

    testWidgets('a save that fails keeps the tab, discarding lets it go', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      draw(workspaceOf(tester).active!);
      storage.simulateDiskFull();
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      expect(find.text('Could not save “Alpha”'), findsOneWidget);
      await tester.tap(find.byKey(const Key('tab-stay')));
      await tester.pumpAndSettle();
      expect(_title, findsOneWidget);
      expect(find.byKey(const Key('tab-mark-failed')), findsOneWidget);

      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tab-discard')));
      await tester.pumpAndSettle();
      expect(_title, findsNothing);
      expect(workspaceOf(tester).active, isNull);
    });

    testWidgets('a note of a newer format opens read-only in a tab', (
      tester,
    ) async {
      await storage.write(p('Future.onf'), corpus('synthetic-newer-major.onf'));
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Future');
      await tester.tap(find.text('Open anyway'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tab-mark-readonly')), findsOneWidget);
      expect(workspaceOf(tester).active!.kind, NoteTabKind.viewer);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(workspaceOf(tester).active, isNull);
      await tester.tap(inStrip('Future'));
      await tester.pumpAndSettle();
      expect(workspaceOf(tester).active!.title, 'Future');
      expect(find.byType(BackButton), findsOneWidget);
    });

    group('mouse and keyboard', () {
      testWidgets('Ctrl+W closes the shown tab', (tester) async {
        await pumpApp(tester, storage: storage);
        await openFromLibrary(tester, 'Alpha');
        await key(tester, LogicalKeyboardKey.keyW);
        expect(_strip, findsNothing);
      });

      testWidgets('Ctrl+Tab and Ctrl+number switch tabs', (tester) async {
        await pumpApp(tester, storage: storage);
        await openFromLibrary(tester, 'Alpha');
        await tester.tap(inStrip('Library'));
        await tester.pumpAndSettle();
        await openFromLibrary(tester, 'Beta');
        final c = workspaceOf(tester);
        expect(c.active!.title, 'Beta');
        await key(tester, LogicalKeyboardKey.tab);
        expect(c.active, isNull);
        await key(tester, LogicalKeyboardKey.tab, shift: true);
        expect(c.active!.title, 'Beta');
        await key(tester, LogicalKeyboardKey.digit2);
        expect(c.active!.title, 'Alpha');
        await key(tester, LogicalKeyboardKey.digit1);
        expect(c.active, isNull);
        await key(tester, LogicalKeyboardKey.digit9);
        expect(c.active!.title, 'Beta');
      });

      testWidgets('a right-click opens the menu of the tab', (tester) async {
        await pumpApp(tester, storage: storage);
        await openFromLibrary(tester, 'Alpha');
        await tester.tap(inStrip('Library'));
        await tester.pumpAndSettle();
        await openFromLibrary(tester, 'Beta');
        await tester.tap(inStrip('Beta'), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        expect(find.text('Close tab'), findsOneWidget);
        expect(find.text('Ctrl+W'), findsOneWidget);
        await tester.tap(find.text('Close other tabs'));
        await tester.pumpAndSettle();
        expect(workspaceOf(tester).tabs.map((t) => t.title), ['Beta']);

        await tester.tap(inStrip('Beta'), buttons: kSecondaryButton);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Close all tabs'));
        await tester.pumpAndSettle();
        expect(_strip, findsNothing);
      });

      testWidgets('a middle click closes a tab', (tester) async {
        await pumpApp(tester, storage: storage);
        await openFromLibrary(tester, 'Alpha');
        final gesture = await tester.startGesture(
          tester.getCenter(inStrip('Alpha')),
          kind: PointerDeviceKind.mouse,
          buttons: kMiddleMouseButton,
        );
        await gesture.up();
        await tester.pumpAndSettle();
        expect(_strip, findsNothing);
      });
    });

    testWidgets('many tabs scroll and the shown one stays in view', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage, size: const Size(720, 900));
      await openFromLibrary(tester, 'Alpha');
      final c = workspaceOf(tester);
      for (var i = 0; i < 5; i++) {
        final path = p('Extra $i.onf');
        await storage.write(path, noteBytes('Extra $i'));
        final read = await storage.read(path);
        await c.openNote(
          path: path,
          document: (loadDocument(read.bytes) as LoadedDocument).document,
          bytes: read.bytes,
          token: read.version,
        );
        await tester.pumpAndSettle();
      }
      expect(c.tabs, hasLength(6));
      // 128 + 6 tabs of at least 140 do not fit into 720.
      final strip = tester.getRect(_strip);
      final last = tester.getRect(inStrip('Extra 4'));
      expect(last.right, lessThanOrEqualTo(strip.right + 1));
      // A tab at the start scrolls back into view when it is shown.
      await c.activate(c.tabs.first);
      await tester.pumpAndSettle();
      final first = tester.getRect(inStrip('Alpha'));
      expect(first.left, greaterThanOrEqualTo(strip.left - 1));
    });
  });

  group('switching shows no loading', () {
    testWidgets('a tab that was left is there in the first frame', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      final tab = workspaceOf(tester).active!;
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      await tester.tap(inStrip('Alpha'));
      for (var i = 0; i < 3; i++) {
        await tester.pump();
        expect(find.byKey(const Key('tab-waking')), findsNothing);
        expect(find.byKey(ValueKey('waking-${tab.id}')), findsNothing);
      }
      expect(_title, findsOneWidget);
    });

    testWidgets('the pictures and tiles stay with a tab that sleeps lightly', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      final tab = workspaceOf(tester).active!;
      final resources = tab.resources;
      expect(resources, isNotNull);
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      expect(tab.resources, same(resources));
      await tester.tap(inStrip('Alpha'));
      await tester.pumpAndSettle();
      expect(tab.resources, same(resources));
      expect(
        tester.widget<EditorScreen>(find.byType(EditorScreen)).resources,
        same(resources),
      );
    });

    testWidgets('only the most recent tabs keep their tiles', (tester) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      final c = workspaceOf(tester);
      for (var i = 0; i < 3; i++) {
        final path = p('Extra $i.onf');
        await storage.write(path, noteBytes('Extra $i'));
        final read = await storage.read(path);
        await c.openNote(
          path: path,
          document: (loadDocument(read.bytes) as LoadedDocument).document,
          bytes: read.bytes,
          token: read.version,
        );
        await tester.pumpAndSettle();
      }
      await c.activate(null);
      await tester.pumpAndSettle();
      // Four tabs sleep lightly; two of them (the last left) are warm.
      expect([for (final t in c.tabs) t.sleep], everyElement(TabSleep.light));
      expect(
        [for (final t in c.tabs) t.resources != null],
        [false, false, true, true],
      );
      // A cold tab draws again but is there, and is warm afterwards.
      await c.activate(c.tabs.first);
      await tester.pumpAndSettle();
      expect(_title, findsOneWidget);
      expect(c.tabs.first.resources, isNotNull);
    });

    testWidgets('a note that has to be read shows nothing while it is quick', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      workspaceOf(tester).onMemoryPressure();
      await tester.tap(inStrip('Alpha'));
      for (var i = 0; i < 3; i++) {
        await tester.pump();
        expect(find.byKey(const Key('tab-waking')), findsNothing);
      }
      await tester.pumpAndSettle();
      expect(_title, findsOneWidget);
    });

    testWidgets('a slow wake-up says what it is doing', (tester) async {
      final slow = SlowStorage(clock: ManualClock(testNow).call);
      await addNote(slow, 'Alpha.onf');
      await pumpApp(tester, storage: slow, size: tablet);
      await openFromLibrary(tester, 'Alpha');
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      workspaceOf(tester).onMemoryPressure();
      slow
        ..slowPath = p('Alpha.onf')
        ..gate = Completer<void>();
      await tester.tap(inStrip('Alpha'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(const Key('tab-waking')), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const Key('tab-waking')), findsOneWidget);
      expect(find.text('Opening Alpha…'), findsOneWidget);
      slow.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tab-waking')), findsNothing);
      expect(_title, findsOneWidget);
    });

    testWidgets('the zoom and the place on the page are kept', (tester) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      final tab = workspaceOf(tester).active!;
      final viewport = tester.state<EditorViewportState>(
        find.byType(EditorViewport),
      );
      final fit = viewport.zoom;
      expect(tab.viewZoom, closeTo(fit, 1e-9));
      // The user zoomed in and moved the page (the tab is told the view).
      tester.widget<EditorViewport>(find.byType(EditorViewport)).onViewChanged!(
        fit * 2,
        const Offset(-30, -200),
      );
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      await tester.tap(inStrip('Alpha'));
      await tester.pumpAndSettle();
      final again = tester.state<EditorViewportState>(
        find.byType(EditorViewport),
      );
      expect(again.zoom, closeTo(fit * 2, 1e-6));
    });
  });

  group('phone', () {
    testWidgets('no strip; a count button opens the list of notes', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage, size: phone);
      await openFromLibrary(tester, 'Alpha');
      expect(_strip, findsNothing);
      expect(find.byKey(const Key('tab-count-button')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('tab-count-button')),
          matching: find.text('1'),
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('tab-count-button')));
      await tester.pumpAndSettle();
      expect(find.text('Open notes'), findsOneWidget);
      expect(find.byKey(const Key('tab-row-library')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(TabSwitcherSheet),
          matching: find.text('Alpha'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('the list switches to the library and to another note', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage, size: phone);
      await openFromLibrary(tester, 'Alpha');
      await tester.tap(find.byKey(const Key('tab-count-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tab-row-library')));
      await tester.pumpAndSettle();
      expect(_title, findsNothing);
      await openFromLibrary(tester, 'Beta');
      expect(workspaceOf(tester).tabs, hasLength(2));
      await tester.tap(find.byKey(const Key('tab-count-button')));
      await tester.pumpAndSettle();
      final alpha = workspaceOf(tester).tabs.first;
      await tester.tap(find.byKey(Key('tab-row-${alpha.id}')));
      await tester.pumpAndSettle();
      expect(workspaceOf(tester).active, alpha);
      expect(find.byType(TabSwitcherSheet), findsNothing);
    });

    testWidgets('a note can be closed from the list, and all of them', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage, size: phone);
      await openFromLibrary(tester, 'Alpha');
      await tester.tap(find.byKey(const Key('tab-count-button')));
      await tester.pumpAndSettle();
      final tab = workspaceOf(tester).tabs.single;
      await tester.tap(find.byKey(Key('tab-row-close-${tab.id}')));
      await tester.pumpAndSettle();
      expect(workspaceOf(tester).tabs, isEmpty);
      // The list is empty now; "Close all" is off.
      final closeAll = tester.widget<TextButton>(
        find.byKey(const Key('tabs-close-all')),
      );
      expect(closeAll.onPressed, isNull);
    });

    testWidgets('close all leaves the library', (tester) async {
      await pumpApp(tester, storage: storage, size: phone);
      await openFromLibrary(tester, 'Alpha');
      await tester.tap(find.byKey(const Key('tab-count-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tabs-close-all')));
      await tester.pumpAndSettle();
      expect(find.byType(TabSwitcherSheet), findsNothing);
      expect(workspaceOf(tester).tabs, isEmpty);
      expect(_title, findsNothing);
    });

    testWidgets('the system back goes to the library', (tester) async {
      await pumpApp(tester, storage: storage, size: phone);
      await openFromLibrary(tester, 'Alpha');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(workspaceOf(tester).active, isNull);
      expect(workspaceOf(tester).tabs, hasLength(1));
    });
  });

  group('tabs between runs', () {
    final saved = const SavedWorkspace(
      library: 'local|/memory',
      tabs: [
        SavedTab(path: 'Alpha.onf'),
        SavedTab(path: 'Beta.onf'),
      ],
      active: 1,
    );

    testWidgets('the open tabs come back at the start', (tester) async {
      final store = MemoryWorkspaceStore(saved);
      await pumpApp(tester, storage: storage, workspaceStore: store);
      await tester.pumpAndSettle();
      expect(inStrip('Alpha'), findsOneWidget);
      expect(inStrip('Beta'), findsOneWidget);
      final c = workspaceOf(tester);
      expect(c.active!.title, 'Beta');
      expect(c.tabs.first.sleep, TabSleep.deep);
    });

    testWidgets('tabs of the last run are not opened if the setting is off', (
      tester,
    ) async {
      final store = MemoryWorkspaceStore(saved);
      await pumpApp(
        tester,
        storage: storage,
        workspaceStore: store,
        settings: configuredSettings.copyWith(restoreTabs: false),
      );
      expect(_strip, findsNothing);
    });

    testWidgets('opening and closing notes is written down', (tester) async {
      final store = MemoryWorkspaceStore();
      await pumpApp(tester, storage: storage, workspaceStore: store);
      await openFromLibrary(tester, 'Alpha');
      expect([for (final t in store.saved!.tabs) t.path], ['Alpha.onf']);
      expect(store.saved!.active, 0);
      await tester.tap(find.byKey(const Key('tab-close')));
      await tester.pumpAndSettle();
      expect(store.saved!.tabs, isEmpty);
    });

    testWidgets('the setting is in General', (tester) async {
      final store = await pumpApp(tester, storage: storage);
      await tester.tap(find.byTooltip('Settings').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('General'));
      await tester.pumpAndSettle();
      expect(find.text('Reopen tabs on start'), findsOneWidget);
      expect(store.settings.restoreTabs, isTrue);
      await tester.tap(find.text('Reopen tabs on start'));
      await tester.pumpAndSettle();
      expect(store.settings.restoreTabs, isFalse);
    });
  });

  group('what the tabs share', () {
    testWidgets('the pen and the clipboard are the same in every tab', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      final first = tester.widget<EditorScreen>(find.byType(EditorScreen));
      await tester.tap(inStrip('Library'));
      await tester.pumpAndSettle();
      await openFromLibrary(tester, 'Beta');
      final second = tester.widget<EditorScreen>(find.byType(EditorScreen));
      expect(first.tools, isNotNull);
      expect(second.tools, same(first.tools));
      expect(second.clipboard, same(first.clipboard));
      expect(second.editor, isNot(same(first.editor)));
    });

    testWidgets('a copy can be pasted only into the note it came from', (
      tester,
    ) async {
      await pumpApp(tester, storage: storage);
      await openFromLibrary(tester, 'Alpha');
      final alpha = tester.widget<EditorScreen>(find.byType(EditorScreen));
      final clip = alpha.clipboard!;
      expect(clip.clipFor('Alpha.onf'), isNull);
      final tab = workspaceOf(tester).active!;
      draw(tab);
      final selection = SelectionClip(
        ink: [_stroke(1)],
        assets: const [],
        texts: const [],
        bounds: const InkBounds(0, 0, 10, 10),
      );
      clip.set(selection, owner: 'Alpha.onf');
      expect(clip.clipFor('Alpha.onf'), same(selection));
      expect(clip.clipFor('Beta.onf'), isNull);
    });
  });
}
