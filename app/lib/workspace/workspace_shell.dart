// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../editor/editor_screen.dart';
import '../editor/shared_clipboard.dart';
import '../editor/tool_state.dart';
import '../editor/tool_store.dart';
import '../l10n/app_localizations.dart';
import '../settings/settings_scope.dart';
import '../viewer/viewer_screen.dart';
import 'tab_pages.dart';
import 'tab_strip.dart';
import 'workspace_controller.dart';
import 'workspace_scope.dart';

/// The home of the app once a library is open: the library, and the open
/// notes as tabs. It owns what all tabs share: the pen, color and width, and
/// the clipboard.
///
/// Wide screens show a strip of tabs above the page; a phone shows a button
/// with the count in the top bar of a note (see `TabCountButton`). Only the
/// shown tab is built; the others sleep (see [TabSleep]).
class WorkspaceShell extends StatefulWidget {
  const WorkspaceShell({
    super.key,
    required this.controller,
    required this.library,
  });

  final WorkspaceController controller;

  /// The library screen: the first tab, which stays when notes are open.
  final Widget library;

  @override
  State<WorkspaceShell> createState() => _WorkspaceShellState();
}

class _WorkspaceShellState extends State<WorkspaceShell>
    with WidgetsBindingObserver {
  final _tools = ToolState();
  final _clipboard = SharedClipboard();
  ToolStatePersistence? _toolSaver;
  bool _toolsReady = false;

  WorkspaceController get _c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _c.confirmDiscard = _askDiscard;
    _c.addListener(_onController);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_toolsReady) return;
    _toolsReady = true;
    // The tools are loaded once for all tabs, as one editor did before.
    final settings = SettingsScope.read(context);
    final store = ToolStoreScope.maybeOf(context);
    final fingerDraws = !settings.input.onlyPenDraws;
    if (store != null && settings.editor.rememberTool) {
      final saver = ToolStatePersistence(_tools, store);
      _toolSaver = saver;
      // The setting decides who draws; the toolbar switch changes it for
      // this run only.
      unawaited(saver.ready.then((_) => _tools.fingerDraws = fingerDraws));
    } else {
      _tools.fingerDraws = fingerDraws;
    }
  }

  @override
  void didUpdateWidget(WorkspaceShell old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller
        ..removeListener(_onController)
        ..confirmDiscard = null;
      widget.controller
        ..confirmDiscard = _askDiscard
        ..addListener(_onController);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _c.removeListener(_onController);
    _c.confirmDiscard = null;
    unawaited(_toolSaver?.dispose());
    _tools.dispose();
    super.dispose();
  }

  @override
  void didHaveMemoryPressure() => _c.onMemoryPressure();

  /// The window is closed: the shown note is saved first. If that is not
  /// possible and the user stays, the app stays open.
  @override
  Future<AppExitResponse> didRequestAppExit() async =>
      await _c.flushActive() ? AppExitResponse.exit : AppExitResponse.cancel;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _c.persist();
  }

  /// Tells the user what happened while a tab woke up.
  void _onController() {
    final tab = _c.active;
    if (tab == null || tab.waking) return;
    if (tab.takeNotice() != TabNotice.reloaded) return;
    final name = tab.title;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.tabReloaded(name))));
    });
  }

  /// The tab cannot be left: its save failed or the file changed elsewhere.
  Future<bool> _askDiscard(NoteTab tab, bool conflict) async {
    final l10n = AppLocalizations.of(context);
    final discard = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(l10n.tabSaveFailedTitle(tab.title)),
        content: Text(conflict ? l10n.tabConflictBody : l10n.tabSaveFailedBody),
        actions: [
          TextButton(
            key: const Key('tab-discard'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.leaveDiscard),
          ),
          FilledButton(
            key: const Key('tab-stay'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.tabStay),
          ),
        ],
      ),
    );
    return discard ?? false;
  }

  // --- keyboard ----------------------------------------------------------------

  /// Shows the tab [step] places away; the library is the first of all.
  void _cycle(int step) {
    final all = <NoteTab?>[null, ..._c.tabs];
    final at = all.indexWhere((t) => identical(t, _c.active));
    final next = (at + step) % all.length;
    unawaited(_c.activate(all[next < 0 ? next + all.length : next]));
  }

  void _jump(int number) {
    final all = <NoteTab?>[null, ..._c.tabs];
    final index = number == 9 ? all.length - 1 : number - 1;
    if (index >= 0 && index < all.length) unawaited(_c.activate(all[index]));
  }

  Map<ShortcutActivator, VoidCallback> get _bindings => {
    const SingleActivator(LogicalKeyboardKey.keyW, control: true): () {
      final tab = _c.active;
      if (tab != null) unawaited(_c.close(tab));
    },
    const SingleActivator(LogicalKeyboardKey.tab, control: true): () =>
        _cycle(1),
    const SingleActivator(
      LogicalKeyboardKey.tab,
      control: true,
      shift: true,
    ): () =>
        _cycle(-1),
    const SingleActivator(LogicalKeyboardKey.pageDown, control: true): () =>
        _cycle(1),
    const SingleActivator(LogicalKeyboardKey.pageUp, control: true): () =>
        _cycle(-1),
    for (var n = 1; n <= 9; n++)
      SingleActivator(
        [
          LogicalKeyboardKey.digit1,
          LogicalKeyboardKey.digit2,
          LogicalKeyboardKey.digit3,
          LogicalKeyboardKey.digit4,
          LogicalKeyboardKey.digit5,
          LogicalKeyboardKey.digit6,
          LogicalKeyboardKey.digit7,
          LogicalKeyboardKey.digit8,
          LogicalKeyboardKey.digit9,
        ][n - 1],
        control: true,
      ): () =>
          _jump(n),
  };

  // --- build -------------------------------------------------------------------

  void _toLibrary() => unawaited(_c.activate(null));

  Widget _page(NoteTab tab) {
    if (tab.problem == TabProblem.missing) {
      return MissingNotePage(
        key: ValueKey('gone-${tab.id}'),
        name: tab.title,
        onBackToLibrary: _toLibrary,
        onClose: () => unawaited(_c.close(tab)),
      );
    }
    if (tab.problem == TabProblem.unreadable) {
      return UnreadableNotePage(
        key: ValueKey('error-${tab.id}'),
        name: tab.title,
        error: tab.error,
        onRetry: () => unawaited(_c.retry(tab)),
        onBackToLibrary: _toLibrary,
        onClose: () => unawaited(_c.close(tab)),
      );
    }
    final document = tab.document;
    if (tab.waking || tab.sleep != TabSleep.awake || document == null) {
      // A quick wake-up shows an empty page for a moment, not a message.
      return tab.slowWake
          ? WakingPage(
              key: ValueKey('waking-${tab.id}'),
              name: tab.title,
              onBack: _toLibrary,
            )
          : ColoredBox(
              key: ValueKey('waking-${tab.id}'),
              color: Theme.of(context).scaffoldBackgroundColor,
            );
    }
    final key = ValueKey('note-${tab.id}-${tab.generation}');
    if (tab.kind == NoteTabKind.viewer) {
      return ViewerScreen(key: key, document: document, onBack: _toLibrary);
    }
    return EditorScreen(
      key: key,
      document: document,
      bytes: tab.bytes!,
      storage: _c.storage,
      path: tab.path,
      token: tab.token!,
      writeThumbnail: _c.writeThumbnails,
      editor: tab.editor,
      session: tab.session,
      tools: _tools,
      clipboard: _clipboard,
      onBack: _toLibrary,
      onLeaving: (finish, resolve) {
        tab.finishEdits = finish;
        tab.resolveConflict = resolve;
      },
      initialPage: tab.page,
      onPageChanged: (p) => _c.pageChanged(tab, p),
      resources: tab.resources,
      onResources: (r) => tab.resources = r,
      initialZoom: tab.viewZoom,
      initialOffset: tab.viewOffset,
      onViewChanged: (zoom, offset) {
        tab.viewZoom = zoom;
        tab.viewOffset = offset;
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 720;
    return WorkspaceScope(
      controller: _c,
      child: CallbackShortcuts(
        bindings: _bindings,
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: ListenableBuilder(
            listenable: Listenable.merge([_c, _c.fullscreen]),
            builder: (context, _) {
              final showStrip =
                  wide && _c.tabs.isNotEmpty && !_c.fullscreen.value;
              final active = _c.active;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showStrip)
                    SafeArea(
                      key: const ValueKey('workspace-strip'),
                      bottom: false,
                      child: TabStrip(controller: _c),
                    ),
                  Expanded(
                    key: const ValueKey('workspace-body'),
                    // The strip took the status bar's place.
                    child: MediaQuery.removePadding(
                      context: context,
                      removeTop: showStrip,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Offstage(
                            offstage: active != null,
                            child: TickerMode(
                              enabled: active == null,
                              child: widget.library,
                            ),
                          ),
                          if (active != null) _page(active),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
