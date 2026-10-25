// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../exchange/file_exchange.dart';
import '../file_opening.dart';
import '../l10n/app_localizations.dart';
import '../render/font_resolver.dart';
import '../render/image_store.dart';
import '../render/render_strings.dart';
import '../theme/ink_tokens.dart';
import '../ui/dialogs.dart';
import '../ui/errors.dart';
import '../ui/ink_icon.dart';
import '../viewer/notices_screen.dart';
import 'editor_session.dart';
import 'image_import.dart';
import 'editor_toolbar.dart';
import 'editor_viewport.dart';
import 'page_thumbnails.dart';
import 'page_views.dart';
import 'tile_cache.dart';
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
    this.autosaveDelay = const Duration(seconds: 2),
  });

  final Document document;

  /// The file as it was read; saves patch these bytes.
  final Uint8List bytes;
  final NoteStorage storage;
  final StoragePath path;
  final VersionToken token;
  final Duration autosaveDelay;

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen>
    with WidgetsBindingObserver {
  late final NoteEditor _editor = NoteEditor(widget.document, widget.bytes);
  late final EditorSession _session = EditorSession(
    editor: _editor,
    storage: widget.storage,
    path: widget.path,
    token: widget.token,
    autosaveDelay: widget.autosaveDelay,
  );
  final _tools = ToolState();
  ToolStatePersistence? _toolSaver;
  final _currentPage = ValueNotifier<int>(1);
  final _selectionInfo = ValueNotifier<SelectionInfo>(const SelectionInfo());
  final _viewport = GlobalKey<EditorViewportState>();
  late final List<DocumentNotice> _notices = [...widget.document.notices];
  ImageStore? _images;
  PageTileCache? _tiles;
  PageThumbnails? _thumbnails;
  late final StreamSubscription<void> _structure;
  bool _stripOpen = true;
  bool _quickOpen = false;
  bool _conflictOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session.addListener(_onSession);
    _structure = _editor.structure.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_tiles != null) return;
    final toolStore = ToolStoreScope.maybeOf(context);
    if (toolStore != null) _toolSaver = ToolStatePersistence(_tools, toolStore);
    final l10n = AppLocalizations.of(context);
    final images = ImageStore(
      document: widget.document,
      onNotice: (n) {
        if (mounted) setState(() => _notices.add(n));
      },
    );
    _images = images;
    _tiles = PageTileCache(
      editor: _editor,
      images: images,
      strings: RenderStrings(
        missingAsset: l10n.placeholderMissingAsset,
        unsupportedAsset: l10n.placeholderUnsupportedAsset,
        corruptAsset: l10n.placeholderCorruptAsset,
        pdfNotSupported: l10n.placeholderPdfNotSupported,
      ),
    );
    _thumbnails = PageThumbnails(
      editor: _editor,
      images: images,
      strings: _tiles!.strings,
    );
    _notices.addAll(FontResolver().substitutionNotices(widget.document));
    unawaited(_decodeImages(images));
  }

  Future<void> _decodeImages(ImageStore images) async {
    for (final page in _editor.pages) {
      final content = page.content;
      if (content != null) await images.ensure(content, page.id);
    }
    if (mounted) {
      _tiles?.clear();
      _thumbnails?.clear();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session
      ..removeListener(_onSession)
      ..dispose();
    unawaited(_structure.cancel());
    _thumbnails?.dispose();
    _tiles?.dispose();
    _images?.dispose();
    unawaited(_toolSaver?.dispose());
    _tools.dispose();
    _currentPage.dispose();
    _selectionInfo.dispose();
    _editor.dispose();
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
    if (_session.state == SaveState.conflict && !_conflictOpen) {
      _conflictOpen = true;
      unawaited(_showConflict().whenComplete(() => _conflictOpen = false));
    }
  }

  // --- leaving -------------------------------------------------------------

  Future<void> _leave() async {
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

  void _undo() => _editor.undo();
  void _redo() => _editor.redo();

  Future<void> _openPenSettings(EditorTool tool) =>
      showPenSettings(context, _tools, tool);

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

  Widget _toolBar({required bool wide}) {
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
          ],
        ),
      ),
    );
  }

  /// Colours and widths of the selected tool above the narrow toolbar, with
  /// a button for all settings.
  Widget _quickStrip() {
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
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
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
          const SingleActivator(LogicalKeyboardKey.delete): () =>
              _viewport.currentState?.deleteSelection(),
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              _viewport.currentState?.clearSelection(),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: AppBar(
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
                _SaveChip(session: _session, onTap: _onSaveChipTap),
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
                      value: 'duplicate',
                      child: _MenuRow(InkIcons.duplicate, l10n.duplicatePage),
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
                            child: const Icon(Icons.info_outline, size: 22),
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
                if (wide) _toolBar(wide: true),
                Expanded(
                  child: Row(
                    children: [
                      if (wide && _stripOpen)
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
                                onReadOnlyPage: _onReadOnlyPage,
                              ),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              top: 12,
                              child: Center(child: _selectionBar(l10n)),
                            ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: wide ? 16 : 80,
                              child: Center(child: _pageNavigator(l10n)),
                            ),
                            if (!wide && _quickOpen)
                              Positioned(
                                left: 8,
                                right: 8,
                                bottom: 76,
                                child: Center(child: _quickStrip()),
                              ),
                            if (!wide)
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 16,
                                child: Center(child: _toolBar(wide: false)),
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
        Text(text, style: TextStyle(color: color)),
      ],
    );
  }
}

enum _ConflictChoice { copy, loadTheirs, overwrite, later }

class _SaveChip extends StatelessWidget {
  const _SaveChip({required this.session, required this.onTap});

  final EditorSession session;
  final VoidCallback onTap;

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
                  Icon(icon, size: 16, color: color),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    key: const Key('save-state'),
                    style: TextStyle(color: color, fontSize: 13),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
