// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:inkflux_core/inkflux_core.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../file_opening.dart';
import '../l10n/app_localizations.dart';
import '../render/font_resolver.dart';
import '../render/image_store.dart';
import '../render/render_strings.dart';
import '../theme/ink_tokens.dart';
import '../ui/errors.dart';
import '../viewer/notices_screen.dart';
import 'editor_session.dart';
import 'editor_viewport.dart';
import 'tile_cache.dart';
import 'tool_state.dart';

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
  final _currentPage = ValueNotifier<int>(1);
  final _viewport = GlobalKey<EditorViewportState>();
  late final List<DocumentNotice> _notices = [...widget.document.notices];
  ImageStore? _images;
  PageTileCache? _tiles;
  bool _conflictOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _session.addListener(_onSession);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_tiles != null) return;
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
    _notices.addAll(FontResolver().substitutionNotices(widget.document));
    unawaited(_decodeImages(images));
  }

  Future<void> _decodeImages(ImageStore images) async {
    for (final page in _editor.pages) {
      final content = page.content;
      if (content != null) await images.ensure(content, page.id);
    }
    if (mounted) _tiles?.clear();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _session
      ..removeListener(_onSession)
      ..dispose();
    _tiles?.dispose();
    _images?.dispose();
    _tools.dispose();
    _currentPage.dispose();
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

  Future<void> _openPenSettings(EditorTool tool) async {
    if (tool == EditorTool.eraser) return;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => _PenSettingsSheet(tools: _tools, tool: tool),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final doc = widget.document;
    final tiles = _tiles!;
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
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            appBar: AppBar(
              leading: BackButton(onPressed: () => unawaited(_leave())),
              title: Text(doc.title.isEmpty ? l10n.appName : doc.title),
              actions: [
                _SaveChip(session: _session, onTap: _onSaveChipTap),
                ListenableBuilder(
                  listenable: _session,
                  builder: (context, _) => IconButton(
                    tooltip: l10n.editorUndo,
                    icon: const Icon(Icons.undo),
                    onPressed: _editor.canUndo ? _undo : null,
                  ),
                ),
                ListenableBuilder(
                  listenable: _session,
                  builder: (context, _) => IconButton(
                    tooltip: l10n.editorRedo,
                    icon: const Icon(Icons.redo),
                    onPressed: _editor.canRedo ? _redo : null,
                  ),
                ),
                IconButton(
                  tooltip: l10n.noticesTooltip,
                  icon: Badge(
                    isLabelVisible: _notices.isNotEmpty,
                    label: Text('${_notices.length}'),
                    child: const Icon(Icons.info_outline),
                  ),
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => NoticesScreen(
                        document: doc,
                        notices: List.of(_notices),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            body: Stack(
              children: [
                Positioned.fill(
                  child: EditorViewport(
                    key: _viewport,
                    editor: _editor,
                    tiles: tiles,
                    tools: _tools,
                    unreadableTitle: l10n.unreadablePageTitle,
                    unreadableDetail: l10n.unreadablePageDetail,
                    onCurrentPage: (n) => _currentPage.value = n,
                    onReadOnlyPage: _onReadOnlyPage,
                  ),
                ),
                Positioned(
                  left: 16,
                  bottom: 16,
                  child: IgnorePointer(
                    child: _PageCounter(
                      page: _currentPage,
                      count: doc.pageCount,
                    ),
                  ),
                ),
                Positioned(
                  bottom: 16,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: _Toolbar(
                      tools: _tools,
                      onPenSettings: _openPenSettings,
                    ),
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

class _PageCounter extends StatelessWidget {
  const _PageCounter({required this.page, required this.count});

  final ValueNotifier<int> page;
  final int count;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.inverseSurface,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: ValueListenableBuilder<int>(
          valueListenable: page,
          builder: (context, p, _) => Text(
            l10n.pageCounter(p, count),
            style: TextStyle(color: scheme.onInverseSurface),
          ),
        ),
      ),
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.tools, required this.onPenSettings});

  final ToolState tools;
  final Future<void> Function(EditorTool) onPenSettings;

  static const _icons = {
    EditorTool.ballpoint: Icons.edit,
    EditorTool.fountain: Icons.border_color,
    EditorTool.pencil: Icons.draw,
    EditorTool.highlighter: Icons.highlight,
    EditorTool.eraser: Icons.auto_fix_normal,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    String name(EditorTool tool) => switch (tool) {
      EditorTool.ballpoint => l10n.toolBallpoint,
      EditorTool.fountain => l10n.toolFountain,
      EditorTool.pencil => l10n.toolPencil,
      EditorTool.highlighter => l10n.toolHighlighter,
      EditorTool.eraser => l10n.toolEraser,
    };
    return ListenableBuilder(
      listenable: tools,
      builder: (context, _) => Material(
        color: t.surface,
        elevation: 3,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(28),
          side: BorderSide(color: t.border),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final tool in EditorTool.values)
                _ToolButton(
                  key: Key('tool-${tool.name}'),
                  label: name(tool),
                  icon: _icons[tool]!,
                  selected: tools.tool == tool,
                  color: tools.colorOf(tool),
                  onTap: () {
                    if (tools.tool == tool) {
                      unawaited(onPenSettings(tool));
                    } else {
                      tools.tool = tool;
                    }
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToolButton extends StatelessWidget {
  const _ToolButton({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final InkColor? color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return Tooltip(
      message: label,
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: selected ? t.accent.withValues(alpha: 0.14) : null,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(icon, color: selected ? t.accent : t.muted),
                if (color != null)
                  Positioned(
                    right: 6,
                    bottom: 6,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: Color(color!.withAlpha(255).argb),
                        shape: BoxShape.circle,
                        border: Border.all(color: t.surface, width: 1.5),
                      ),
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

class _PenSettingsSheet extends StatelessWidget {
  const _PenSettingsSheet({required this.tools, required this.tool});

  final ToolState tools;
  final EditorTool tool;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final highlighter = tool == EditorTool.highlighter;
    final palette = highlighter ? highlighterPalette : penPalette;
    final range = highlighter ? highlighterWidthRange : penWidthRange;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: ListenableBuilder(
          listenable: tools,
          builder: (context, _) {
            final width = tools.widthOf(tool)!;
            final color = tools.colorOf(tool)!;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  l10n.penSettingsTitle,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 16),
                Text(l10n.penColorLabel, style: TextStyle(color: t.muted)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final c in palette)
                      Semantics(
                        button: true,
                        selected: c == color,
                        label: l10n.penColorLabel,
                        child: GestureDetector(
                          key: Key('color-${c.argb.toRadixString(16)}'),
                          onTap: () => tools.setColor(tool, c),
                          child: Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              // The swatch shows the hue; the stroke
                              // itself is drawn with the alpha.
                              color: Color(c.withAlpha(255).argb),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: c == color ? t.accent : t.border,
                                width: c == color ? 3 : 1,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Text(l10n.penWidthLabel, style: TextStyle(color: t.muted)),
                    const Spacer(),
                    Text(l10n.penWidthValue((width / 100).toStringAsFixed(1))),
                  ],
                ),
                Slider(
                  key: const Key('width-slider'),
                  min: range.min.toDouble(),
                  max: range.max.toDouble(),
                  value: width.clamp(range.min, range.max).toDouble(),
                  onChanged: (v) => tools.setWidth(tool, v.round()),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.fingerDrawsLabel),
                  subtitle: Text(l10n.fingerDrawsHint),
                  value: tools.fingerDraws,
                  onChanged: (v) => tools.fingerDraws = v,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
