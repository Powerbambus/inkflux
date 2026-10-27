// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:inkflux_core/inkflux_core.dart';

import '../l10n/app_localizations.dart';
import '../theme/ink_tokens.dart';
import '../ui/ink_icon.dart';
import '../theme/page_inversion.dart';
import 'page_thumbnails.dart';

/// The picture of a page, with a frame; a page that cannot be read shows a
/// note instead.
class PageThumbnail extends StatelessWidget {
  const PageThumbnail({
    super.key,
    required this.page,
    required this.thumbnails,
    required this.width,
    this.current = false,
    this.selected = false,
    this.showCheck = false,
  });

  final EditablePage page;
  final PageThumbnails thumbnails;
  final double width;
  final bool current;

  /// Chosen in the overview.
  final bool selected;

  /// Show a check mark circle (the overview while choosing).
  final bool showCheck;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final content = page.content;
    final ratio = content == null
        ? 21000 / 29700
        : content.width / content.height;
    final highlight = current || selected;
    return SizedBox(
      width: width,
      height: width / ratio,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              color: t.paper,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: highlight ? t.accent : t.border,
                width: highlight ? 2 : 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: t.shadow,
                  blurRadius: 3,
                  offset: const Offset(0, 1),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: content == null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkIcon(InkIcons.brokenPage, color: t.subtle),
                          const SizedBox(height: 4),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            child: Text(
                              l10n.pageCannotBeShown,
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 10.5, color: t.muted),
                            ),
                          ),
                        ],
                      ),
                    )
                  : CustomPaint(
                      painter: _ThumbnailPainter(
                        page,
                        thumbnails,
                        invertPagesOf(context),
                      ),
                      size: Size.infinite,
                    ),
            ),
          ),
          if (showCheck)
            Positioned(
              top: 6,
              right: 6,
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: selected ? t.accent : t.surface,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? t.accent : t.borderStrong,
                    width: 1.5,
                  ),
                ),
                child: selected
                    ? InkIcon(
                        InkIcons.check,
                        size: 14,
                        color: t.onAccent,
                        strokeWidth: 2.4,
                      )
                    : null,
              ),
            ),
        ],
      ),
    );
  }
}

class _ThumbnailPainter extends CustomPainter {
  _ThumbnailPainter(this.page, this.thumbnails, this.invert)
    : super(repaint: thumbnails);

  final EditablePage page;
  final PageThumbnails thumbnails;
  final bool invert;

  @override
  void paint(Canvas canvas, Size size) {
    final image = thumbnails.imageFor(page);
    if (image == null) return;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Offset.zero & size,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..colorFilter = invert ? pageInversionFilter : null,
    );
  }

  @override
  bool shouldRepaint(_ThumbnailPainter old) =>
      old.page != page || old.thumbnails != thumbnails || old.invert != invert;
}

/// The strip of pages at the side of the editor.
class PageStrip extends StatelessWidget {
  const PageStrip({
    super.key,
    required this.editor,
    required this.thumbnails,
    required this.current,
    required this.onOpen,
    required this.onAdd,
    required this.onMove,
    required this.onDelete,
  });

  final NoteEditor editor;
  final PageThumbnails thumbnails;

  /// 0-based index of the page in view.
  final int current;
  final ValueChanged<int> onOpen;
  final VoidCallback onAdd;

  /// Moves the page at the first index to the second.
  final void Function(int from, int to) onMove;
  final ValueChanged<int> onDelete;

  Future<void> _menu(BuildContext context, int i, Offset at) async {
    final l10n = AppLocalizations.of(context);
    final size = MediaQuery.sizeOf(context);
    final last = editor.pages.length - 1;
    final choice = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(at.dx, at.dy, size.width - at.dx, 0),
      items: [
        PopupMenuItem(
          key: const Key('strip-menu-up'),
          value: 'up',
          enabled: i > 0,
          child: Text(l10n.movePageUp),
        ),
        PopupMenuItem(
          key: const Key('strip-menu-down'),
          value: 'down',
          enabled: i < last,
          child: Text(l10n.movePageDown),
        ),
        PopupMenuItem(
          key: const Key('strip-menu-move'),
          value: 'move',
          child: Text(l10n.movePageTo),
        ),
        PopupMenuItem(
          key: const Key('strip-menu-delete'),
          value: 'delete',
          child: Text(l10n.deletePage),
        ),
      ],
    );
    if (choice == null || !context.mounted) return;
    switch (choice) {
      case 'up':
        onMove(i, i - 1);
      case 'down':
        onMove(i, i + 1);
      case 'move':
        final to = await askPagePosition(context, i, editor.pages.length);
        if (to != null) onMove(i, to);
      case 'delete':
        onDelete(i);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return Container(
      key: const Key('page-strip'),
      width: 132,
      decoration: BoxDecoration(
        color: t.background,
        border: Border(right: BorderSide(color: t.border)),
      ),
      child: Column(
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(vertical: 16),
              itemCount: editor.pages.length,
              itemBuilder: (context, i) {
                final page = editor.pages[i];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Semantics(
                    button: true,
                    selected: i == current,
                    label: l10n.pageNumberLabel(i + 1),
                    child: Builder(
                      builder: (tile) => InkWell(
                        key: Key('strip-page-$i'),
                        borderRadius: BorderRadius.circular(8),
                        onTap: () => onOpen(i),
                        // A long press (or a right click) opens the menu.
                        onLongPress: editor.canChangePages
                            ? () => unawaited(
                                _menu(
                                  tile,
                                  i,
                                  (tile.findRenderObject()! as RenderBox)
                                      .localToGlobal(Offset.zero),
                                ),
                              )
                            : null,
                        onSecondaryTapDown: editor.canChangePages
                            ? (d) =>
                                  unawaited(_menu(context, i, d.globalPosition))
                            : null,
                        child: Column(
                          children: [
                            Center(
                              child: PageThumbnail(
                                page: page,
                                thumbnails: thumbnails,
                                width: 76,
                                current: i == current,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${i + 1}',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: i == current ? t.accent : t.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Tooltip(
              message: l10n.addPage,
              child: IconButton.outlined(
                key: const Key('strip-add'),
                onPressed: editor.canChangePages ? onAdd : null,
                icon: InkIcon(InkIcons.plus, color: t.text),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// All pages as a grid: open one, or choose some to copy, move or delete.
class PagesOverviewScreen extends StatefulWidget {
  const PagesOverviewScreen({
    super.key,
    required this.editor,
    required this.thumbnails,
    required this.title,
    required this.current,
  });

  final NoteEditor editor;
  final PageThumbnails thumbnails;
  final String title;

  /// 0-based index of the page that is open.
  final int current;

  @override
  State<PagesOverviewScreen> createState() => _PagesOverviewScreenState();
}

class _PagesOverviewScreenState extends State<PagesOverviewScreen> {
  late final StreamSubscription<void> _structure;
  final _chosen = Set<EditablePage>.identity();
  bool _selecting = false;

  NoteEditor get editor => widget.editor;

  @override
  void initState() {
    super.initState();
    _structure = editor.structure.listen((_) {
      if (!mounted) return;
      setState(() {
        // Pages that are gone (undo) cannot stay chosen.
        _chosen.removeWhere((p) => !editor.pages.any((q) => identical(p, q)));
      });
    });
  }

  @override
  void dispose() {
    unawaited(_structure.cancel());
    super.dispose();
  }

  List<int> get _chosenIndexes => [
    for (var i = 0; i < editor.pages.length; i++)
      if (_chosen.contains(editor.pages[i])) i,
  ];

  void _tell(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _add() {
    final l10n = AppLocalizations.of(context);
    if (!editor.canChangePages) return _tell(l10n.pagesCannotChange);
    editor.addPage(at: widget.current + 1, like: widget.current);
  }

  void _duplicate() {
    final l10n = AppLocalizations.of(context);
    final indexes = _chosenIndexes.reversed.toList();
    if (indexes.any((i) => !editor.pages[i].isEditable)) {
      return _tell(l10n.pageCannotBeCopied);
    }
    // One step in the history; from the back so that indexes stay valid.
    editor.beginGroup('Duplicate pages');
    for (final i in indexes) {
      editor.duplicatePage(i);
    }
    editor.endGroup();
    setState(_chosen.clear);
  }

  void _insertAfter() {
    final l10n = AppLocalizations.of(context);
    if (!editor.canChangePages) return _tell(l10n.pagesCannotChange);
    final i = _chosenIndexes.single;
    editor.addPage(at: i + 1, like: i);
  }

  void _toggleAll() {
    setState(() {
      if (_chosen.length == editor.pages.length) {
        _chosen.clear();
      } else {
        _chosen.addAll(editor.pages);
      }
    });
  }

  /// A page dragged onto another one takes its place.
  void _dropOn(int from, int to) {
    if (from == to || !editor.canChangePages) return;
    editor.movePage(from, to);
  }

  Future<void> _delete() async {
    final l10n = AppLocalizations.of(context);
    final indexes = _chosenIndexes;
    if (indexes.length >= editor.pages.length) return _tell(l10n.pagesNeedOne);
    if (!await confirmDeletePages(context, indexes.length) || !mounted) return;
    editor.removePages(indexes);
    setState(_chosen.clear);
  }

  Future<void> _move() async {
    final from = _chosenIndexes.single;
    final to = await askPagePosition(context, from, editor.pages.length);
    if (to == null || !mounted) return;
    editor.movePage(from, to);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final count = editor.pages.length;
    final canChange = editor.canChangePages;
    return Scaffold(
      backgroundColor: t.background,
      appBar: AppBar(
        leading: BackButton(onPressed: () => Navigator.of(context).pop()),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.pagesTitle),
            Text(
              l10n.pagesOverviewSubtitle(widget.title, l10n.pagesCount(count)),
              style: TextStyle(fontSize: 13, color: t.muted),
            ),
          ],
        ),
        actions: [
          IconButton(
            key: const Key('overview-undo'),
            tooltip: l10n.editorUndo,
            onPressed: editor.canUndo && canChange
                ? () => setState(editor.undo)
                : null,
            icon: InkIcon(
              InkIcons.undo,
              color: editor.canUndo && canChange ? t.text : t.subtle,
            ),
          ),
          IconButton(
            key: const Key('overview-redo'),
            tooltip: l10n.editorRedo,
            onPressed: editor.canRedo && canChange
                ? () => setState(editor.redo)
                : null,
            icon: InkIcon(
              InkIcons.redo,
              color: editor.canRedo && canChange ? t.text : t.subtle,
            ),
          ),
          TextButton(
            key: const Key('select-toggle'),
            onPressed: canChange
                ? () => setState(() {
                    _selecting = !_selecting;
                    _chosen.clear();
                  })
                : null,
            child: Text(_selecting ? l10n.selectDone : l10n.selectPages),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: MediaQuery.sizeOf(context).width < 520
                ? IconButton.filled(
                    key: const Key('overview-add'),
                    tooltip: l10n.addPage,
                    onPressed: canChange ? _add : null,
                    icon: InkIcon(InkIcons.plus, size: 18, color: t.onAccent),
                  )
                : FilledButton.icon(
                    key: const Key('overview-add'),
                    onPressed: canChange ? _add : null,
                    icon: InkIcon(InkIcons.plus, size: 18, color: t.onAccent),
                    label: Text(l10n.addPage),
                  ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.all(20),
              gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                maxCrossAxisExtent: 168,
                mainAxisSpacing: 20,
                crossAxisSpacing: 20,
                childAspectRatio: 0.62,
              ),
              itemCount: count,
              itemBuilder: (context, i) {
                final page = editor.pages[i];
                final chosen = _chosen.contains(page);
                return _Reorderable(
                  index: i,
                  enabled: canChange && !_selecting,
                  feedback: PageThumbnail(
                    page: page,
                    thumbnails: widget.thumbnails,
                    width: 96,
                    current: false,
                    selected: false,
                    showCheck: false,
                  ),
                  onDrop: _dropOn,
                  child: Semantics(
                    button: true,
                    selected: chosen || i == widget.current,
                    label: l10n.pageNumberLabel(i + 1),
                    child: InkWell(
                      key: Key('overview-page-$i'),
                      borderRadius: BorderRadius.circular(8),
                      onTap: () {
                        if (_selecting) {
                          setState(() {
                            if (!_chosen.remove(page)) _chosen.add(page);
                          });
                        } else {
                          Navigator.of(context).pop(i);
                        }
                      },
                      child: Column(
                        children: [
                          Expanded(
                            child: LayoutBuilder(
                              builder: (context, c) => Center(
                                child: PageThumbnail(
                                  page: page,
                                  thumbnails: widget.thumbnails,
                                  width: (c.maxHeight * 0.72).clamp(
                                    60,
                                    c.maxWidth,
                                  ),
                                  current: i == widget.current && !_selecting,
                                  selected: chosen,
                                  showCheck: _selecting,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            i == widget.current
                                ? l10n.pageCurrentTag(i + 1)
                                : '${i + 1}',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: i == widget.current ? t.accent : t.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (_selecting)
            Material(
              color: t.surface,
              elevation: 6,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Row(
                    key: const Key('selection-actions'),
                    children: [
                      Text(
                        l10n.pagesSelected(_chosen.length),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      TextButton(
                        key: const Key('action-select-all'),
                        onPressed: _toggleAll,
                        child: Text(
                          _chosen.length == count
                              ? l10n.selectNone
                              : l10n.selectAll,
                        ),
                      ),
                      const Spacer(),
                      _SelectionAction(
                        key: const Key('action-insert'),
                        icon: InkIcons.plus,
                        label: l10n.insertPageAfter,
                        onTap: _chosen.length == 1 ? _insertAfter : null,
                      ),
                      _SelectionAction(
                        key: const Key('action-move'),
                        icon: InkIcons.moveTo,
                        label: l10n.movePageTo,
                        onTap: _chosen.length == 1 ? _move : null,
                      ),
                      _SelectionAction(
                        key: const Key('action-duplicate'),
                        icon: InkIcons.duplicate,
                        label: l10n.duplicatePage,
                        onTap: _chosen.isEmpty ? null : _duplicate,
                      ),
                      _SelectionAction(
                        key: const Key('action-delete'),
                        icon: InkIcons.trash,
                        label: l10n.deletePage,
                        danger: true,
                        onTap: _chosen.isEmpty
                            ? null
                            : () => unawaited(_delete()),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SelectionAction extends StatelessWidget {
  const _SelectionAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final InkIconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    final color = onTap == null
        ? t.subtle
        : danger
        ? t.danger
        : t.text;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkIcon(icon, color: color),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 12, color: color)),
          ],
        ),
      ),
    );
  }
}

/// Asks whether [count] pages shall be deleted.
Future<bool> confirmDeletePages(BuildContext context, int count) async {
  final l10n = AppLocalizations.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(l10n.deletePagesTitle(count)),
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
  return ok == true;
}

/// Asks for the new position of the page at 0-based [from]; returns the
/// 0-based position, or null if cancelled.
Future<int?> askPagePosition(BuildContext context, int from, int count) async {
  final target = await showDialog<int>(
    context: context,
    builder: (_) => _MovePageDialog(current: from + 1, count: count),
  );
  return target == null ? null : (target - 1).clamp(0, count - 1);
}

/// A page that a long press picks up and that other pages accept.
class _Reorderable extends StatelessWidget {
  const _Reorderable({
    required this.index,
    required this.enabled,
    required this.feedback,
    required this.onDrop,
    required this.child,
  });

  final int index;
  final bool enabled;
  final Widget feedback;
  final void Function(int from, int to) onDrop;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final t = context.ink;
    return DragTarget<int>(
      onWillAcceptWithDetails: (d) => d.data != index,
      onAcceptWithDetails: (d) => onDrop(d.data, index),
      builder: (context, candidates, _) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: candidates.isEmpty
              ? null
              : Border.all(color: t.accent, width: 2),
        ),
        child: LongPressDraggable<int>(
          data: index,
          feedback: Material(
            color: Colors.transparent,
            elevation: 8,
            child: feedback,
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: child),
          child: child,
        ),
      ),
    );
  }
}

/// Asks for the new position of a page (1-based).
class _MovePageDialog extends StatefulWidget {
  const _MovePageDialog({required this.current, required this.count});

  final int current;
  final int count;

  @override
  State<_MovePageDialog> createState() => _MovePageDialogState();
}

class _MovePageDialogState extends State<_MovePageDialog> {
  late final _controller = TextEditingController(text: '${widget.current}');

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final n = int.tryParse(_controller.text.trim());
    if (n == null || n < 1 || n > widget.count) return;
    Navigator.of(context).pop(n);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(l10n.movePageTitle),
      content: TextField(
        key: const Key('move-position'),
        controller: _controller,
        autofocus: true,
        keyboardType: TextInputType.number,
        decoration: InputDecoration(
          labelText: l10n.movePageLabel(widget.count),
        ),
        onSubmitted: (_) => _submit(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(onPressed: _submit, child: Text(l10n.movePageAction)),
      ],
    );
  }
}
