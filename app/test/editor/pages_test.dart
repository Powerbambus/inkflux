// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/editor_screen.dart';
import 'package:inkflux/editor/page_views.dart';
import 'package:inkflux/editor/tool_store.dart';
import 'package:inkflux/ui/ink_icon.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import 'editor_screen_test.dart';

Future<int> pagesInStorage(Harness h) async {
  final read = await h.storage.read(notePath);
  return (loadDocument(read.bytes) as LoadedDocument).document.pages.length;
}

Future<void> chooseFromMenu(WidgetTester tester, String text) async {
  await tester.tap(find.byKey(const Key('more-menu')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(text));
  await tester.pumpAndSettle();
}

Future<void> settleSave(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 3));
  await tester.pump();
}

String counter(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('page-counter'))).data!;

EditablePage overviewPage(WidgetTester tester, int i) => tester
    .widget<PageThumbnail>(
      find.descendant(
        of: find.byKey(Key('overview-page-$i')),
        matching: find.byType(PageThumbnail),
      ),
    )
    .page;

void main() {
  group('in the editor', () {
    testWidgets('a page can be added and is saved', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      expect(counter(tester), '1 / 1');
      await chooseFromMenu(tester, 'Add page');
      expect(counter(tester), '2 / 2');
      expect(find.byKey(const Key('strip-page-1')), findsOneWidget);
      await settleSave(tester);
      expect(saveText(tester), 'Saved');
      expect(await pagesInStorage(h), 2);
    });

    testWidgets('adding is undone with the undo button', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Add page');
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      expect(counter(tester), '1 / 1');
      await settleSave(tester);
      expect(await pagesInStorage(h), 1);
    });

    testWidgets('a page can be duplicated with its ink', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await drag(tester);
      await chooseFromMenu(tester, 'Duplicate');
      expect(counter(tester), '2 / 2');
      await settleSave(tester);
      expect(await pagesInStorage(h), 2);
      expect(await h.inkInStorage(), 2);
    });

    testWidgets('the last page cannot be deleted', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Delete');
      expect(find.text('A note needs at least one page.'), findsOneWidget);
      expect(counter(tester), '1 / 1');
    });

    testWidgets('deleting a page asks first', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Add page');
      await chooseFromMenu(tester, 'Delete');
      expect(find.text('Delete this page?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(counter(tester), '2 / 2');
      await chooseFromMenu(tester, 'Delete');
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(counter(tester), '1 / 1');
      await settleSave(tester);
      expect(await pagesInStorage(h), 1);
    });

    testWidgets('drawing goes to the page that was added', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Add page');
      await drag(tester);
      await settleSave(tester);
      final read = await h.storage.read(notePath);
      final doc = (loadDocument(read.bytes) as LoadedDocument).document;
      expect(doc.pages[0].content!.layers, isEmpty);
      expect(doc.pages[1].content!.layers.single.ink, hasLength(1));
    });

    testWidgets('the page strip opens a page and can be hidden', (
      tester,
    ) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Add page');
      await tester.tap(find.byKey(const Key('strip-page-0')));
      await tester.pumpAndSettle();
      expect(counter(tester), '1 / 2');
      await tester.tap(find.byKey(const Key('pages-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('page-strip')), findsNothing);
    });

    testWidgets('the arrows go to the next and the previous page', (
      tester,
    ) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Add page');
      await tester.tap(find.byKey(const Key('previous-page')));
      await tester.pumpAndSettle();
      expect(counter(tester), '1 / 2');
      await tester.tap(find.byKey(const Key('next-page')));
      await tester.pumpAndSettle();
      expect(counter(tester), '2 / 2');
    });

    testWidgets('a page of a newer file cannot be added', (tester) async {
      final h = await Harness.create('synthetic-newer-major.onf');
      await pumpEditor(tester, h, confirmed: true);
      await chooseFromMenu(tester, 'Add page');
      expect(
        find.text(
          'The pages of a file from a newer version cannot be changed.',
        ),
        findsOneWidget,
      );
    });
  });

  group('page overview', () {
    Future<Harness> three(WidgetTester tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Add page');
      await chooseFromMenu(tester, 'Add page');
      await chooseFromMenu(tester, 'All pages');
      return h;
    }

    testWidgets('shows all pages and opens one', (tester) async {
      await three(tester);
      expect(find.byKey(const Key('overview-page-2')), findsOneWidget);
      expect(find.text('3 · current'), findsOneWidget);
      await tester.tap(find.byKey(const Key('overview-page-0')));
      await tester.pumpAndSettle();
      expect(counter(tester), '1 / 3');
    });

    testWidgets('adds a page after the current one', (tester) async {
      await three(tester);
      await tester.tap(find.byKey(const Key('overview-add')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('overview-page-3')), findsOneWidget);
    });

    testWidgets('chosen pages can be duplicated in one step', (tester) async {
      await three(tester);
      await tester.tap(find.byKey(const Key('select-toggle')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('overview-page-0')));
      await tester.tap(find.byKey(const Key('overview-page-1')));
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);
      await tester.tap(find.byKey(const Key('action-duplicate')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('overview-page-4')), findsOneWidget);
      expect(find.byKey(const Key('overview-page-5')), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      expect(counter(tester), contains('/ 3'));
    });

    testWidgets('chosen pages are deleted after a question', (tester) async {
      await three(tester);
      await tester.tap(find.byKey(const Key('select-toggle')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('overview-page-0')));
      await tester.tap(find.byKey(const Key('overview-page-1')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('action-delete')));
      await tester.pumpAndSettle();
      expect(find.text('Delete 2 pages?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('overview-page-2')), findsOneWidget);
      await tester.tap(find.byKey(const Key('action-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('overview-page-0')), findsOneWidget);
      expect(find.byKey(const Key('overview-page-1')), findsNothing);
    });

    testWidgets('all pages cannot be deleted', (tester) async {
      await three(tester);
      await tester.tap(find.byKey(const Key('select-toggle')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('action-select-all')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('action-delete')));
      await tester.pumpAndSettle();
      expect(find.text('A note needs at least one page.'), findsOneWidget);
      expect(find.byKey(const Key('overview-page-2')), findsOneWidget);
    });

    testWidgets('one page can be moved to another position', (tester) async {
      await three(tester);
      await tester.tap(find.byKey(const Key('select-toggle')));
      await tester.pump();
      final first = overviewPage(tester, 0);
      await tester.tap(find.byKey(const Key('overview-page-0')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('action-move')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('move-position')), '3');
      await tester.tap(find.widgetWithText(FilledButton, 'Move'));
      await tester.pumpAndSettle();
      expect(overviewPage(tester, 2), same(first));
    });

    testWidgets('moving needs exactly one page', (tester) async {
      await three(tester);
      await tester.tap(find.byKey(const Key('select-toggle')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('overview-page-0')));
      await tester.tap(find.byKey(const Key('overview-page-1')));
      await tester.pump();
      final move = tester.widget<InkWell>(
        find.descendant(
          of: find.byKey(const Key('action-move')),
          matching: find.byType(InkWell),
        ),
      );
      expect(move.onTap, isNull);
    });

    testWidgets('a page dragged onto another takes its place', (tester) async {
      await three(tester);
      final first = overviewPage(tester, 0);
      final g = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('overview-page-0'))),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await g.moveTo(
        tester.getCenter(find.byKey(const Key('overview-page-2'))),
      );
      await tester.pump();
      await g.up();
      await tester.pumpAndSettle();
      expect(overviewPage(tester, 2), same(first));
    });
  });

  group('page strip', () {
    Future<Harness> three(WidgetTester tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Add page');
      await chooseFromMenu(tester, 'Add page');
      return h;
    }

    Future<void> longPress(WidgetTester tester, int i) async {
      await tester.longPress(find.byKey(Key('strip-page-$i')));
      await tester.pumpAndSettle();
    }

    testWidgets('a page is moved with the menu', (tester) async {
      await three(tester);
      final first = tester
          .widget<PageThumbnail>(
            find.descendant(
              of: find.byKey(const Key('strip-page-0')),
              matching: find.byType(PageThumbnail),
            ),
          )
          .page;
      await longPress(tester, 0);
      await tester.tap(find.byKey(const Key('strip-menu-down')));
      await tester.pumpAndSettle();
      final second = tester
          .widget<PageThumbnail>(
            find.descendant(
              of: find.byKey(const Key('strip-page-1')),
              matching: find.byType(PageThumbnail),
            ),
          )
          .page;
      expect(second, same(first));
      await longPress(tester, 1);
      await tester.tap(find.byKey(const Key('strip-menu-move')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('move-position')), '3');
      await tester.tap(find.widgetWithText(FilledButton, 'Move'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<PageThumbnail>(
              find.descendant(
                of: find.byKey(const Key('strip-page-2')),
                matching: find.byType(PageThumbnail),
              ),
            )
            .page,
        same(first),
      );
    });

    testWidgets('a page is deleted with the menu, after a question', (
      tester,
    ) async {
      await three(tester);
      await longPress(tester, 0);
      await tester.tap(find.byKey(const Key('strip-menu-delete')));
      await tester.pumpAndSettle();
      expect(find.text('Delete this page?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('strip-page-1')), findsOneWidget);
      expect(find.byKey(const Key('strip-page-2')), findsNothing);
    });
  });

  group('page overview tools', () {
    Future<void> overview(WidgetTester tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await chooseFromMenu(tester, 'Add page');
      await chooseFromMenu(tester, 'Add page');
      await chooseFromMenu(tester, 'All pages');
    }

    EditablePage pageAt(WidgetTester tester, int i) => tester
        .widget<PageThumbnail>(
          find.descendant(
            of: find.byKey(Key('overview-page-$i')),
            matching: find.byType(PageThumbnail),
          ),
        )
        .page;

    testWidgets('select all chooses every page, and again none', (
      tester,
    ) async {
      await overview(tester);
      await tester.tap(find.byKey(const Key('select-toggle')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('action-select-all')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('action-duplicate')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('overview-page-5')), findsOneWidget);
      await tester.tap(find.byKey(const Key('action-select-all')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('action-select-all')));
      await tester.pump();
      expect(find.text('Select all'), findsOneWidget);
    });

    testWidgets('a blank page is inserted after the chosen one', (
      tester,
    ) async {
      await overview(tester);
      await tester.tap(find.byKey(const Key('select-toggle')));
      await tester.pump();
      final first = pageAt(tester, 0);
      await tester.tap(find.byKey(const Key('overview-page-0')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('action-insert')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('overview-page-3')), findsOneWidget);
      expect(pageAt(tester, 0), same(first));
    });

    testWidgets('undo and redo work in the overview', (tester) async {
      await overview(tester);
      await tester.tap(find.byKey(const Key('overview-add')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('overview-page-3')), findsOneWidget);
      await tester.tap(find.byKey(const Key('overview-undo')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('overview-page-3')), findsNothing);
      await tester.tap(find.byKey(const Key('overview-redo')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('overview-page-3')), findsOneWidget);
    });
  });

  group('tool settings', () {
    testWidgets('the saved tools are used and changes are saved', (
      tester,
    ) async {
      final store = MemoryToolStore({
        'tool': 'ballpoint',
        'colors': {'ballpoint': 0xFFE5484D},
        'widths': {'ballpoint': 110},
      });
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h, toolStore: store);
      await tester.pump();
      await drag(tester);
      await settleSave(tester);
      final read = await h.storage.read(notePath);
      final doc = (loadDocument(read.bytes) as LoadedDocument).document;
      final stroke = doc.pages[0].content!.layers.single.ink.single as Stroke;
      expect(stroke.baseWidth, 110);
      expect(stroke.color.red, 229);

      await tester.tap(find.byKey(const Key('width-0')));
      await tester.pump(const Duration(seconds: 1));
      expect(store.saves, 1);
      expect((store.json! as Map)['widths'], containsPair('ballpoint', 30));
    });
  });

  group('file name', () {
    testWidgets('the title renames the file and later saves follow it', (
      tester,
    ) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      expect(find.text('Note'), findsOneWidget);
      await tester.tap(find.byKey(const Key('file-title')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Physics');
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(find.text('Physics'), findsOneWidget);
      final renamed = StoragePath.parse('Physics.onf');
      expect(await h.storage.stat(renamed), isNotNull);
      expect(await h.storage.stat(notePath), isNull);
      await drag(tester);
      await settleSave(tester);
      // The change went to the new file, without a conflict.
      expect(find.textContaining('changed elsewhere'), findsNothing);
      final read = await h.storage.read(renamed);
      final doc = (loadDocument(read.bytes) as LoadedDocument).document;
      expect(doc.pages[0].content!.layers.single.ink, hasLength(1));
    });

    testWidgets('a name that is taken is refused', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await h.storage.write(StoragePath.parse('Other.onf'), h.bytes);
      await pumpEditor(tester, h);
      await tester.tap(find.byKey(const Key('file-title')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'other');
      await tester.tap(find.widgetWithText(FilledButton, 'Rename'));
      await tester.pumpAndSettle();
      expect(await h.storage.stat(notePath), isNotNull);
      expect(find.text('Note'), findsOneWidget);
    });
  });

  group('phone layout', () {
    testWidgets(
      'the tools are at the bottom and the pages button opens the overview',
      (tester) async {
        final h = await Harness.create('synthetic-minimal.onf');
        await pumpEditor(tester, h, size: const Size(390, 844));
        expect(find.byKey(const Key('page-strip')), findsNothing);
        expect(find.byKey(const Key('tool-pen')), findsOneWidget);
        await tester.tap(find.byKey(const Key('pages-button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('overview-page-0')), findsOneWidget);
        expect(find.byType(EditorScreen, skipOffstage: false), findsOneWidget);
      },
    );

    testWidgets('the colour button opens the pen settings', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h, size: const Size(390, 844));
      await tester.tap(find.byKey(const Key('color-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('width-1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('pen-settings-button')));
      await tester.pumpAndSettle();
      expect(find.text('Pen settings'), findsOneWidget);
      expect(find.byKey(const Key('brush-fountain')), findsOneWidget);
    });
  });

  group('wide toolbar', () {
    testWidgets('colours and widths of the selected tool', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await tester.tap(find.byKey(const Key('width-2')));
      await tester.tap(find.byKey(Key('swatch-${penPaletteRed()}')));
      await tester.pump();
      await drag(tester);
      await settleSave(tester);
      final read = await h.storage.read(notePath);
      final doc = (loadDocument(read.bytes) as LoadedDocument).document;
      final stroke = doc.pages[0].content!.layers.single.ink.single as Stroke;
      expect(stroke.baseWidth, 110);
      expect(stroke.color.red, 229);
    });
  });

  group('icons', () {
    test('every icon of the design can be drawn', () {
      final all = <InkIconData>[
        InkIcons.back,
        InkIcons.chevronLeft,
        InkIcons.chevronRight,
        InkIcons.undo,
        InkIcons.redo,
        InkIcons.pages,
        InkIcons.more,
        InkIcons.plus,
        InkIcons.check,
        InkIcons.close,
        InkIcons.ballpoint,
        InkIcons.fountain,
        InkIcons.pencil,
        InkIcons.highlighter,
        InkIcons.eraser,
        InkIcons.duplicate,
        InkIcons.trash,
        InkIcons.moveTo,
        InkIcons.select,
        InkIcons.selectInk,
        InkIcons.brokenPage,
      ];
      for (final icon in all) {
        for (final d in icon.paths) {
          final bounds = parseSvgPath(d).getBounds();
          expect(bounds.width + bounds.height, greaterThan(0), reason: d);
          expect(bounds.left, greaterThanOrEqualTo(-1), reason: d);
          expect(bounds.right, lessThanOrEqualTo(25), reason: d);
          expect(bounds.top, greaterThanOrEqualTo(-1), reason: d);
          expect(bounds.bottom, lessThanOrEqualTo(25), reason: d);
        }
      }
    });

    test('the path parser handles relative commands, arcs and shorthand', () {
      final b = parseSvgPath('M4 4h16v16H4z').getBounds();
      expect(b.size, const Size(16, 16));
      // The flags of an arc may be written together with the number.
      final arc = parseSvgPath('M4 12a2 2 0 013 3').getBounds();
      expect(arc.isEmpty, isFalse);
      expect(() => parseSvgPath('M1 1X2 2'), throwsFormatException);
    });
  });
}

String penPaletteRed() => 'ffe5484d';
