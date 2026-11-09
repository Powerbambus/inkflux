// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../editor/editor_session.dart';
import '../editor/render_resources.dart';
import 'workspace_store.dart';

/// What a tab shows.
enum NoteTabKind {
  /// A note with at least one page that can be edited.
  editor,

  /// A note that can only be read (no editable page, or a PDF viewer).
  viewer,
}

/// How much of a tab is kept in memory.
///
/// - [awake]: the visible tab. Its editor and save session run.
/// - [light]: nothing runs. The editor with its undo history and the (saved)
///   session are kept; everything that was drawn (tiles, pictures, page
///   thumbnails) is gone because the screen is gone.
/// - [deep]: only the path, the version of the saved file and the page are
///   kept. Waking reads the file again.
///
/// A tab only goes to sleep after everything is saved, so a sleeping tab never
/// holds unsaved work.
enum TabSleep { awake, light, deep }

/// Why a tab shows no note.
enum TabProblem {
  none,

  /// The file was moved, renamed or deleted while the tab was asleep.
  missing,

  /// The file could not be read or is not a valid note.
  unreadable,
}

/// A message for the user that the tab produced while it woke up.
enum TabNotice {
  none,

  /// The file had changed, so it was read again and the undo history of the
  /// tab was cleared.
  reloaded,
}

/// One open note.
class NoteTab extends ChangeNotifier {
  NoteTab({
    required this.id,
    required this.path,
    required this.lastActive,
    this.page = 1,
  });

  final int id;

  /// Where the note is stored. Follows renames and "save as copy" made in the
  /// editor.
  StoragePath path;

  NoteTabKind kind = NoteTabKind.editor;
  TabSleep sleep = TabSleep.deep;
  TabProblem problem = TabProblem.none;
  Object? error;

  /// The tab is being woken up (its file is read).
  bool waking = false;

  /// The wake-up takes long enough to be worth a message. A quick one shows
  /// nothing: the user sees the tab at once.
  bool slowWake = false;

  /// The page (1-based) in view, and the number of pages if known.
  int page;
  int pageCount = 0;

  DateTime lastActive;

  /// Where the view was when the tab was left: zoom, and the position of the
  /// pages on the screen. Null until the user has looked at the note.
  double? viewZoom;
  Offset? viewOffset;

  /// Counts the times the live objects were replaced, so a screen built for
  /// the old ones is not reused.
  int generation = 0;

  /// The version of the file that is saved, while the tab is not awake.
  VersionToken? token;

  /// The user already confirmed a note of a newer major version.
  bool confirmedNewerMajor = false;

  // The live part (awake and light).
  Document? document;
  Uint8List? bytes;
  NoteEditor? editor;
  EditorSession? session;

  /// The pictures, tiles and thumbnails; kept while the tab is warm (see
  /// [WorkspaceController.maxWarm]), so that it shows at once.
  EditorRenderResources? resources;

  /// Set by the editor screen: finishes a text edit that is in progress.
  VoidCallback? finishEdits;

  /// Set by the editor screen: asks the user how to resolve a conflict.
  VoidCallback? resolveConflict;

  TabNotice _notice = TabNotice.none;

  /// The title: the file name without the extension.
  String get title {
    final name = path.name;
    return name.toLowerCase().endsWith(noteExtension)
        ? name.substring(0, name.length - noteExtension.length)
        : name;
  }

  /// Whether the tab holds objects that must be disposed.
  bool get isLive => editor != null || document != null;

  /// The state of the save, if a session runs.
  SaveState? get saveState => session?.state;

  /// The notice of the last wake-up, once.
  TabNotice takeNotice() {
    final n = _notice;
    _notice = TabNotice.none;
    return n;
  }

  void _onSession() {
    final s = session;
    if (s != null) path = s.path;
    notifyListeners();
  }

  void touch() => notifyListeners();
}

/// Asks the user what to do with a tab that cannot be saved: true discards
/// the changes that are not saved, false keeps the tab as it is. [conflict]
/// is true if the file was changed elsewhere, false if the save failed.
typedef DiscardPrompt = Future<bool> Function(NoteTab tab, bool conflict);

/// The notes that are open, one of them shown (or the library).
///
/// All opening, switching, sleeping and closing goes through here; the screens
/// only show the active tab. A tab goes to sleep when it is left (after a
/// flush), and wakes when it is shown again; see [TabSleep].
class WorkspaceController extends ChangeNotifier {
  WorkspaceController({
    required this.storage,
    required this.libraryKey,
    this.store,
    this.autosaveDelay = _defaultAutosave,
    this.maxLight = 4,
    this.maxWarm = 2,
    this.slowWakeAfter = const Duration(milliseconds: 150),
    this.deepAfter = const Duration(minutes: 10),
    this.refreshBeforeWake,
    this.writeThumbnails = true,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final NoteStorage storage;

  /// Names the library (storage mode and folder) for the saved tabs.
  final String libraryKey;
  final WorkspaceStore? store;

  /// The delay of the autosave of a session; read when a session is made.
  final Duration Function() autosaveDelay;

  static Duration _defaultAutosave() => const Duration(seconds: 2);

  /// How many tabs may stay in light sleep. Older ones go to deep sleep.
  final int maxLight;

  /// How many of the light sleepers keep their pictures and tiles, so that
  /// they show at once without drawing again. The others are freed (the large
  /// part of the memory) and draw again when shown.
  final int maxWarm;

  /// A wake-up that takes longer than this shows the "Opening …" page.
  final Duration slowWakeAfter;

  /// A light sleep that lasted longer than this becomes a deep sleep.
  final Duration deepAfter;

  /// Gets a newer version of the file from the server, if there is one,
  /// before a tab wakes (Nextcloud). Failures are ignored.
  final Future<void> Function(StoragePath path)? refreshBeforeWake;

  /// Whether a save puts a thumbnail in the note file. Tests turn it off:
  /// encoding the picture does not finish inside their fake clock.
  final bool writeThumbnails;

  final DateTime Function() _now;

  final List<NoteTab> _tabs = [];
  NoteTab? _active;
  int _nextId = 1;
  bool _disposed = false;
  Future<void> _queue = Future.value();

  /// Asked when a tab cannot be left because its save did not work. Without
  /// one the tab always stays.
  DiscardPrompt? confirmDiscard;

  /// Where the library is open now, as text for the list of tabs on a phone
  /// (for example `Uni › Semester 5`).
  ValueGetter<String>? libraryLocation;

  /// Whether the active editor is fullscreen (the tab strip is hidden then).
  final fullscreen = ValueNotifier<bool>(false);

  /// The open notes, left to right. The library is not in the list.
  List<NoteTab> get tabs => List.unmodifiable(_tabs);

  /// The shown note, or null if the library is shown.
  NoteTab? get active => _active;

  NoteTab? find(StoragePath path) {
    for (final t in _tabs) {
      if (t.path == path) return t;
    }
    return null;
  }

  /// Runs [f] after the operations before it, so two switches at once never
  /// overlap.
  Future<T> _exclusive<T>(Future<T> Function() f) {
    final result = _queue.then((_) => f());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  // --- opening ---------------------------------------------------------------

  /// Opens a note that was read already, in a new tab, or shows its tab if the
  /// note is open. Returns the tab, or null if the shown tab could not be
  /// left (its save failed and the user chose to stay).
  Future<NoteTab?> openNote({
    required StoragePath path,
    required Document document,
    required Uint8List bytes,
    required VersionToken token,
    bool confirmedNewerMajor = false,
  }) => _exclusive(() async {
    final existing = find(path);
    if (existing != null) {
      return await _activate(existing) ? existing : null;
    }
    final tab = NoteTab(id: _nextId++, path: path, lastActive: _now())
      ..confirmedNewerMajor = confirmedNewerMajor;
    _populate(tab, document, bytes, token);
    tab.sleep = TabSleep.awake;
    _tabs.add(tab);
    if (!await _activate(tab)) {
      _tabs.remove(tab);
      _disposeLive(tab);
      tab.dispose();
      _changed();
      return null;
    }
    return tab;
  });

  /// Replaces what a tab shows with a freshly read file (the user chose to
  /// load the other version). The undo history is gone.
  Future<void> reloadTab(
    NoteTab tab, {
    required Document document,
    required Uint8List bytes,
    required VersionToken token,
  }) => _exclusive(() async {
    _disposeLive(tab);
    _populate(tab, document, bytes, token);
    tab.sleep = TabSleep.awake;
    tab.generation++;
    _changed();
    _persist();
  });

  /// Makes deep-sleeping tabs out of the saved tabs after a restart, and wakes
  /// the one that was shown.
  Future<void> restore(SavedWorkspace saved) => _exclusive(() async {
    if (saved.library != libraryKey || _tabs.isNotEmpty) return;
    for (final t in saved.tabs) {
      final path = StoragePath.parse(t.path);
      StorageEntry? entry;
      try {
        entry = await storage.stat(path);
      } on StorageException {
        entry = null;
      }
      // A note that is gone is not worth a tab after a restart.
      if (entry == null) continue;
      final tab = NoteTab(
        id: _nextId++,
        path: path,
        lastActive: _now(),
        page: t.page,
      )..token = entry.version;
      if (t.zoom != null && t.dx != null && t.dy != null) {
        tab
          ..viewZoom = t.zoom
          ..viewOffset = Offset(t.dx!, t.dy!);
      }
      _tabs.add(tab);
    }
    final index = saved.active;
    // Index into the saved list; some tabs may have been skipped.
    NoteTab? target;
    if (index != null && index < saved.tabs.length) {
      target = find(StoragePath.parse(saved.tabs[index].path));
    }
    _active = target;
    _changed();
    if (target != null) await _wake(target);
    _changed();
  });

  // --- switching -------------------------------------------------------------

  /// Shows [tab], or the library if null. Leaves the shown tab first: it is
  /// saved and goes to sleep. Returns false, changing nothing, if that is not
  /// possible (the save failed and the user chose to stay).
  Future<bool> activate(NoteTab? tab) => _exclusive(() => _activate(tab));

  Future<bool> _activate(NoteTab? target) async {
    final current = _active;
    if (identical(current, target)) return true;
    if (current != null && !await _leave(current)) return false;
    _active = target;
    fullscreen.value = false;
    if (target != null) target.lastActive = _now();
    _changed();
    if (target != null && target.sleep != TabSleep.awake) await _wake(target);
    _demote();
    _changed();
    _persist();
    return true;
  }

  /// Saves the shown tab and puts it to sleep. False if it must stay awake.
  Future<bool> _leave(NoteTab tab) async {
    if (tab.sleep != TabSleep.awake) return true;
    var discard = false;
    final session = tab.session;
    if (session != null) {
      tab.finishEdits?.call();
      await session.flush();
      if (session.state != SaveState.saved) {
        if (!await _discardUnsaved(tab)) return false;
        discard = true;
      }
    }
    tab.lastActive = _now();
    if (discard || tab.kind == NoteTabKind.viewer || tab.editor == null) {
      _toDeep(tab);
    } else {
      tab.token = tab.session?.token;
      tab.pageCount = tab.editor?.pages.length ?? tab.pageCount;
      tab.sleep = TabSleep.light;
    }
    return true;
  }

  /// Light-sleeping tabs beyond the limit, and those asleep for long, go to
  /// deep sleep. Done when tabs are switched, so nothing runs while asleep.
  void _demote() {
    final light = [
      for (final t in _tabs)
        if (t.sleep == TabSleep.light) t,
    ]..sort((a, b) => b.lastActive.compareTo(a.lastActive));
    final now = _now();
    for (var i = 0; i < light.length; i++) {
      if (i >= maxLight || now.difference(light[i].lastActive) > deepAfter) {
        _toDeep(light[i]);
      } else if (i >= maxWarm) {
        _freeResources(light[i]);
      }
    }
  }

  /// The system is short of memory: every light sleep becomes a deep one.
  void onMemoryPressure() {
    for (final t in _tabs) {
      if (t.sleep == TabSleep.light) _toDeep(t);
    }
    _changed();
  }

  void _freeResources(NoteTab tab) {
    tab.resources?.dispose();
    tab.resources = null;
  }

  void _toDeep(NoteTab tab) {
    // The session knows the version of the file as it was last saved (after
    // a discard too).
    final session = tab.session;
    if (session != null) tab.token = session.token;
    _disposeLive(tab);
    tab.sleep = TabSleep.deep;
    tab.generation++;
  }

  // --- waking ----------------------------------------------------------------

  Future<void> _wake(NoteTab tab) async {
    // A tab whose editor is still there is shown at once, as it was; the file
    // is checked right after. Only a tab that has to read its file shows a
    // wait, and only if the wait is long enough to notice.
    final hadEditor = tab.sleep == TabSleep.light && tab.editor != null;
    tab.problem = TabProblem.none;
    tab.error = null;
    Timer? slow;
    if (hadEditor) {
      tab.sleep = TabSleep.awake;
    } else {
      tab.waking = true;
      tab.slowWake = false;
      slow = Timer(slowWakeAfter, () {
        if (_disposed || !tab.waking) return;
        tab.slowWake = true;
        tab.touch();
        _changed();
      });
    }
    _changed();
    try {
      final refresh = refreshBeforeWake;
      if (refresh != null) {
        try {
          await refresh(tab.path);
        } on Object {
          // Offline or slow: the note opens as it is.
        }
      }
      final entry = await storage.stat(tab.path);
      if (entry == null || entry.kind == EntryKind.folder) {
        _toDeep(tab);
        tab.problem = TabProblem.missing;
        return;
      }
      if (hadEditor &&
          (entry.version == tab.token ||
              (tab.editor?.hasUnsavedChanges ?? false))) {
        // Nobody touched the file: the editor with its undo history is valid.
        // (If the user already drew, the next save finds the conflict.)
        return;
      }
      final read = await storage.read(tab.path);
      _disposeLive(tab);
      final outcome = loadDocument(
        read.bytes,
        confirmedNewerMajor: tab.confirmedNewerMajor,
      );
      switch (outcome) {
        case LoadedDocument(:final document):
          _populate(tab, document, read.bytes, read.version);
          tab.sleep = TabSleep.awake;
          tab.generation++;
          if (hadEditor) tab._notice = TabNotice.reloaded;
        case LoadFailed(:final message):
          tab.sleep = TabSleep.deep;
          tab.problem = TabProblem.unreadable;
          tab.error = message;
        case NeedsMajorVersionConfirmation():
          tab.sleep = TabSleep.deep;
          tab.problem = TabProblem.unreadable;
          tab.error = 'newer version';
      }
    } on NotFound {
      _toDeep(tab);
      tab.problem = TabProblem.missing;
    } on Exception catch (e) {
      _toDeep(tab);
      tab.problem = TabProblem.unreadable;
      tab.error = e;
    } finally {
      slow?.cancel();
      tab.waking = false;
      tab.slowWake = false;
      tab.touch();
      _changed();
    }
  }

  /// Tries again to open a tab that could not be read.
  Future<void> retry(NoteTab tab) => _exclusive(() async {
    if (_active == tab) await _wake(tab);
  });

  // --- closing ---------------------------------------------------------------

  /// Closes a tab. If it is shown and cannot be saved, the user is asked; true
  /// is returned if the tab is closed.
  Future<bool> close(NoteTab tab) => _exclusive(() => _close(tab));

  Future<bool> _close(NoteTab tab) async {
    if (!_tabs.contains(tab)) return true;
    if (tab.sleep == TabSleep.awake && tab.session != null) {
      tab.finishEdits?.call();
      await tab.session!.flush();
      if (tab.session!.state != SaveState.saved) {
        if (!await _discardUnsaved(tab)) return false;
      }
    }
    final index = _tabs.indexOf(tab);
    _tabs.remove(tab);
    _disposeLive(tab);
    if (identical(_active, tab)) {
      // The neighbour on the right, else on the left, else the library.
      NoteTab? next;
      if (_tabs.isNotEmpty) next = _tabs[math.min(index, _tabs.length - 1)];
      _active = next;
      fullscreen.value = false;
      next?.lastActive = _now();
      _changed();
      if (next != null && next.sleep != TabSleep.awake) await _wake(next);
    }
    tab.dispose();
    _demote();
    _changed();
    _persist();
    return true;
  }

  /// Closes every tab but [keep] (which is shown).
  Future<void> closeOthers(NoteTab keep) async {
    if (!await activate(keep)) return;
    for (final t in List.of(_tabs)) {
      if (!identical(t, keep) && !await close(t)) return;
    }
  }

  /// Closes every tab and shows the library. False if a tab had to stay.
  Future<bool> closeAll() async {
    if (!await activate(null)) return false;
    for (final t in List.of(_tabs)) {
      if (!await close(t)) return false;
    }
    return true;
  }

  /// Saves the shown tab. False if it cannot be saved and the user chose to
  /// stay. Used before the app changes its storage or folder.
  Future<bool> flushActive() => _exclusive(() async {
    final tab = _active;
    final session = tab?.session;
    if (tab == null || session == null || tab.sleep != TabSleep.awake) {
      return true;
    }
    tab.finishEdits?.call();
    await session.flush();
    if (session.state == SaveState.saved) return true;
    return _discardUnsaved(tab);
  });

  /// A tab is not saved although it was flushed. Returns true if the user
  /// chose to discard what is not saved. A conflict is resolved in the
  /// question of the editor itself (copy, overwrite, load the other version),
  /// so the tab stays and that question is shown.
  Future<bool> _discardUnsaved(NoteTab tab) async {
    final conflict = tab.session?.state == SaveState.conflict;
    final resolve = tab.resolveConflict;
    if (conflict && resolve != null) {
      resolve();
      return false;
    }
    return await (confirmDiscard?.call(tab, conflict) ?? Future.value(false));
  }

  // --- the live objects ------------------------------------------------------

  /// Makes the editor and the session of a tab from a file that was read.
  void _populate(
    NoteTab tab,
    Document document,
    Uint8List bytes,
    VersionToken token,
  ) {
    tab.document = document;
    tab.bytes = bytes;
    tab.token = token;
    tab.pageCount = document.pageCount;
    final editor = NoteEditor(document, bytes);
    if (!editor.hasEditablePages) {
      editor.dispose();
      tab.kind = NoteTabKind.viewer;
      return;
    }
    tab.kind = NoteTabKind.editor;
    tab.editor = editor;
    tab.session = EditorSession(
      editor: editor,
      storage: storage,
      path: tab.path,
      token: token,
      autosaveDelay: autosaveDelay(),
    )..addListener(tab._onSession);
  }

  void _disposeLive(NoteTab tab) {
    final session = tab.session;
    if (session != null) {
      session
        ..removeListener(tab._onSession)
        ..dispose();
    }
    _freeResources(tab);
    tab.editor?.dispose();
    tab.session = null;
    tab.editor = null;
    tab.document = null;
    tab.bytes = null;
    tab.finishEdits = null;
    tab.resolveConflict = null;
  }

  // --- saved tabs ------------------------------------------------------------

  /// What is kept between two runs.
  SavedWorkspace snapshot() {
    final index = _active == null ? null : _tabs.indexOf(_active!);
    return SavedWorkspace(
      library: libraryKey,
      tabs: [
        for (final t in _tabs)
          SavedTab(
            path: t.path.value,
            page: t.page,
            zoom: t.viewZoom,
            dx: t.viewOffset?.dx,
            dy: t.viewOffset?.dy,
          ),
      ],
      active: index == null || index < 0 ? null : index,
    );
  }

  /// Writes the tab list. Failures are ignored: it is a convenience.
  void _persist() {
    final s = store;
    if (s == null || _disposed) return;
    unawaited(s.save(snapshot()).catchError((Object _) {}));
  }

  /// Writes the tab list now (the app goes to the background).
  void persist() => _persist();

  /// Remembers the page of the shown tab.
  void pageChanged(NoteTab tab, int page) {
    if (tab.page == page) return;
    tab.page = page;
  }

  @override
  void dispose() {
    _disposed = true;
    for (final t in _tabs) {
      _disposeLive(t);
      t.dispose();
    }
    _tabs.clear();
    fullscreen.dispose();
    super.dispose();
  }
}
