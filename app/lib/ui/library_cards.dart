// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../l10n/app_localizations.dart';
import '../library/library_controller.dart';
import '../theme/ink_tokens.dart';
import '../theme/page_inversion.dart';
import 'common.dart';
import 'exchange_actions.dart';
import 'library_actions.dart';
import 'pdf_export_actions.dart';

/// The menu of a card: rename, move, delete.
class EntryMenu extends StatelessWidget {
  const EntryMenu({
    super.key,
    required this.entry,
    required this.library,
    this.compact = false,
  });

  final StorageEntry entry;
  final LibraryController library;

  /// A small round button on a preview; otherwise a plain icon button.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return PopupMenuButton<EntryAction>(
      tooltip: l10n.moreActions,
      onSelected: (a) {
        switch (a) {
          case EntryAction.rename:
            renameEntry(context, library, entry);
          case EntryAction.move:
            moveEntry(context, library, entry);
          case EntryAction.export:
            exportEntry(context, library, entry);
          case EntryAction.exportPdf:
            exportEntryAsPdf(context, library, entry);
          case EntryAction.download:
            downloadEntry(context, library, entry);
          case EntryAction.removeDownload:
            removeDownload(context, library, entry);
          case EntryAction.delete:
            deleteEntry(context, library, entry);
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: EntryAction.rename,
          child: _item(Icons.edit_outlined, l10n.menuRename),
        ),
        PopupMenuItem(
          value: EntryAction.move,
          child: _item(Icons.drive_file_move_outlined, l10n.menuMove),
        ),
        if (entry.kind == EntryKind.note)
          PopupMenuItem(
            value: EntryAction.export,
            child: _item(Icons.ios_share, l10n.menuExport),
          ),
        if (entry.kind == EntryKind.note)
          PopupMenuItem(
            value: EntryAction.exportPdf,
            child: _item(Icons.picture_as_pdf_outlined, l10n.menuExportPdf),
          ),
        if (entry.availability == EntryAvailability.cloudOnly)
          PopupMenuItem(
            value: EntryAction.download,
            child: _item(Icons.download_outlined, l10n.menuDownload),
          ),
        if (entry.availability == EntryAvailability.cachedCopy)
          PopupMenuItem(
            value: EntryAction.removeDownload,
            child: _item(Icons.cloud_off_outlined, l10n.menuRemoveDownload),
          ),
        PopupMenuItem(
          value: EntryAction.delete,
          child: _item(Icons.delete_outline, l10n.menuDelete, color: t.danger),
        ),
      ],
      child: compact
          ? Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: t.surface,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: t.text.withValues(alpha: 0.2),
                    blurRadius: 3,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: Icon(Icons.more_horiz, size: 18, color: t.textSecondary),
            )
          : Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(Icons.more_horiz, size: 20, color: t.subtle),
            ),
    );
  }

  Widget _item(IconData icon, String label, {Color? color}) => Row(
    children: [
      Icon(icon, size: 20, color: color),
      const SizedBox(width: 12),
      Flexible(
        child: Text(
          label,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: color),
        ),
      ),
    ],
  );
}

/// Makes [child] draggable (to move it onto a folder) when [enabled].
class EntryDraggable extends StatelessWidget {
  const EntryDraggable({
    super.key,
    required this.entry,
    required this.enabled,
    required this.child,
  });

  final StorageEntry entry;
  final bool enabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final feedback = Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: context.ink.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: context.ink.accent),
          boxShadow: const [
            BoxShadow(
              color: Color(0x33000000),
              blurRadius: 12,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Text(
          displayName(entry),
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: context.ink.text,
            decoration: TextDecoration.none,
          ),
        ),
      ),
    );
    final childWhenDragging = Opacity(opacity: 0.4, child: child);
    return dragStartsImmediately
        ? Draggable<StorageEntry>(
            data: entry,
            feedback: feedback,
            childWhenDragging: childWhenDragging,
            child: child,
          )
        : LongPressDraggable<StorageEntry>(
            data: entry,
            feedback: feedback,
            childWhenDragging: childWhenDragging,
            child: child,
          );
  }
}

/// Accepts entries dropped on a folder and moves them into it.
class FolderDropTarget extends StatelessWidget {
  const FolderDropTarget({
    super.key,
    required this.folder,
    required this.library,
    required this.builder,
  });

  final StoragePath folder;
  final LibraryController library;
  final Widget Function(BuildContext context, bool hovering) builder;

  @override
  Widget build(BuildContext context) => DragTarget<StorageEntry>(
    onWillAcceptWithDetails: (d) =>
        d.data.path != folder && library.canMove(d.data, folder),
    onAcceptWithDetails: (d) => runMove(context, library, d.data, folder),
    builder: (context, candidates, _) =>
        builder(context, candidates.isNotEmpty),
  );
}

/// A folder in the grid of the wide layout.
class FolderCard extends StatelessWidget {
  const FolderCard({
    super.key,
    required this.entry,
    required this.library,
    required this.draggable,
  });

  final StorageEntry entry;
  final LibraryController library;
  final bool draggable;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return EntryDraggable(
      entry: entry,
      enabled: draggable,
      child: FolderDropTarget(
        folder: entry.path,
        library: library,
        builder: (context, hovering) => InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => library.openFolder(entry.path),
          child: InkCard(
            padding: const EdgeInsets.fromLTRB(16, 14, 4, 14),
            borderColor: hovering ? t.accent : null,
            borderWidth: hovering ? 2 : 1,
            color: hovering ? t.tint(0.06) : null,
            child: Row(
              children: [
                const FolderIcon(),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      FutureBuilder<FolderCounts>(
                        future: library.countsOf(entry.path),
                        builder: (context, snap) => Text(
                          snap.hasData ? countsText(l10n, snap.data!) : ' ',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.3,
                            color: t.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                EntryMenu(entry: entry, library: library),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A folder in the list of the phone layout.
class FolderRow extends StatelessWidget {
  const FolderRow({
    super.key,
    required this.entry,
    required this.library,
    required this.last,
  });

  final StorageEntry entry;
  final LibraryController library;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return InkWell(
      onTap: () => library.openFolder(entry.path),
      onLongPress: () => showEntrySheet(context, library, entry),
      child: Container(
        height: 56,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          border: last ? null : Border(bottom: BorderSide(color: t.border)),
        ),
        child: Row(
          children: [
            const FolderIcon(size: 36),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  FutureBuilder<FolderCounts>(
                    future: library.countsOf(entry.path),
                    builder: (context, snap) => Text(
                      snap.hasData ? countsText(l10n, snap.data!) : ' ',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.3,
                        color: t.muted,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: t.subtle),
          ],
        ),
      ),
    );
  }
}

/// A note or PDF file: preview, name, pages and date.
class NoteCard extends StatelessWidget {
  const NoteCard({
    super.key,
    required this.entry,
    required this.library,
    required this.draggable,
  });

  final StorageEntry entry;
  final LibraryController library;
  final bool draggable;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final t = context.ink;
    final isPdf = entry.kind == EntryKind.pdf;
    final when = formatWhen(l10n, locale, entry.modified, library.now());

    Widget preview(NoteSummary? summary) => Stack(
      fit: StackFit.expand,
      children: [
        // The whole first page, not a crop: the page keeps its shape and
        // sits in the middle of the preview area.
        if (summary?.thumbnail != null)
          Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: t.paper,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: t.border),
                boxShadow: [
                  BoxShadow(
                    color: t.shadow,
                    blurRadius: 3,
                    offset: const Offset(0, 1),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(5),
                child: ColorFiltered(
                  colorFilter: invertPagesOf(context)
                      ? pageInversionFilter
                      : const ColorFilter.mode(
                          Color(0x00000000),
                          BlendMode.dst,
                        ),
                  child: Image.memory(
                    summary!.thumbnail!,
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.medium,
                    errorBuilder: (_, _, _) => _neutral(t),
                  ),
                ),
              ),
            ),
          )
        else
          DecoratedBox(
            decoration: BoxDecoration(
              color: t.paper,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: t.border),
            ),
            child: _neutral(t),
          ),
        if (isPdf)
          Positioned(
            top: 8,
            right: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: t.badge,
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Text(
                'PDF',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.44,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        if (entry.availability != EntryAvailability.here)
          Positioned(top: 8, left: 8, child: _AvailabilityBadge(entry: entry)),
        Positioned(
          left: 8,
          bottom: 8,
          child: EntryMenu(entry: entry, library: library, compact: true),
        ),
      ],
    );

    return EntryDraggable(
      entry: entry,
      enabled: draggable,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => openEntry(context, library, entry),
        onLongPress: draggable
            ? null
            : () => showEntrySheet(context, library, entry),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 190,
              child: isPdf
                  ? preview(null)
                  : FutureBuilder<NoteSummary?>(
                      future: library.summaryOf(entry),
                      builder: (context, snap) => preview(snap.data),
                    ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    displayName(entry),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  isPdf
                      ? Text(
                          l10n.pdfFileMeta(when),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            height: 1.3,
                            color: t.muted,
                          ),
                        )
                      : FutureBuilder<NoteSummary?>(
                          future: library.summaryOf(entry),
                          builder: (context, snap) => Text(
                            snap.hasData
                                ? l10n.noteMeta(
                                    l10n.pagesCount(snap.data!.pageCount),
                                    when,
                                  )
                                : l10n.whenOnly(when),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.3,
                              color: t.muted,
                            ),
                          ),
                        ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _neutral(InkTokens t) => ColoredBox(
    color: t.paper,
    child: Center(
      child: Icon(Icons.description_outlined, size: 36, color: t.borderStrong),
    ),
  );
}

/// The actions of an entry as a bottom sheet (long press on touch screens).
Future<void> showEntrySheet(
  BuildContext context,
  LibraryController library,
  StorageEntry entry,
) {
  final l10n = AppLocalizations.of(context);
  final t = context.ink;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: t.surface,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: Text(l10n.menuRename),
            onTap: () {
              Navigator.of(sheetContext).pop();
              renameEntry(context, library, entry);
            },
          ),
          ListTile(
            leading: const Icon(Icons.drive_file_move_outlined),
            title: Text(l10n.menuMove),
            onTap: () {
              Navigator.of(sheetContext).pop();
              moveEntry(context, library, entry);
            },
          ),
          if (entry.kind == EntryKind.note)
            ListTile(
              leading: const Icon(Icons.ios_share),
              title: Text(l10n.menuExport),
              onTap: () {
                Navigator.of(sheetContext).pop();
                exportEntry(context, library, entry);
              },
            ),
          if (entry.kind == EntryKind.note)
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: Text(l10n.menuExportPdf),
              onTap: () {
                Navigator.of(sheetContext).pop();
                exportEntryAsPdf(context, library, entry);
              },
            ),
          if (entry.availability == EntryAvailability.cloudOnly)
            ListTile(
              leading: const Icon(Icons.download_outlined),
              title: Text(l10n.menuDownload),
              onTap: () {
                Navigator.of(sheetContext).pop();
                downloadEntry(context, library, entry);
              },
            ),
          if (entry.availability == EntryAvailability.cachedCopy)
            ListTile(
              leading: const Icon(Icons.cloud_off_outlined),
              title: Text(l10n.menuRemoveDownload),
              onTap: () {
                Navigator.of(sheetContext).pop();
                removeDownload(context, library, entry);
              },
            ),
          ListTile(
            leading: Icon(Icons.delete_outline, color: t.danger),
            title: Text(l10n.menuDelete, style: TextStyle(color: t.danger)),
            onTap: () {
              Navigator.of(sheetContext).pop();
              deleteEntry(context, library, entry);
            },
          ),
        ],
      ),
    ),
  );
}

/// Tells whether a file is on this device (a check) or on the server only (a
/// cloud). Only the cache of a Nextcloud library has files of the second kind.
class _AvailabilityBadge extends StatelessWidget {
  const _AvailabilityBadge({required this.entry});

  final StorageEntry entry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final cached = entry.availability == EntryAvailability.cachedCopy;
    return Tooltip(
      message: cached ? l10n.availableOffline : l10n.notDownloaded,
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: t.surface,
          shape: BoxShape.circle,
          border: Border.all(color: t.border),
        ),
        child: Icon(
          cached ? Icons.offline_pin_outlined : Icons.cloud_outlined,
          size: 17,
          color: cached ? t.accent : t.muted,
        ),
      ),
    );
  }
}
