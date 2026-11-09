// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../exchange/file_exchange.dart';
import '../file_opening.dart';
import '../l10n/app_localizations.dart';
import '../render/image_store.dart';
import '../render/render_strings.dart';
import '../render/text_renderer.dart' show layoutText;
import '../theme/ink_tokens.dart';
import '../ui/dialogs.dart';
import '../ui/errors.dart';
import '../ui/ink_icon.dart';
import '../ui/exchange_actions.dart' show displayNameOf;
import '../ui/pdf_export_actions.dart';
import '../ui/pdf_import.dart';
import '../viewer/notices_screen.dart';
import '../workspace/tab_count_button.dart';
import '../workspace/workspace_controller.dart';
import '../workspace/workspace_scope.dart';
import 'editor_session.dart';
import 'render_resources.dart';
import 'shared_clipboard.dart';
import 'image_import.dart';
import '../settings/app_settings.dart';
import '../settings/settings_scope.dart';
import 'editor_toolbar.dart';
import 'selection_style.dart';
import 'editor_viewport.dart';
import 'page_settings_sheet.dart';
import 'page_thumbnails.dart';
import 'layers_sheet.dart';
import 'page_views.dart';
import 'tile_cache.dart';
import 'text_edit.dart';
import 'tool_state.dart';
import 'tool_store.dart';

/// Draws on a note and saves it back to its storage.
class EditorScreen extends StatefulWidget {
  const EditorScreen({
    super.key,
    required this.document,
    required this.bytes,
    required this.storage,
    required this.path,
    required this.token,
    this.autosaveDelay,
    this.writeThumbnail = true,
    this.editor,
    this.session,
    this.tools,
    this.clipboard,
    this.onBack,
    this.onLeaving,
    this.initialPage = 1,
    this.onPageChanged,
    this.resources,
    this.onResources,
    this.initialZoom,
    this.initialOffset,
    this.onViewChanged,
  });

  final Document document;

  /// The file as it was read; saves patch these bytes.
  final Uint8List bytes;
  final NoteStorage storage;
  final StoragePath path;
  final VersionToken token;

  /// Overrides the autosave delay of the settings; tests use it.
  final Duration? autosaveDelay;

  /// Whether a save puts a `thumbnail.png` in the file. Tests turn it off:
  /// encoding the picture does not finish inside their fake clock.
  final bool writeThumbnail;

  /// The editor and the save session of the note, if a tab keeps them alive
  /// between two times the screen is shown. Without them the screen makes
  /// and disposes its own.
  final NoteEditor? editor;
  final EditorSession? session;

  /// The tool settings shared by all tabs, with their persistence. Without
  /// them the screen has its own, saved by the [ToolStoreScope].
  final ToolState? tools;

  /// The clipboard shared by all tabs; without it the screen has its own.
  final SharedClipboard? clipboard;

  /// Called instead of closing the screen when the user leaves the note (the
  /// back button of the app bar and the system back). A tab goes to sleep
  /// and shows the library then.
  final VoidCallback? onBack;

  /// Gets two functions for the tab: one that finishes a text edit in
  /// progress (called before the tab flushes and sleeps, so the box that is
  /// being typed is in the note), and one that asks the user how to resolve a
  /// conflict (called when the tab cannot be left because the file changed
  /// elsewhere).
  final void Function(VoidCallback finishEdits, VoidCallback resolveConflict)?
  onLeaving;

  /// The page (1-based) to show first.
  final int initialPage;

  /// Called when the page in view changes.
  final ValueChanged<int>? onPageChanged;

  /// The pictures, tiles and thumbnails of the note, if a tab kept them from
  /// the last time the screen was shown. [onResources] gets the ones the
  /// screen makes when there are none, for the tab to keep.
  final EditorRenderResources? resources;
  final ValueChanged<EditorRenderResources>? onResources;

  /// Where the view was when the screen was left (zoom, and the position of
  /// the pages on the screen), and a report of every change of it.
  final double? initialZoom;
  final Offset? initialOffset;
  final void Function(double zoom, Offset offset)? onViewChanged;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen>
    with WidgetsBindingObserver {
  /// The settings as they were when the editor opened.
  late final AppSettings _settings = SettingsScope.read(context);
  late final NoteEditor _editor =
      widget.editor ?? NoteEditor(widget.document, widget.bytes);
  late final EditorSession _session =
      widget.session ??
      EditorSession(
        editor: _editor,
        storage: widget.storage,
        path: widget.path,
        token: widget.token,
        autosaveDelay:
            widget.autosaveDelay ??
            Duration(seconds: _settings.editor.autosaveSeconds),
      );
  late final ToolState _tools = widget.tools ?? ToolState();
  late final SharedClipboard _clipboard = widget.clipboard ?? SharedClipboard();
  WorkspaceController? _workspace;
  ToolStatePersistence? _toolSaver;
  final _currentPage = ValueNotifier<int>(1);
  final _selectionInfo = ValueNotifier<SelectionInfo>(const SelectionInfo());
  final _viewport = GlobalKey<EditorViewportState>();
  EditorRenderResources? _resources;
  List<DocumentNotice> get _notices => _resources!.notices;
  ImageStore? _images;
  PageTileCache? _tiles;
  PageThumbnails? _thumbnails;
  late final StreamSubscription<void> _structure;
  bool _stripOpen = true;
  bool _quickOpen = false;
  bool _conflictOpen = false;

  /// The bars are hidden and the page is shown alone (also on a phone, where
  /// the system bars go as well).
  bool _fullscreen = false;

  /// The text box that is being edited, if any.
  _TextEdit? _edit;
  final Object _editGroup = Object();
  InkColor? _lastTextColor;
  int? _lastTextSize;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session.addListener(_onSession);
    _tools.addListener(_onTools);
    _structure = _editor.structure.listen((_) {
      if (mounted) setState(() {});
    });
    widget.onLeaving?.call(_finishEdit, _askConflict);
    _currentPage.value = widget.initialPage;
    _currentPage.addListener(_reportPage);
    if (widget.initialZoom == null && widget.initialPage > 1) {
      _goTo(widget.initialPage - 1);
    }
  }

  void _reportPage() => widget.onPageChanged?.call(_currentPage.value);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _workspace = WorkspaceScope.maybeOf(context);
    if (_tiles != null) return;
    final toolStore = ToolStoreScope.maybeOf(context);
    final fingerDraws = !_settings.input.onlyPenDraws;
    if (widget.tools != null) {
      // The tabs share the tools; their owner loads and saves them.
    } else if (toolStore != null && _settings.editor.rememberTool) {
      final saver = ToolStatePersistence(_tools, toolStore);
      _toolSaver = saver;
      // The setting decides who draws; the toolbar switch changes it for
      // this session only.
      unawaited(saver.ready.then((_) => _tools.fingerDraws = fingerDraws));
    } else {
      _tools.fingerDraws = fingerDraws;
    }
    final l10n = AppLocalizations.of(context);
    var resources = widget.resources;
    if (resources == null) {
      resources = EditorRenderResources(
        editor: _editor,
        document: widget.document,
        strings: RenderStrings(
          missingAsset: l10n.placeholderMissingAsset,
          unsupportedAsset: l10n.placeholderUnsupportedAsset,
          corruptAsset: l10n.placeholderCorruptAsset,
          pdfNotSupported: l10n.placeholderPdfNotSupported,
        ),
      );
      // A tab keeps them for the next time it is shown.
      widget.onResources?.call(resources);
    }
    _resources = resources
      ..onNoticesChanged = () {
        if (mounted) setState(() {});
      };
    _images = resources.images;
    _tiles = resources.tiles;
    _thumbnails = resources.thumbnails;
    if (widget.writeThumbnail) {
      _session.thumbnailMaker = () async {
        final pages = _editor.pages;
        return pages.isEmpty ? null : _thumbnails?.renderPng(pages.first);
      };
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session.removeListener(_onSession);
    if (widget.session == null) _session.dispose();
    _currentPage.removeListener(_reportPage);
    unawaited(_structure.cancel());
    _resources?.onNoticesChanged = null;
    // A tab keeps the resources (and the thumbnail maker is of no use without
    // the screen); a screen on its own frees them.
    if (widget.resources == null && widget.onResources == null) {
      _resources?.dispose();
    } else if (widget.session != null) {
      _session.thumbnailMaker = null;
    }
    if (_fullscreen) {
      _fullscreen = false;
      _applySystemUi();
    }
    _tools.removeListener(_onTools);
    _edit?.dispose();
    unawaited(_toolSaver?.dispose());
    if (widget.tools == null) _tools.dispose();
    _currentPage.dispose();
    _selectionInfo.dispose();
    if (widget.editor == null) _editor.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The app may be closed without a warning once it is in the background.
    if (state != AppLifecycleState.resumed) unawaited(_session.flush());
  }

  void _onSession() {
    if (!mounted) return;
    setState(() {});
    if (_session.state == SaveState.conflict) _askConflict();
  }

  /// Opens the question of the conflict, unless it is open already.
  void _askConflict() {
    if (_conflictOpen || !mounted) return;
    _conflictOpen = true;
    unawaited(_showConflict().whenComplete(() => _conflictOpen = false));
  }

  // --- leaving -------------------------------------------------------------

  Future<void> _leave() async {
    // In a tab the workspace flushes, asks if that fails, and sleeps the tab.
    final back = widget.onBack;
    if (back != null) {
      _finishEdit();
      back();
      return;
    }
    await _session.flush();
    if (!mounted) return;
    if (_session.state == SaveState.saved || !_editor.hasUnsavedChanges) {
      Navigator.of(context).pop();
      return;
    }
    final l10n = AppLocalizations.of(context);
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.leaveUnsavedTitle),
        content: Text(l10n.leaveUnsavedBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.leaveStay),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.leaveDiscard),
          ),
        ],
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  // --- conflict ------------------------------------------------------------

  Future<void> _showConflict() async {
    final l10n = AppLocalizations.of(context);
    final choice = await showDialog<_ConflictChoice>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(l10n.conflictTitle(_session.path.name)),
        content: Text(
          _session.fileMissing ? l10n.conflictBodyMissing : l10n.conflictBody,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(_ConflictChoice.later),
            child: Text(l10n.conflictLater),
          ),
          if (!_session.fileMissing)
            TextButton(
              onPressed: () =>
                  Navigator.of(context).pop(_ConflictChoice.loadTheirs),
              child: Text(l10n.conflictLoadTheirs),
            ),
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop(_ConflictChoice.overwrite),
            child: Text(l10n.conflictOverwrite),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(_ConflictChoice.copy),
            child: Text(l10n.conflictSaveCopy),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || choice == _ConflictChoice.later) return;
    switch (choice) {
      case _ConflictChoice.copy:
        final copy = await runStorageOp(context, _session.saveAsCopy);
        if (copy != null && mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text(l10n.conflictCopySaved(copy.name))),
            );
        }
      case _ConflictChoice.overwrite:
        final sure = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.conflictOverwriteTitle),
            content: Text(l10n.conflictOverwriteBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(l10n.conflictOverwrite),
              ),
            ],
          ),
        );
        if (sure == true && mounted) {
          await runStorageOp(context, _session.overwrite);
        }
      case _ConflictChoice.loadTheirs:
        final read = await runStorageOp(
          context,
          () => widget.storage.read(_session.path),
        );
        if (read == null || !mounted) return;
        await openBytes(
          context,
          () async => read.bytes,
          storage: widget.storage,
          path: _session.path,
          token: read.version,
          replace: true,
        );
      case _ConflictChoice.later:
        break;
    }
  }

  Future<void> _onSaveChipTap() async {
    final l10n = AppLocalizations.of(context);
    switch (_session.state) {
      case SaveState.conflict:
        if (!_conflictOpen) {
          _conflictOpen = true;
          await _showConflict().whenComplete(() => _conflictOpen = false);
        }
      case SaveState.failed:
        final e = _session.error;
        final reason = e is StorageException
            ? storageErrorMessage(l10n, e, name: _session.path.name)
            : l10n.saveFailedFormat;
        final again = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(l10n.saveStateFailed),
            content: Text(l10n.saveFailedBody(reason)),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: Text(l10n.close),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(l10n.retry),
              ),
            ],
          ),
        );
        if (again == true) unawaited(_session.retry());
      case SaveState.saved || SaveState.unsaved || SaveState.saving:
        break;
    }
  }

  void _onReadOnlyPage(int page, ReadOnlyReason reason) {
    final l10n = AppLocalizations.of(context);
    final text = switch (reason) {
      ReadOnlyReason.unreadable => l10n.readOnlyUnreadable,
      ReadOnlyReason.keepsDataItCannotWrite => l10n.readOnlyDataLoss,
      ReadOnlyReason.newerVersion => l10n.readOnlyNewer,
    };
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _undo() {
    _finishEdit();
    _editor.undo();
  }

  void _redo() {
    _finishEdit();
    _editor.redo();
  }

  Future<void> _openPenSettings(EditorTool tool) =>
      showPenSettings(context, _tools, tool);

  /// The last copy or cut, for pasting on any page of this note. Pictures in
  /// it are placements of files of this note, so only this note sees it (see
  /// [SharedClipboard]).
  SelectionClip? get _clip => _clipboard.clipFor(_session.path.value);

  void _setClip(SelectionClip? clip, {required bool cut, required int page}) {
    if (clip == null) return;
    setState(() {
      _clipboard.set(
        clip,
        owner: _session.path.value,
        source: cut ? null : _editor.pages[page],
      );
    });
  }

  void _copySelection() {
    final viewport = _viewport.currentState;
    if (viewport == null || _edit != null) return;
    final page = viewport.selectionPage;
    _setClip(viewport.copySelection(), cut: false, page: page);
  }

  void _cutSelection() {
    final viewport = _viewport.currentState;
    if (viewport == null || _edit != null) return;
    final page = viewport.selectionPage;
    if (page >= 0 && !_editor.pages[page].isEditable) return;
    _setClip(viewport.cutSelection(), cut: true, page: page);
  }

  void _duplicateSelection() {
    if (_edit != null) return;
    final viewport = _viewport.currentState;
    final page = viewport?.selectionPage ?? -1;
    if (page < 0 || !_editor.pages[page].isEditable) return;
    viewport!.duplicateSelection();
  }

  void _pasteClip() {
    final clip = _clip;
    final viewport = _viewport.currentState;
    if (clip == null || viewport == null || _edit != null) return;
    final l10n = AppLocalizations.of(context);
    final at = _currentIndex;
    final page = _editor.pages[at];
    if (!page.isEditable) return _tell(l10n.pasteNotPossible);
    final done = _clipboard.pastesOn(page);
    final steps = done + (identical(page, _clipboard.source) ? 1 : 0);
    _clipboard.countPaste(page);
    _tools.tool = EditorTool.select;
    viewport.pasteClip(clip, at, dx: steps * 1000, dy: steps * 1000);
  }

  /// 0-based index of the page in view.
  int get _currentIndex =>
      (_currentPage.value - 1).clamp(0, _editor.pages.length - 1);

  void _tell(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _goTo(int index) {
    // After the build, so that a page that was just added has its place.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _viewport.currentState?.showPage(
        index.clamp(0, _editor.pages.length - 1),
      );
    });
  }

  void _openLayers() =>
      unawaited(showLayersSheet(context, _editor, _currentIndex));

  void _openPageSettings() {
    _finishEdit();
    unawaited(showPageSettingsSheet(context, _editor, _currentIndex));
  }

  void _addPage() {
    final l10n = AppLocalizations.of(context);
    if (!_editor.canChangePages) return _tell(l10n.pagesCannotChange);
    final at = _currentIndex + 1;
    _editor.addPage(at: at, like: _currentIndex);
    _goTo(at);
  }

  void _duplicatePage() {
    final l10n = AppLocalizations.of(context);
    if (!_editor.canChangePages) return _tell(l10n.pagesCannotChange);
    final page = _editor.pages[_currentIndex];
    if (!page.isEditable) return _tell(l10n.pageCannotBeCopied);
    _goTo(_editor.duplicatePage(_currentIndex));
  }

  Future<void> _deletePage([int? at]) async {
    final l10n = AppLocalizations.of(context);
    if (!_editor.canChangePages) return _tell(l10n.pagesCannotChange);
    if (_editor.pages.length < 2) return _tell(l10n.pagesNeedOne);
    final index = at ?? _currentIndex;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.deletePagesTitle(1)),
        content: Text(l10n.deletePagesBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.deletePage),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _editor.removePages([index]);
    _goTo(index);
  }

  /// Asks for a PDF file and adds its pages after the page in view, one new
  /// page for each PDF page.
  /// Exports the note as it is now, with the changes that are not saved yet.
  Future<void> _exportPdf() async {
    _finishEdit();
    final Uint8List bytes;
    try {
      bytes = _editor.prepareSave()?.bytes ?? _editor.currentBytes;
    } on Exception {
      return _tell(AppLocalizations.of(context).exportPdfFailed);
    }
    await exportNoteBytesAsPdf(
      context,
      bytes: bytes,
      fileName: '${displayNameOf(_session.path.name)}.pdf',
    );
  }

  Future<void> _insertPdf() async {
    final l10n = AppLocalizations.of(context);
    if (!_editor.canChangePages) return _tell(l10n.pagesCannotChange);
    final exchange = ExchangeScope.maybeOf(context);
    if (exchange == null) return;
    final index = _currentIndex;
    final Uint8List bytes;
    final String name;
    try {
      final pick = await exchange.pickPdf();
      if (pick == null) return;
      name = pick.name;
      bytes = await pick.read();
    } on Exception {
      if (mounted) _tell(l10n.importReadFailed);
      return;
    }
    if (!mounted) return;
    final info = await readPdfOrExplain(context, bytes);
    if (info == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.insertPdfTitle),
        content: Text(l10n.insertPdfBody(info.pageCount, name, index + 1)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const Key('insert-pdf-action'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.insertPdfAction),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _finishEdit();
    final at = math.min(index + 1, _editor.pages.length);
    _editor.addPdfPages(bytes, info.pageSizes, at: at);
    _goTo(at);
  }

  Future<void> _openOverview() async {
    final doc = widget.document;
    final picked = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        builder: (_) => PagesOverviewScreen(
          editor: _editor,
          thumbnails: _thumbnails!,
          title: doc.title.isEmpty
              ? AppLocalizations.of(context).appName
              : doc.title,
          current: _currentIndex,
        ),
      ),
    );
    if (picked != null) _goTo(picked);
  }

  /// The file name without the extension: the title the library shows.
  String _fileTitle() {
    final name = _session.path.name;
    return name.toLowerCase().endsWith(noteExtension)
        ? name.substring(0, name.length - noteExtension.length)
        : name;
  }

  Future<void> _rename() async {
    final l10n = AppLocalizations.of(context);
    final current = _fileTitle();
    final name = await showNameDialog(
      context,
      title: l10n.renameTitle(current),
      label: l10n.renameLabel,
      confirmLabel: l10n.rename,
      initial: current,
    );
    if (name == null || !mounted) return;
    final done = await runStorageOp(
      context,
      () => _session.rename(name),
      name: name,
    );
    if (done == false) _tell(l10n.renameNeedsSave);
  }

  // --- fullscreen ------------------------------------------------------------

  void _setFullscreen(bool on) {
    if (on == _fullscreen) return;
    _finishEdit();
    setState(() {
      _fullscreen = on;
      _quickOpen = false;
    });
    _workspace?.fullscreen.value = on;
    _applySystemUi();
  }

  /// Hides the status and navigation bars of a phone or tablet in fullscreen.
  /// A desktop window is not made fullscreen: that needs a platform plugin;
  /// the app only hides its own bars there.
  void _applySystemUi() {
    if (!(Platform.isAndroid || Platform.isIOS)) return;
    unawaited(
      SystemChrome.setEnabledSystemUIMode(
        _fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      ).catchError((Object _) {}),
    );
  }

  // --- text ------------------------------------------------------------------

  /// A new text box has the default style of the text tool.
  TextElement _newText(int page, Rect box) {
    final p = _editor.pages[page];
    final size = _tools.widthOf(EditorTool.text) ?? 423;
    final x = box.left.round().clamp(0, p.width - 1);
    final y = box.top.round().clamp(0, p.height - 1);
    return _editor.addText(
      page,
      x: x,
      y: y,
      width: box.width.round().clamp(1, p.width - x),
      height: box.height.round().clamp(1, p.height - y),
      font: FontRequest(_tools.textFamily.cssName, _tools.textFamily),
      fontSize: size,
      color: _tools.colorOf(EditorTool.text) ?? InkColor.black,
      bold: _tools.textBold,
      italic: _tools.textItalic,
    );
  }

  /// A tap with the text tool: edit the text there, or start a new one.
  void _onTextTap(int page, Offset at) {
    _finishEdit();
    final hit = _editor.textsAt(page, at.dx, at.dy);
    if (hit.isNotEmpty) return _startEdit(page, hit.first);
    final p = _editor.pages[page];
    final size = _tools.widthOf(EditorTool.text) ?? 423;
    // One line high and 6 cm wide, kept on the page.
    final width = math.min(6000, p.width).toDouble();
    final x = math.min(at.dx, p.width - width);
    final height = (size * textLineHeight).ceilToDouble();
    final y = math.min(at.dy, p.height - height);
    _startEdit(
      page,
      null,
      create: () => _newText(page, Rect.fromLTWH(x, y, width, height)),
    );
  }

  /// A drag with the text tool: a new text box of that size.
  void _onTextBox(int page, Rect box) {
    _finishEdit();
    _startEdit(page, null, create: () => _newText(page, box));
  }

  /// Starts editing [existing], or the text that [create] makes. All of the
  /// edit is one step of the history, and nothing of it stays if the text
  /// ends up empty and new.
  void _startEdit(
    int page,
    TextElement? existing, {
    TextElement Function()? create,
  }) {
    final l10n = AppLocalizations.of(context);
    if (!_editor.pages[page].isEditable) {
      return _tell(l10n.imageCannotBeAdded);
    }
    _viewport.currentState?.clearSelection();
    _editor.beginGroup('Edit text');
    final element = existing ?? create!();
    _tools.tool = EditorTool.text;
    final edit = _TextEdit(
      page: page,
      element: element,
      created: existing == null,
      controller: SpanTextController(element: element),
      focus: FocusNode(),
    );
    edit.controller.selection = TextSelection.collapsed(
      offset: element.content.length,
    );
    edit.controller.addListener(() {
      if (mounted && _edit == edit) setState(() {});
    });
    _lastTextColor = _tools.colorOf(EditorTool.text);
    _lastTextSize = _tools.widthOf(EditorTool.text);
    _tiles?.hideText(page, element.id);
    setState(() => _edit = edit);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _edit == edit) edit.focus.requestFocus();
    });
  }

  void _onTextChanged(String text) {
    final edit = _edit;
    if (edit == null) return;
    edit.element = _editor.setTextContent(edit.page, edit.element, text);
    edit.controller.element = edit.element;
  }

  /// The characters the style buttons act on: the selected range, or
  /// everything if nothing is selected.
  ({int start, int end})? _editRange() {
    final edit = _edit!;
    final sel = edit.controller.selection;
    if (!sel.isValid || sel.isCollapsed) return null;
    final text = edit.controller.text;
    return (
      start: codePointIndex(text, sel.start),
      end: codePointIndex(text, sel.end),
    );
  }

  void _applyTextStyle(TextStylePatch patch) {
    final edit = _edit;
    if (edit == null) return;
    final range = _editRange();
    final changed = range == null
        ? styleAll(edit.element, patch)
        : styleRange(edit.element, range.start, range.end, patch);
    edit.element = _editor.changeTexts(edit.page, [
      (edit.element, changed),
    ], label: 'Edit text').single;
    edit.controller.element = edit.element;
    setState(() {});
  }

  bool _editHas(
    bool Function(TextStyleOverride style, TextElement defaults) test,
    bool Function(TextElement t) wholeDefault,
  ) {
    final edit = _edit!;
    final range = _editRange();
    if (range != null) {
      return rangeAll(edit.element, range.start, range.end, test);
    }
    return wholeDefault(edit.element);
  }

  bool get _editBold => _editHas((s, d) => s.bold ?? d.bold, (t) {
    return t.bold && !t.spans.any((s) => s.style.bold == false);
  });

  bool get _editItalic => _editHas((s, d) => s.italic ?? d.italic, (t) {
    return t.italic && !t.spans.any((s) => s.style.italic == false);
  });

  bool get _editUnderline => _editHas(
    (s, d) => s.underline == true,
    (t) =>
        t.length > 0 && rangeAll(t, 0, t.length, (s, d) => s.underline == true),
  );

  bool get _editStrike => _editHas(
    (s, d) => s.strikethrough == true,
    (t) =>
        t.length > 0 &&
        rangeAll(t, 0, t.length, (s, d) => s.strikethrough == true),
  );

  void _toggleBold() {
    final on = !_editBold;
    if (_editRange() == null) _tools.textBold = on;
    _applyTextStyle(TextStylePatch(bold: on));
  }

  void _toggleItalic() {
    final on = !_editItalic;
    if (_editRange() == null) _tools.textItalic = on;
    _applyTextStyle(TextStylePatch(italic: on));
  }

  void _toggleUnderline() =>
      _applyTextStyle(TextStylePatch(underline: !_editUnderline));

  void _toggleStrike() =>
      _applyTextStyle(TextStylePatch(strikethrough: !_editStrike));

  /// The font family of the selection, or of everything: sans serif, serif,
  /// monospace in turn.
  void _cycleFamily() {
    final edit = _edit;
    if (edit == null) return;
    final range = _editRange();
    final current = range == null
        ? edit.element.font.generic
        : (_overrideFontAt(edit.element, range.start) ?? edit.element.font)
              .generic;
    final next =
        GenericFamily.values[(GenericFamily.values.indexOf(current) + 1) %
            GenericFamily.values.length];
    if (range == null) _tools.textFamily = next;
    _applyTextStyle(TextStylePatch(font: FontRequest(next.cssName, next)));
  }

  FontRequest? _overrideFontAt(TextElement t, int index) {
    for (final s in t.spans) {
      if (s.start <= index && index < s.end) return s.style.font;
    }
    return null;
  }

  /// The colour or size of the toolbar changed: it applies to the text that
  /// is being edited (the selection, or all of it).
  void _onTools() {
    final edit = _edit;
    if (edit == null) return;
    if (_tools.tool != EditorTool.text) {
      _finishEdit();
      return;
    }
    final color = _tools.colorOf(EditorTool.text);
    final size = _tools.widthOf(EditorTool.text);
    final patch = TextStylePatch(
      color: color != _lastTextColor ? color : null,
      fontSize: size != _lastTextSize ? size : null,
    );
    _lastTextColor = color;
    _lastTextSize = size;
    if (patch.color != null || patch.fontSize != null) {
      // After this frame: the toolbar notifies while it is being built.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _edit == edit) _applyTextStyle(patch);
      });
    }
  }

  /// Ends the edit: an empty new text leaves nothing behind, an emptied old
  /// one is deleted, and a text that is longer than its box makes the box
  /// higher.
  void _finishEdit({bool delete = false}) {
    final edit = _edit;
    if (edit == null) return;
    _edit = null;
    var element = edit.element;
    final empty = element.content.trim().isEmpty;
    if ((delete || empty) && edit.created) {
      _editor.cancelGroup();
    } else {
      if (delete || empty) {
        _editor.removeTexts(edit.page, [element]);
      } else {
        final page = _editor.pages[edit.page];
        final paragraph = layoutText(element);
        final needed = math.min(
          paragraph.height.ceil(),
          page.height - element.y,
        );
        paragraph.dispose();
        if (needed > element.height) {
          element = _editor.changeTexts(edit.page, [
            (element, element.copyWith(height: needed)),
          ], label: 'Edit text').single;
        }
      }
      _editor.endGroup();
    }
    _tiles?.hideText(edit.page, null);
    edit.dispose();
    if (mounted) setState(() {});
  }

  /// The field and the bar of the text that is being edited.
  Widget _editOverlay(AppLocalizations l10n) {
    final edit = _edit;
    final viewport = _viewport.currentState;
    if (edit == null || viewport == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: viewport.viewChanges,
      builder: (context, _) => Stack(
        children: [
          TextEditBox(
            element: edit.element,
            controller: edit.controller,
            focusNode: edit.focus,
            origin: viewport.pageToScreen(
              edit.page,
              Offset(edit.element.x.toDouble(), edit.element.y.toDouble()),
            ),
            scale: viewport.screenScale,
            onChanged: _onTextChanged,
            tapGroup: _editGroup,
            onTapOutside: _finishEdit,
          ),
        ],
      ),
    );
  }

  Widget _textBar(AppLocalizations l10n) {
    final edit = _edit;
    if (edit == null) return const SizedBox.shrink();
    String name(GenericFamily f) => switch (f) {
      GenericFamily.sansSerif => l10n.fontSansSerif,
      GenericFamily.serif => l10n.fontSerif,
      GenericFamily.monospace => l10n.fontMonospace,
    };
    final range = _editRange();
    final family = range == null
        ? edit.element.font.generic
        : (_overrideFontAt(edit.element, range.start) ?? edit.element.font)
              .generic;
    return TextEditBar(
      tapGroup: _editGroup,
      bold: _editBold,
      italic: _editItalic,
      underline: _editUnderline,
      strikethrough: _editStrike,
      family: family,
      onBold: _toggleBold,
      onItalic: _toggleItalic,
      onUnderline: _toggleUnderline,
      onStrikethrough: _toggleStrike,
      onFamily: _cycleFamily,
      onDelete: () => _finishEdit(delete: true),
      onDone: _finishEdit,
      labels: TextEditLabels(
        bold: l10n.textBold,
        italic: l10n.textItalic,
        underline: l10n.textUnderline,
        strikethrough: l10n.textStrikethrough,
        family: (f) => l10n.textFontTooltip(name(f)),
        delete: l10n.textDelete,
        done: l10n.selectDone,
      ),
    );
  }

  Widget _toolBar({required bool wide}) => TapRegion(
    groupId: _editGroup,
    child: _toolBarContent(wide: wide),
  );

  Widget _toolBarContent({required bool wide}) {
    final t = context.ink;
    final buttons = ToolButtons(
      tools: _tools,
      onSettings: _openPenSettings,
      onInsertImage: () => unawaited(_insertImage()),
      pill: !wide,
    );
    if (wide) {
      return Container(
        height: 52,
        decoration: BoxDecoration(
          color: t.surface,
          border: Border(bottom: BorderSide(color: t.border)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            buttons,
            const _Divider(),
            ColorSwatches(tools: _tools),
            const _Divider(),
            WidthPresets(tools: _tools),
            const _Divider(),
            EraserModeToggle(tools: _tools),
            FingerToggle(tools: _tools),
          ],
        ),
      );
    }
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: t.surface,
          borderRadius: BorderRadius.circular(26),
          border: Border.all(color: t.border),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF14182B).withValues(alpha: 0.2),
              blurRadius: 28,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            buttons,
            const _Divider(),
            ColorButton(
              tools: _tools,
              onTap: () => setState(() => _quickOpen = !_quickOpen),
            ),
            EraserModeToggle(tools: _tools),
            FingerToggle(tools: _tools),
          ],
        ),
      ),
    );
  }

  /// Colours and widths of the selected tool above the narrow toolbar, with
  /// a button for all settings.
  Widget _quickStrip() =>
      TapRegion(groupId: _editGroup, child: _quickStripContent());

  Widget _quickStripContent() {
    final t = context.ink;
    final l10n = AppLocalizations.of(context);
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: t.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: t.border),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF14182B).withValues(alpha: 0.16),
              blurRadius: 20,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ColorSwatches(tools: _tools, size: 22, spacing: 6),
            const SizedBox(width: 10),
            WidthPresets(tools: _tools),
            IconButton(
              key: const Key('pen-settings-button'),
              tooltip: l10n.penSettingsTitle,
              visualDensity: VisualDensity.compact,
              onPressed: () => unawaited(_openPenSettings(_tools.tool)),
              icon: InkIcon(InkIcons.more, color: t.textSecondary),
            ),
          ],
        ),
      ),
    );
  }

  /// What can be done with the selection: crop, reorder and delete it, or
  /// end the selection.
  Widget _selectionBar(AppLocalizations l10n) {
    final t = context.ink;
    return ValueListenableBuilder<SelectionInfo>(
      valueListenable: _selectionInfo,
      builder: (context, info, _) {
        if (info.count == 0) return const SizedBox.shrink();
        final viewport = _viewport.currentState;
        Widget button(
          String key,
          String tooltip,
          InkIconData icon,
          VoidCallback? onTap, {
          Color? color,
          bool active = false,
        }) => IconButton(
          key: Key(key),
          tooltip: tooltip,
          isSelected: active,
          onPressed: onTap,
          icon: InkIcon(icon, color: color ?? (active ? t.accent : t.text)),
        );
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width - 16,
          ),
          child: Material(
            key: const Key('selection-bar'),
            color: t.surface,
            elevation: 4,
            shape: StadiumBorder(side: BorderSide(color: t.border)),
            clipBehavior: Clip.antiAlias,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Padding(
                padding: const EdgeInsets.only(left: 16, right: 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      l10n.selectionCount(info.count),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (info.text)
                      button(
                        'selection-edit',
                        l10n.textEdit,
                        InkIcons.text,
                        () {
                          final text = viewport?.selectedText;
                          if (text != null) {
                            _startEdit(viewport!.selectionPage, text);
                          }
                        },
                      ),
                    if (info.image) ...[
                      button(
                        'selection-crop',
                        info.cropping ? l10n.imageCropDone : l10n.imageCrop,
                        info.cropping ? InkIcons.check : InkIcons.crop,
                        viewport?.toggleCrop,
                        active: info.cropping,
                      ),
                      if (info.cropped)
                        button(
                          'selection-crop-reset',
                          l10n.imageCropReset,
                          InkIcons.resetCrop,
                          viewport?.resetCrop,
                        ),
                      button(
                        'selection-front',
                        l10n.imageToFront,
                        InkIcons.toFront,
                        viewport?.bringToFront,
                      ),
                      button(
                        'selection-back',
                        l10n.imageToBack,
                        InkIcons.toBack,
                        viewport?.sendToBack,
                      ),
                    ],
                    button(
                      'selection-copy',
                      l10n.selectionCopy,
                      InkIcons.duplicate,
                      _copySelection,
                    ),
                    button(
                      'selection-cut',
                      l10n.selectionCut,
                      InkIcons.cut,
                      _cutSelection,
                    ),
                    button(
                      'selection-paste',
                      l10n.selectionPaste,
                      InkIcons.paste,
                      _clip == null ? null : _pasteClip,
                    ),
                    button(
                      'selection-duplicate',
                      l10n.selectionDuplicate,
                      InkIcons.duplicateSelection,
                      _duplicateSelection,
                    ),
                    if (info.rotatable) ...[
                      button(
                        'selection-rotate-left',
                        l10n.selectionRotateLeft,
                        InkIcons.rotateLeft,
                        viewport == null
                            ? null
                            : () => viewport.rotateSelection(-9000),
                      ),
                      button(
                        'selection-rotate-right',
                        l10n.selectionRotateRight,
                        InkIcons.rotateRight,
                        viewport == null
                            ? null
                            : () => viewport.rotateSelection(9000),
                      ),
                    ],
                    if (info.ink)
                      button(
                        'selection-style',
                        l10n.selectionStyle,
                        InkIcons.ballpoint,
                        viewport == null
                            ? null
                            : () => showSelectionStyle(
                                context,
                                viewport,
                                _selectionInfo,
                              ),
                      ),
                    button(
                      'selection-delete',
                      l10n.selectionDelete,
                      InkIcons.trash,
                      viewport?.deleteSelection,
                      color: t.danger,
                    ),
                    button(
                      'selection-clear',
                      l10n.selectionClear,
                      InkIcons.close,
                      viewport?.clearSelection,
                      color: t.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Asks for an image and places it on the page in view, selected, so that
  /// it can be moved, resized and cropped with the select tool.
  Future<void> _insertImage() async {
    final l10n = AppLocalizations.of(context);
    final index = _currentIndex;
    final page = _editor.pages[index];
    if (!page.isEditable) return _tell(l10n.imageCannotBeAdded);
    final exchange = ExchangeScope.maybeOf(context);
    if (exchange == null) return;
    final Uint8List data;
    try {
      final pick = await exchange.pickImage();
      if (pick == null) return;
      data = await pick.read();
    } on Exception {
      if (mounted) _tell(l10n.imageUnreadable);
      return;
    }
    final result = await prepareImage(data);
    if (!mounted) return;
    switch (result) {
      case ImageRejected(:final problem):
        return _tell(switch (problem) {
          ImageProblem.unsupported => l10n.imageNotSupported,
          ImageProblem.tooLarge => l10n.imageTooLarge,
          ImageProblem.unreadable => l10n.imageUnreadable,
        });
      case ImageReady():
        // The page may have been removed while the dialog was open.
        final at = _editor.pages.indexWhere((p) => identical(p, page));
        if (at < 0) return;
        final path = NoteEditor.assetPathFor(result.bytes, result.extension);
        // Decoded before it is placed, so that it is never drawn as a
        // placeholder.
        if (!await _images!.addImage(path, result.bytes) || !mounted) {
          if (mounted) _tell(l10n.imageNotSupported);
          return;
        }
        final center =
            _viewport.currentState?.viewCenterOnPage(at) ??
            Offset(page.width / 2, page.height / 2);
        final place = placeImage(
          pixelWidth: result.width,
          pixelHeight: result.height,
          pageWidth: page.width,
          pageHeight: page.height,
          centerX: center.dx,
          centerY: center.dy,
        );
        final asset = _editor.addImage(
          at,
          bytes: result.bytes,
          extension: result.extension,
          pixelWidth: result.width,
          pixelHeight: result.height,
          x: place.x,
          y: place.y,
          width: place.width,
          height: place.height,
        );
        _tools.tool = EditorTool.select;
        _viewport.currentState?.selectAsset(at, asset);
    }
  }

  Widget _pageNavigator(AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    // The buttons depend on the page in view, which changes without a build
    // of the screen.
    return ListenableBuilder(
      listenable: _currentPage,
      builder: (context, _) => _pill(l10n, scheme),
    );
  }

  Widget _pill(AppLocalizations l10n, ColorScheme scheme) {
    return Material(
      color: scheme.inverseSurface,
      borderRadius: BorderRadius.circular(22),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              key: const Key('previous-page'),
              tooltip: l10n.previousPage,
              visualDensity: VisualDensity.compact,
              onPressed: _currentIndex > 0
                  ? () => _goTo(_currentIndex - 1)
                  : null,
              icon: InkIcon(
                InkIcons.chevronLeft,
                size: 18,
                color: scheme.onInverseSurface,
                strokeWidth: 2,
              ),
            ),
            ValueListenableBuilder<int>(
              valueListenable: _currentPage,
              builder: (context, p, _) => Text(
                key: const Key('page-counter'),
                l10n.pageCounter(
                  p.clamp(1, _editor.pages.length),
                  _editor.pages.length,
                ),
                style: TextStyle(
                  color: scheme.onInverseSurface,
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
            ),
            IconButton(
              key: const Key('next-page'),
              tooltip: l10n.nextPage,
              visualDensity: VisualDensity.compact,
              onPressed: _currentIndex < _editor.pages.length - 1
                  ? () => _goTo(_currentIndex + 1)
                  : null,
              icon: InkIcon(
                InkIcons.chevronRight,
                size: 18,
                color: scheme.onInverseSurface,
                strokeWidth: 2,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final doc = widget.document;
    final tiles = _tiles!;
    final wide = MediaQuery.sizeOf(context).width >= 720;
    // The system navigation bar: the page is drawn behind it.
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        // The first step back brings the bars back.
        if (_fullscreen) return _setFullscreen(false);
        unawaited(_leave());
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
          const SingleActivator(
            LogicalKeyboardKey.keyZ,
            control: true,
            shift: true,
          ): _redo,
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): _redo,
          const SingleActivator(LogicalKeyboardKey.keyC, control: true):
              _copySelection,
          const SingleActivator(LogicalKeyboardKey.keyX, control: true):
              _cutSelection,
          const SingleActivator(LogicalKeyboardKey.keyV, control: true):
              _pasteClip,
          const SingleActivator(LogicalKeyboardKey.keyD, control: true):
              _duplicateSelection,
          const SingleActivator(LogicalKeyboardKey.delete): () {
            if (_edit == null) _viewport.currentState?.deleteSelection();
          },
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_edit != null) return _finishEdit();
            if (_selectionInfo.value.count > 0) {
              return _viewport.currentState?.clearSelection();
            }
            if (_fullscreen) _setFullscreen(false);
          },
          const SingleActivator(LogicalKeyboardKey.f11): () =>
              _setFullscreen(!_fullscreen),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: _fullscreen
                ? null
                : AppBar(
                    leading: BackButton(onPressed: () => unawaited(_leave())),
                    title: ListenableBuilder(
                      listenable: _session,
                      builder: (context, _) => _FileTitle(
                        name: _fileTitle(),
                        tooltip: l10n.menuRename,
                        onTap: _rename,
                      ),
                    ),
                    actions: [
                      _SaveChip(
                        session: _session,
                        onTap: _onSaveChipTap,
                        compact: !wide,
                      ),
                      ListenableBuilder(
                        listenable: _session,
                        builder: (context, _) => IconButton(
                          tooltip: l10n.editorUndo,
                          icon: InkIcon(
                            InkIcons.undo,
                            color: _editor.canUndo ? t.text : t.subtle,
                          ),
                          onPressed: _editor.canUndo ? _undo : null,
                        ),
                      ),
                      ListenableBuilder(
                        listenable: _session,
                        builder: (context, _) => IconButton(
                          tooltip: l10n.editorRedo,
                          icon: InkIcon(
                            InkIcons.redo,
                            color: _editor.canRedo ? t.text : t.subtle,
                          ),
                          onPressed: _editor.canRedo ? _redo : null,
                        ),
                      ),
                      // On a wide screen the tab strip shows the open notes.
                      if (!wide) const TabCountButton(),
                      // On a phone the menu has it: the bar is full.
                      if (wide)
                        IconButton(
                          key: const Key('fullscreen-button'),
                          tooltip: l10n.menuFullscreen,
                          icon: InkIcon(InkIcons.fullscreen, color: t.text),
                          onPressed: () => _setFullscreen(true),
                        ),
                      // On a phone the menu has it: the bar is full.
                      if (wide)
                        IconButton(
                          key: const Key('layers-button'),
                          tooltip: l10n.layersTitle,
                          icon: InkIcon(InkIcons.layers, color: t.text),
                          onPressed: _openLayers,
                        ),
                      // In the tabs a phone's bar has the count of the open notes
                      // instead; the menu opens the overview there.
                      if (wide || _workspace == null)
                        IconButton(
                          key: const Key('pages-button'),
                          tooltip: l10n.pagesTitle,
                          isSelected: wide && _stripOpen,
                          icon: InkIcon(
                            InkIcons.pages,
                            color: wide && _stripOpen ? t.accent : t.text,
                          ),
                          onPressed: () {
                            if (wide) {
                              setState(() => _stripOpen = !_stripOpen);
                            } else {
                              unawaited(_openOverview());
                            }
                          },
                        ),
                      PopupMenuButton<String>(
                        key: const Key('more-menu'),
                        tooltip: l10n.moreActions,
                        icon: InkIcon(InkIcons.more, color: t.text),
                        onSelected: (v) {
                          switch (v) {
                            case 'add':
                              _addPage();
                            case 'duplicate':
                              _duplicatePage();
                            case 'paste':
                              _pasteClip();
                            case 'pdf':
                              unawaited(_insertPdf());
                            case 'export-pdf':
                              unawaited(_exportPdf());
                            case 'fullscreen':
                              _setFullscreen(true);
                            case 'layers':
                              _openLayers();
                            case 'page-settings':
                              _openPageSettings();
                            case 'delete':
                              unawaited(_deletePage());
                            case 'all':
                              unawaited(_openOverview());
                            case 'notices':
                              Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => NoticesScreen(
                                    document: doc,
                                    notices: List.of(_notices),
                                  ),
                                ),
                              );
                          }
                        },
                        itemBuilder: (context) => [
                          PopupMenuItem(
                            value: 'add',
                            child: _MenuRow(InkIcons.plus, l10n.addPage),
                          ),
                          PopupMenuItem(
                            key: const Key('menu-paste'),
                            value: 'paste',
                            enabled: _clip != null,
                            child: _MenuRow(
                              InkIcons.paste,
                              l10n.selectionPaste,
                            ),
                          ),
                          PopupMenuItem(
                            key: const Key('menu-fullscreen'),
                            value: 'fullscreen',
                            child: _MenuRow(
                              InkIcons.fullscreen,
                              l10n.menuFullscreen,
                            ),
                          ),
                          PopupMenuItem(
                            key: const Key('menu-layers'),
                            value: 'layers',
                            child: _MenuRow(InkIcons.layers, l10n.layersTitle),
                          ),
                          PopupMenuItem(
                            key: const Key('menu-page-settings'),
                            value: 'page-settings',
                            child: _MenuRow(
                              InkIcons.pages,
                              l10n.pageSettingsTitle,
                            ),
                          ),
                          PopupMenuItem(
                            key: const Key('menu-insert-pdf'),
                            value: 'pdf',
                            child: _MenuRow(InkIcons.pages, l10n.menuInsertPdf),
                          ),
                          PopupMenuItem(
                            key: const Key('menu-export-pdf'),
                            value: 'export-pdf',
                            child: _MenuRow(InkIcons.pages, l10n.menuExportPdf),
                          ),
                          PopupMenuItem(
                            value: 'duplicate',
                            child: _MenuRow(
                              InkIcons.duplicate,
                              l10n.duplicatePage,
                            ),
                          ),
                          PopupMenuItem(
                            value: 'delete',
                            child: _MenuRow(
                              InkIcons.trash,
                              l10n.deletePage,
                              danger: true,
                            ),
                          ),
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            value: 'all',
                            child: _MenuRow(InkIcons.pages, l10n.allPages),
                          ),
                          PopupMenuItem(
                            value: 'notices',
                            child: Row(
                              children: [
                                Badge(
                                  isLabelVisible: _notices.isNotEmpty,
                                  label: Text('${_notices.length}'),
                                  child: const Icon(
                                    Icons.info_outline,
                                    size: 22,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text(l10n.noticesTooltip),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
            body: Column(
              children: [
                if (wide && !_fullscreen) _toolBar(wide: true),
                Expanded(
                  child: Row(
                    children: [
                      if (wide && _stripOpen && !_fullscreen)
                        ListenableBuilder(
                          listenable: _currentPage,
                          builder: (context, _) => PageStrip(
                            editor: _editor,
                            thumbnails: _thumbnails!,
                            current: _currentIndex,
                            onOpen: _goTo,
                            onAdd: _addPage,
                            onMove: (from, to) {
                              if (!_editor.canChangePages) {
                                return _tell(l10n.pagesCannotChange);
                              }
                              _editor.movePage(from, to);
                            },
                            onDelete: (i) => unawaited(_deletePage(i)),
                          ),
                        ),
                      Expanded(
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: EditorViewport(
                                key: _viewport,
                                editor: _editor,
                                tiles: tiles,
                                tools: _tools,
                                unreadableTitle: l10n.unreadablePageTitle,
                                unreadableDetail: l10n.unreadablePageDetail,
                                selectionInfo: _selectionInfo,
                                onCurrentPage: (n) => _currentPage.value = n,
                                initialZoom: widget.initialZoom,
                                initialOffset: widget.initialOffset,
                                onViewChanged: widget.onViewChanged,
                                onReadOnlyPage: _onReadOnlyPage,
                                onTextTap: _onTextTap,
                                onTextBox: _onTextBox,
                              ),
                            ),
                            if (_edit != null)
                              Positioned.fill(child: _editOverlay(l10n)),
                            Positioned(
                              left: 0,
                              right: 0,
                              top: 12,
                              child: Center(
                                child: _edit != null
                                    ? _textBar(l10n)
                                    : _selectionBar(l10n),
                              ),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom:
                                  (wide && !_fullscreen ? 16 : 80) +
                                  bottomInset,
                              child: Center(child: _pageNavigator(l10n)),
                            ),
                            if ((!wide || _fullscreen) && _quickOpen)
                              Positioned(
                                left: 8,
                                right: 8,
                                bottom: 76 + bottomInset,
                                child: Center(child: _quickStrip()),
                              ),
                            if (!wide || _fullscreen)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 16 + bottomInset,
                                // A very narrow screen shrinks the bar to fit.
                                child: Center(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      child: _toolBar(wide: false),
                                    ),
                                  ),
                                ),
                              ),
                            if (_fullscreen)
                              Positioned(
                                right: 12,
                                top: 12,
                                child: IconButton.filledTonal(
                                  key: const Key('fullscreen-exit'),
                                  tooltip: l10n.fullscreenExit,
                                  onPressed: () => _setFullscreen(false),
                                  icon: InkIcon(
                                    InkIcons.exitFullscreen,
                                    color: t.text,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The title of the screen: the file name, which a tap lets the user change.
class _FileTitle extends StatelessWidget {
  const _FileTitle({
    required this.name,
    required this.tooltip,
    required this.onTap,
  });

  final String name;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Align(
      alignment: Alignment.centerLeft,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          key: const Key('file-title'),
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).appBarTheme.titleTextStyle,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.edit_outlined, size: 16, color: t.subtle),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 28,
    margin: const EdgeInsets.symmetric(horizontal: 12),
    color: context.ink.border,
  );
}

class _MenuRow extends StatelessWidget {
  const _MenuRow(this.icon, this.text, {this.danger = false});

  final InkIconData icon;
  final String text;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    final color = danger ? t.danger : t.text;
    return Row(
      children: [
        InkIcon(icon, size: 20, color: color),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: color),
          ),
        ),
      ],
    );
  }
}

enum _ConflictChoice { copy, loadTheirs, overwrite, later }

class _SaveChip extends StatelessWidget {
  const _SaveChip({
    required this.session,
    required this.onTap,
    this.compact = false,
  });

  final EditorSession session;
  final VoidCallback onTap;

  /// Only the icon, for a phone, where the app bar has little room.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final (label, icon, color) = switch (session.state) {
          SaveState.saved => (l10n.saveStateSaved, Icons.check, t.success),
          SaveState.unsaved => (l10n.saveStateUnsaved, Icons.circle, t.muted),
          SaveState.saving => (l10n.saveStateSaving, Icons.sync, t.muted),
          SaveState.conflict => (
            l10n.saveStateConflict,
            Icons.warning_amber,
            t.danger,
          ),
          SaveState.failed => (
            l10n.saveStateFailed,
            Icons.error_outline,
            t.danger,
          ),
        };
        return Semantics(
          button: true,
          label: label,
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: compact ? 20 : 16, color: color),
                  if (!compact) ...[
                    const SizedBox(width: 4),
                    Text(
                      label,
                      key: const Key('save-state'),
                      style: TextStyle(color: color, fontSize: 13),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A text box that is being edited.
class _TextEdit {
  _TextEdit({
    required this.page,
    required this.element,
    required this.created,
    required this.controller,
    required this.focus,
  });

  final int page;

  /// The text object as it is now.
  TextElement element;

  /// The edit made this text: ending it without content leaves nothing.
  final bool created;
  final SpanTextController controller;
  final FocusNode focus;

  void dispose() {
    controller.dispose();
    focus.dispose();
  }
}
