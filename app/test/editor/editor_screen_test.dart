// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/editor/tool_state.dart';
import 'package:inkflux/settings/app_settings.dart';
import 'package:inkflux/settings/settings_scope.dart';
import 'package:inkflux/editor/editor_screen.dart';
import 'package:inkflux/editor/tool_store.dart';
import 'package:inkflux/exchange/file_exchange.dart';
import 'package:inkflux/editor/editor_viewport.dart';
import 'package:inkflux/l10n/app_localizations.dart';
import 'package:inkflux/theme/app_theme.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

Uint8List corpus(String name) =>
    File('../testdata/onf/$name').readAsBytesSync();

final notePath = StoragePath.parse('Note.onf');

class Harness {
  Harness(this.storage, this.bytes, this.token);

  final MemoryStorage storage;
  final Uint8List bytes;
  final VersionToken token;

  static Future<Harness> create(String file) async {
    final storage = MemoryStorage();
    final bytes = corpus(file);
    final token = await storage.write(notePath, bytes);
    return Harness(storage, bytes, token);
  }

  Future<int> inkInStorage([StoragePath? path]) async {
    final read = await storage.read(path ?? notePath);
    final doc = (loadDocument(read.bytes) as LoadedDocument).document;
    var n = 0;
    for (final p in doc.pages) {
      for (final l in p.content?.layers ?? const <PageLayer>[]) {
        n += l.ink.length;
      }
    }
    return n;
  }
}

Future<void> pumpEditor(
  WidgetTester tester,
  Harness h, {
  Size size = const Size(1000, 1400),
  bool confirmed = false,
  ToolStore? toolStore,
  FileExchange? exchange,
  AppSettings? settings,
  bool thumbnail = false,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final doc = (loadDocument(
    h.bytes,
    confirmedNewerMajor: confirmed,
  ) as LoadedDocument).document;
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: buildTheme(Brightness.light),
      home: ExchangeScopeIf(
        exchange: exchange,
        child: SettingsScope(
          notifier: settings == null
              ? null
              : SettingsController(MemorySettingsStore(settings), settings),
          child: ToolStoreScope(
            store: toolStore,
            child: Navigator(
              onGenerateRoute: (_) => MaterialPageRoute<void>(
                builder: (_) => EditorScreen(
                  document: doc,
                  bytes: h.bytes,
                  storage: h.storage,
                  path: notePath,
                  token: h.token,
                  autosaveDelay: settings == null
                      ? const Duration(seconds: 2)
                      : null,
                  writeThumbnail: thumbnail,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

/// The [ExchangeScope] if there is an exchange, else just [child].
class ExchangeScopeIf extends StatelessWidget {
  const ExchangeScopeIf({super.key, this.exchange, required this.child});

  final FileExchange? exchange;
  final Widget child;

  @override
  Widget build(BuildContext context) => exchange == null
      ? child
      : ExchangeScope(exchange: exchange!, child: child);
}

Offset onPage(WidgetTester tester, double dx, double dy) =>
    tester.getTopLeft(find.byType(EditorViewport)) + Offset(dx, dy);

Future<void> drag(
  WidgetTester tester, {
  PointerDeviceKind kind = PointerDeviceKind.stylus,
  int buttons = 0,
  Offset from = const Offset(200, 200),
  Offset to = const Offset(500, 300),
}) async {
  final g = await tester.startGesture(
    onPage(tester, from.dx, from.dy),
    kind: kind,
    buttons: buttons,
  );
  for (var i = 1; i <= 5; i++) {
    await g.moveTo(
      onPage(
        tester,
        from.dx + (to.dx - from.dx) * i / 5,
        from.dy + (to.dy - from.dy) * i / 5,
      ),
    );
  }
  await g.up();
  await tester.pump();
}

bool undoEnabled(WidgetTester tester) =>
    tester
        .widget<IconButton>(
          find.byWidgetPredicate((w) => w is IconButton && w.tooltip == 'Undo'),
        )
        .onPressed !=
    null;

String saveText(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const Key('save-state'))).data!;

Future<void> pickTool(WidgetTester tester, String name) async {
  await tester.tap(find.byKey(Key('tool-$name')));
  await tester.pump();
}

void main() {
  testWidgets('a stylus draws a stroke that is saved by itself', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    expect(undoEnabled(tester), isFalse);
    expect(saveText(tester), 'Saved');
    await drag(tester);
    expect(undoEnabled(tester), isTrue);
    expect(saveText(tester), 'Unsaved changes');
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(saveText(tester), 'Saved');
    expect(await h.inkInStorage(), 1);
  });

  testWidgets('undo and redo change the saved result', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(tester);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(await h.inkInStorage(), 0);
    await tester.tap(find.byTooltip('Redo'));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(await h.inkInStorage(), 1);
  });

  testWidgets('a finger moves the page and does not draw', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(tester, kind: PointerDeviceKind.touch);
    expect(undoEnabled(tester), isFalse);
  });

  testWidgets('with "draw with finger" a finger draws', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await pickTool(tester, 'pen'); // selected: opens the settings
    await tester.pumpAndSettle();
    expect(find.text('Pen settings'), findsOneWidget);
    await tester.tap(find.text('Draw with finger'));
    await tester.pump();
    await tester.tapAt(const Offset(500, 100)); // close the sheet
    await tester.pumpAndSettle();
    await drag(tester, kind: PointerDeviceKind.touch);
    expect(undoEnabled(tester), isTrue);
  });

  testWidgets('a cancelled pointer drops the stroke', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    final g = await tester.startGesture(
      onPage(tester, 200, 200),
      kind: PointerDeviceKind.stylus,
    );
    await g.moveTo(onPage(tester, 300, 250));
    await g.cancel();
    await tester.pump();
    expect(undoEnabled(tester), isFalse);
    expect(saveText(tester), 'Saved');
  });

  testWidgets('a tap with the stylus makes a dot', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    final g = await tester.startGesture(
      onPage(tester, 200, 200),
      kind: PointerDeviceKind.stylus,
    );
    await g.up();
    await tester.pump();
    expect(undoEnabled(tester), isTrue);
  });

  testWidgets('every pen draws and is saved with its own tool type', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    var y = 150.0;
    for (final tool in ['ballpoint', 'fountain', 'pencil', 'highlighter']) {
      if (tool == 'highlighter') {
        await pickTool(tester, 'highlighter');
      } else if (tool != 'ballpoint') {
        // The brush is chosen in the settings of the pen.
        await pickTool(tester, 'pen');
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('brush-$tool')));
        await tester.pump();
        await tester.tapAt(const Offset(500, 100));
        await tester.pumpAndSettle();
      }
      await drag(tester, from: Offset(200, y), to: Offset(500, y + 20));
      y += 100;
    }
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    final read = await h.storage.read(notePath);
    final doc = (loadDocument(read.bytes) as LoadedDocument).document;
    final tools = [
      for (final l in doc.pages[0].content!.layers)
        for (final i in l.ink) i.tool,
    ];
    expect(tools, [
      PenTool.ballpoint,
      PenTool.fountain,
      PenTool.pencil,
      PenTool.highlighter,
    ]);
  });

  testWidgets('the eraser mode is chosen in the toolbar, with the eraser', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    final tools = tester
        .widget<EditorViewport>(find.byType(EditorViewport))
        .tools;
    expect(find.byKey(const Key('eraser-mode')), findsNothing);
    await pickTool(tester, 'eraser');
    expect(find.byKey(const Key('eraser-mode')), findsOneWidget);
    expect(tools.eraserMode, EraserMode.wholeStroke);
    await tester.tap(find.byTooltip('Part of a stroke'));
    await tester.pump();
    expect(tools.eraserMode, EraserMode.partialStroke);
    await pickTool(tester, 'select');
    expect(find.byKey(const Key('eraser-mode')), findsNothing);
  });

  testWidgets('the eraser removes strokes; one drag is one undo step', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(
      tester,
      from: const Offset(200, 200),
      to: const Offset(400, 200),
    );
    await drag(
      tester,
      from: const Offset(200, 260),
      to: const Offset(400, 260),
    );
    await pickTool(tester, 'eraser');
    await drag(
      tester,
      from: const Offset(300, 150),
      to: const Offset(300, 320),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(await h.inkInStorage(), 0);
    // One undo brings both strokes back.
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(await h.inkInStorage(), 2);
  });

  testWidgets('the partial eraser cuts a stroke in two; one undo joins it', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(
      tester,
      from: const Offset(200, 200),
      to: const Offset(600, 200),
    );
    await pickTool(tester, 'eraser');
    await tester.tap(find.byTooltip('Part of a stroke'));
    await tester.pump();
    await drag(
      tester,
      from: const Offset(400, 150),
      to: const Offset(400, 250),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(await h.inkInStorage(), 2);
    await tester.tap(find.byTooltip('Undo'));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(await h.inkInStorage(), 1);
  });

  testWidgets('the inverted end of the stylus erases', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(
      tester,
      from: const Offset(200, 200),
      to: const Offset(400, 200),
    );
    await drag(
      tester,
      kind: PointerDeviceKind.invertedStylus,
      from: const Offset(300, 150),
      to: const Offset(300, 250),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(await h.inkInStorage(), 0);
  });

  testWidgets('the stylus side button erases', (tester) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(
      tester,
      from: const Offset(200, 200),
      to: const Offset(400, 200),
    );
    await drag(
      tester,
      buttons: kSecondaryStylusButton,
      from: const Offset(300, 150),
      to: const Offset(300, 250),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(await h.inkInStorage(), 0);
  });

  testWidgets('the S Pen button (primary stylus button) erases', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-minimal.onf');
    await pumpEditor(tester, h);
    await drag(
      tester,
      from: const Offset(200, 200),
      to: const Offset(400, 200),
    );
    await drag(
      tester,
      buttons: kPrimaryStylusButton,
      from: const Offset(300, 150),
      to: const Offset(300, 250),
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(await h.inkInStorage(), 0);
  });

  testWidgets('a page that cannot be read says so and is not drawn on', (
    tester,
  ) async {
    final h = await Harness.create('synthetic-faulty-pages.onf');
    await pumpEditor(tester, h);
    // Scroll the unreadable page into view with the wheel.
    final viewport = tester.state<EditorViewportState>(
      find.byType(EditorViewport),
    );
    final doc = (loadDocument(h.bytes) as LoadedDocument).document;
    final bad = doc.pages.indexWhere((p) => !p.isReadable);
    expect(bad, greaterThanOrEqualTo(0));
    viewport.showPage(bad);
    await tester.pump();
    await drag(tester);
    expect(
      find.text('This page could not be read and cannot be edited.'),
      findsOneWidget,
    );
    expect(undoEnabled(tester), isFalse);
  });

  group('conflicts', () {
    testWidgets(
      'a change elsewhere opens the dialog; saving a copy keeps both',
      (tester) async {
        final h = await Harness.create('synthetic-minimal.onf');
        await pumpEditor(tester, h);
        final theirs = corpus('synthetic-layers.onf');
        h.storage.externalWrite(notePath, theirs);
        await drag(tester);
        await tester.pump(const Duration(seconds: 3));
        await tester.pump();
        expect(find.text('Note.onf was changed elsewhere'), findsOneWidget);
        expect(saveText(tester), 'Changed elsewhere');
        // Nothing was overwritten.
        expect((await h.storage.read(notePath)).bytes, theirs);
        await tester.tap(find.text('Save mine as a copy'));
        await tester.pumpAndSettle();
        final files = await h.storage.list(StoragePath.root);
        final copy = files.firstWhere((e) => e.name.contains('conflict'));
        expect(await h.inkInStorage(copy.path), 1);
        expect((await h.storage.read(notePath)).bytes, theirs);
        expect(saveText(tester), 'Saved');
      },
    );

    testWidgets('overwriting asks first', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      h.storage.externalWrite(notePath, corpus('synthetic-layers.onf'));
      await drag(tester);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      await tester.tap(find.text('Overwrite with mine'));
      await tester.pumpAndSettle();
      expect(find.text('Overwrite the other version?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(await h.inkInStorage(), isNot(1)); // still theirs
      expect(saveText(tester), 'Changed elsewhere');
    });

    testWidgets('"decide later" keeps the state and the edits', (tester) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      h.storage.externalWrite(notePath, corpus('synthetic-layers.onf'));
      await drag(tester);
      await tester.pump(const Duration(seconds: 3));
      await tester.pump();
      await tester.tap(find.text('Decide later'));
      await tester.pumpAndSettle();
      expect(saveText(tester), 'Changed elsewhere');
      expect(undoEnabled(tester), isTrue);
    });
  });

  group('leaving', () {
    testWidgets('unsaved work is saved when the back button is pressed', (
      tester,
    ) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await drag(tester);
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(await h.inkInStorage(), 1);
    });

    testWidgets('a failed save asks before the work is thrown away', (
      tester,
    ) async {
      final h = await Harness.create('synthetic-minimal.onf');
      await pumpEditor(tester, h);
      await drag(tester);
      h.storage.simulateDiskFull();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(find.text('Leave without saving?'), findsOneWidget);
      await tester.tap(find.text('Keep editing'));
      await tester.pumpAndSettle();
      expect(find.byType(EditorScreen), findsOneWidget);
      expect(saveText(tester), 'Not saved');
    });
  });
}
