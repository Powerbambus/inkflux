// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/ui/library_cards.dart';
import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_sync/inkflux_sync.dart';

import 'helpers.dart';

Uint8List bytes(String s) => Uint8List.fromList(s.codeUnits);

class _Shared extends LimitedStorage {
  _Shared(NoteStorage inner) : super(inner, 10);

  @override
  Future<void> close() async {}
}

void main() {
  late MemoryStorage cache;
  late MemoryStorage server;
  late CachedIndexStore index;
  late CloudCacheStorage view;

  Future<void> pumpLibrary(WidgetTester tester, {bool offline = false}) async {
    cache = newStorage();
    server = newStorage();
    index = CachedIndexStore(MemorySyncIndexStore());
    final idx = await index.load();
    // Here.pdf: downloaded and synced. Cloud.pdf: on the server only.
    await server.write(p('Here.pdf'), bytes('here'));
    await server.write(p('Cloud.pdf'), bytes('cloud bytes'));
    final local = await cache.write(p('Here.pdf'), bytes('here'));
    idx[p('Here.pdf')] = SyncRecord(
      kind: EntryKind.pdf,
      local: local,
      remote: (await server.stat(p('Here.pdf')))!.version,
      size: 4,
    );
    idx[p('Cloud.pdf')] = SyncRecord(
      kind: EntryKind.pdf,
      remote: (await server.stat(p('Cloud.pdf')))!.version,
      size: 11,
      modified: testNow,
    );
    view = CloudCacheStorage(
      inner: cache,
      files: LazyFiles(
        local: cache,
        openRemote: () async {
          if (!offline) return _Shared(server);
          return _Shared(newStorage()..simulateOffline());
        },
        indexStore: index,
      ),
    );
    await pumpApp(tester, storage: cache, storageFactory: (_) => view);
  }

  Finder cardOf(String name) =>
      find.ancestor(of: find.text(name), matching: find.byType(NoteCard));

  Future<void> openMenu(WidgetTester tester, String name) async {
    await tester.tap(
      find.descendant(
        of: cardOf(name),
        matching: find.byTooltip('More actions'),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('files on the server only and downloaded ones are marked', (
    tester,
  ) async {
    await pumpLibrary(tester);
    expect(cardOf('Cloud.pdf'), findsOneWidget);
    expect(
      find.descendant(
        of: cardOf('Cloud.pdf'),
        matching: find.byTooltip('Not downloaded yet'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: cardOf('Here.pdf'),
        matching: find.byTooltip('Available offline'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the menu offers what fits the state of the file', (
    tester,
  ) async {
    await pumpLibrary(tester);
    await openMenu(tester, 'Cloud.pdf');
    expect(find.text('Download for offline use'), findsOneWidget);
    expect(find.text('Remove download'), findsNothing);
    await tester.tapAt(const Offset(5, 5)); // close the menu
    await tester.pumpAndSettle();

    await openMenu(tester, 'Here.pdf');
    expect(find.text('Remove download'), findsOneWidget);
    expect(find.text('Download for offline use'), findsNothing);
  });

  testWidgets('Remove download frees the copy and keeps the file', (
    tester,
  ) async {
    await pumpLibrary(tester);
    await openMenu(tester, 'Here.pdf');
    await tester.tap(find.text('Remove download'));
    await tester.pumpAndSettle();

    expect(await cache.stat(p('Here.pdf')), isNull);
    expect(await server.stat(p('Here.pdf')), isNotNull);
    expect(find.byTooltip('Not downloaded yet'), findsNWidgets(2));
    expect(find.byTooltip('Available offline'), findsNothing);
    expect(
      find.text('The download was removed. The file is still on the server.'),
      findsOneWidget,
    );
  });

  testWidgets('Remove download keeps a copy that was changed here', (
    tester,
  ) async {
    await pumpLibrary(tester);
    await cache.write(p('Here.pdf'), bytes('edited'), overwrite: true);
    await openMenu(tester, 'Here.pdf');
    await tester.tap(find.text('Remove download'));
    await tester.pumpAndSettle();
    expect(await cache.stat(p('Here.pdf')), isNotNull);
    expect(find.textContaining('was kept'), findsOneWidget);
  });

  testWidgets('Download fetches the file and marks it as available', (
    tester,
  ) async {
    await pumpLibrary(tester);
    await openMenu(tester, 'Cloud.pdf');
    await tester.tap(find.text('Download for offline use'));
    await tester.pumpAndSettle();

    expect(await cache.stat(p('Cloud.pdf')), isNotNull);
    expect(find.byTooltip('Available offline'), findsNWidgets(2));
    expect(find.byTooltip('Not downloaded yet'), findsNothing);
    expect(find.textContaining('Downloading'), findsNothing);
  });

  testWidgets('Download offline says so and leaves the file cloud-only', (
    tester,
  ) async {
    await pumpLibrary(tester, offline: true);
    await openMenu(tester, 'Cloud.pdf');
    await tester.tap(find.text('Download for offline use'));
    await tester.pumpAndSettle();

    expect(await cache.stat(p('Cloud.pdf')), isNull);
    expect(find.textContaining('Downloading'), findsNothing);
    expect(find.byTooltip('Not downloaded yet'), findsOneWidget);
  });
}
