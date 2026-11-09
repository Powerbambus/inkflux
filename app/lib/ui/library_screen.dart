// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../l10n/app_localizations.dart';
import '../library/library_controller.dart';
import '../theme/ink_tokens.dart';
import 'app_logo.dart';
import '../nextcloud/sync_controller.dart';
import 'common.dart';
import 'errors.dart';
import 'exchange_actions.dart';
import 'library_actions.dart';
import 'library_cards.dart';
import 'sync_button.dart';

/// The library: folders and notes of the storage. A sidebar layout on wide
/// screens (tablet, desktop), a single column with a bottom bar on phones.
class LibraryScreen extends StatelessWidget {
  const LibraryScreen({
    super.key,
    required this.library,
    required this.onOpenSettings,
    required this.storageLabel,
    this.sync,
  });

  final LibraryController library;
  final VoidCallback onOpenSettings;

  /// Shown at the bottom of the sidebar: where the notes are.
  final String storageLabel;

  /// The sync of a Nextcloud library; null for a local folder.
  final SyncController? sync;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => ListenableBuilder(
      listenable: library,
      builder: (context, _) => constraints.maxWidth >= wideLayoutBreakpoint
          ? _WideLibrary(
              library: library,
              onOpenSettings: onOpenSettings,
              storageLabel: storageLabel,
              sync: sync,
            )
          : _PhoneLibrary(
              library: library,
              onOpenSettings: onOpenSettings,
              sync: sync,
            ),
    ),
  );
}

// --- shared pieces ----------------------------------------------------------

String _title(AppLocalizations l10n, StoragePath folder) =>
    folder.isRoot ? l10n.storageDevice : folder.name;

/// The sort menu, drawn like the other outlined buttons of the app.
class _SortChip extends StatefulWidget {
  const _SortChip({required this.library, this.compact = false});

  final LibraryController library;

  /// A lower button, for the narrow layout where it stands alone.
  final bool compact;

  @override
  State<_SortChip> createState() => _SortChipState();
}

class _SortChipState extends State<_SortChip> {
  final _menu = GlobalKey<PopupMenuButtonState<SortMode>>();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final library = widget.library;
    final label = library.sort == SortMode.modified
        ? l10n.sortModified
        : l10n.sortName;
    return PopupMenuButton<SortMode>(
      key: _menu,
      tooltip: label,
      padding: EdgeInsets.zero,
      onSelected: library.setSort,
      itemBuilder: (context) => [
        PopupMenuItem(value: SortMode.modified, child: Text(l10n.sortModified)),
        PopupMenuItem(value: SortMode.name, child: Text(l10n.sortName)),
      ],
      child: OutlinedButton.icon(
        onPressed: () => _menu.currentState?.showButtonMenu(),
        style: widget.compact
            ? OutlinedButton.styleFrom(
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                textStyle: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              )
            : null,
        icon: const Icon(Icons.swap_vert, size: 20),
        label: Text(label),
      ),
    );
  }
}

/// Loading, error and empty states of the content area.
Widget? _stateOrNull(BuildContext context, LibraryController library) {
  final l10n = AppLocalizations.of(context);
  final t = context.ink;
  if (library.loading) {
    return Center(
      child: Text(l10n.loadingFolder, style: TextStyle(color: t.muted)),
    );
  }
  final error = library.error;
  if (error != null) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 40, color: t.danger),
            const SizedBox(height: 12),
            Text(
              l10n.folderLoadFailed,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              storageErrorMessage(l10n, error),
              textAlign: TextAlign.center,
              style: TextStyle(color: t.muted),
            ),
            const SizedBox(height: 16),
            FilledButton(onPressed: library.refresh, child: Text(l10n.retry)),
          ],
        ),
      ),
    );
  }
  if (library.folders.isEmpty && library.files.isEmpty) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.folder_open_outlined, size: 44, color: t.borderStrong),
            const SizedBox(height: 12),
            Text(
              l10n.libraryEmptyTitle,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.libraryEmptyBody,
              textAlign: TextAlign.center,
              style: TextStyle(color: t.muted),
            ),
          ],
        ),
      ),
    );
  }
  return null;
}

// --- wide layout --------------------------------------------------------------

class _WideLibrary extends StatelessWidget {
  const _WideLibrary({
    required this.library,
    required this.onOpenSettings,
    required this.storageLabel,
    this.sync,
  });

  final LibraryController library;
  final VoidCallback onOpenSettings;
  final String storageLabel;
  final SyncController? sync;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final folder = library.folder;
    final crumbs = <(String, StoragePath)>[
      (l10n.storageDevice, StoragePath.root),
      for (var i = 1; i < folder.segments.length; i++)
        (
          folder.segments[i - 1],
          StoragePath.parse(folder.segments.take(i).join('/')),
        ),
    ];
    final state = _stateOrNull(context, library);
    final insets = MediaQuery.paddingOf(context);
    return Scaffold(
      backgroundColor: t.background,
      body: Row(
        children: [
          SizedBox(
            width: 280,
            child: _Sidebar(
              library: library,
              onOpenSettings: onOpenSettings,
              storageLabel: storageLabel,
              sync: sync,
            ),
          ),
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                32,
                24 + insets.top,
                32 + insets.right,
                24 + insets.bottom,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!folder.isRoot)
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                children: [
                                  for (final (name, path) in crumbs) ...[
                                    InkWell(
                                      onTap: () => library.openFolder(path),
                                      child: Text(
                                        name,
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: t.muted,
                                        ),
                                      ),
                                    ),
                                    Text('›', style: TextStyle(color: t.muted)),
                                  ],
                                ],
                              ),
                            const SizedBox(height: 6),
                            Text(
                              _title(l10n, folder),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.56,
                                color: t.text,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Flexible(
                        flex: 2,
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _SortChip(library: library),
                            OutlinedButton.icon(
                              onPressed: () => importFlow(context, library),
                              icon: const Icon(
                                Icons.file_download_outlined,
                                size: 20,
                              ),
                              label: Text(l10n.importNote),
                            ),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  createFolderFlow(context, library),
                              icon: const Icon(
                                Icons.create_new_folder_outlined,
                                size: 20,
                              ),
                              label: Text(l10n.libraryNewFolder),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Expanded(child: state ?? _WideContent(library: library)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WideContent extends StatelessWidget {
  const _WideContent({required this.library});

  final LibraryController library;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final folders = library.folders;
    final files = library.files;
    return CustomScrollView(
      slivers: [
        if (folders.isNotEmpty) ...[
          SliverToBoxAdapter(child: SectionLabel(l10n.sectionFolders)),
          const SliverToBoxAdapter(child: SizedBox(height: 10)),
          SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 300,
              mainAxisExtent: 70,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
            ),
            itemCount: folders.length,
            itemBuilder: (context, i) => FolderCard(
              key: ValueKey(folders[i].path),
              entry: folders[i],
              library: library,
              draggable: true,
            ),
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 20)),
        ],
        if (files.isNotEmpty) ...[
          SliverToBoxAdapter(child: SectionLabel(l10n.sectionNotes)),
          const SliverToBoxAdapter(child: SizedBox(height: 10)),
          SliverGrid.builder(
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 200,
              mainAxisExtent: 260,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
            ),
            itemCount: files.length,
            itemBuilder: (context, i) => NoteCard(
              key: ValueKey(files[i].path),
              entry: files[i],
              library: library,
              draggable: true,
            ),
          ),
        ],
        SliverFillRemaining(
          hasScrollBody: false,
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Row(
                children: [
                  Icon(Icons.info_outline, size: 16, color: t.muted),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.dragHint,
                      style: TextStyle(fontSize: 13, color: t.muted),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Sidebar extends StatefulWidget {
  const _Sidebar({
    required this.library,
    required this.onOpenSettings,
    required this.storageLabel,
    this.sync,
  });

  final LibraryController library;
  final VoidCallback onOpenSettings;
  final String storageLabel;
  final SyncController? sync;

  @override
  State<_Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<_Sidebar> {
  final _expanded = <StoragePath>{};
  StoragePath? _shown;

  @override
  void didUpdateWidget(_Sidebar old) {
    super.didUpdateWidget(old);
    _expandToCurrent();
  }

  @override
  void initState() {
    super.initState();
    _expandToCurrent();
  }

  /// When the current folder changes, the tree opens the way to it and the
  /// folder itself. Later the user can collapse any of them again.
  void _expandToCurrent() {
    final folder = widget.library.folder;
    if (folder == _shown) return;
    _shown = folder;
    var p = folder.isRoot ? null : folder;
    while (p != null && !p.isRoot) {
      _expanded.add(p);
      p = p.parent;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final library = widget.library;
    final insets = MediaQuery.paddingOf(context);
    return Container(
      padding: EdgeInsets.fromLTRB(
        14 + insets.left,
        20 + insets.top,
        14,
        insets.bottom,
      ),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(right: BorderSide(color: t.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                const AppLogo(size: 28),
                const SizedBox(width: 10),
                Text(
                  l10n.appName,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.2,
                    color: t.text,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: () => createNoteFlow(context, library),
            icon: const Icon(Icons.add, size: 20),
            label: Text(l10n.libraryNewNote),
          ),
          const SizedBox(height: 14),
          FolderDropTarget(
            folder: StoragePath.root,
            library: library,
            builder: (context, hovering) => InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => library.openFolder(StoragePath.root),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: hovering
                      ? t.tint(0.12)
                      : (library.folder.isRoot ? t.tint(0.12) : null),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SectionLabel(l10n.storageDevice),
              ),
            ),
          ),
          const SizedBox(height: 2),
          Expanded(
            child: SingleChildScrollView(
              child: _TreeLevel(
                library: library,
                folder: StoragePath.root,
                depth: 0,
                expanded: _expanded,
                onToggle: (p) => setState(() {
                  _expanded.contains(p)
                      ? _expanded.remove(p)
                      : _expanded.add(p);
                }),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(8, 8, 4, 8),
            decoration: BoxDecoration(
              border: Border(top: BorderSide(color: t.border)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.storageLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, color: t.muted),
                  ),
                ),
                if (widget.sync != null)
                  SyncButton(sync: widget.sync!, color: t.textSecondary),
                IconButton(
                  tooltip: l10n.librarySettingsTab,
                  onPressed: widget.onOpenSettings,
                  icon: const Icon(Icons.settings_outlined),
                  color: t.textSecondary,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TreeLevel extends StatelessWidget {
  const _TreeLevel({
    required this.library,
    required this.folder,
    required this.depth,
    required this.expanded,
    required this.onToggle,
  });

  final LibraryController library;
  final StoragePath folder;
  final int depth;
  final Set<StoragePath> expanded;
  final ValueChanged<StoragePath> onToggle;

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    return FutureBuilder<List<StorageEntry>>(
      // The controller notifies on every change, which rebuilds this and
      // asks its cache again.
      future: library.subfolders(folder),
      builder: (context, snap) {
        final folders = snap.data ?? const <StorageEntry>[];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final f in folders) ...[
              FolderDropTarget(
                folder: f.path,
                library: library,
                builder: (context, hovering) {
                  final selected = library.folder == f.path;
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => library.openFolder(f.path),
                    child: Container(
                      height: 38,
                      padding: EdgeInsets.fromLTRB(12 + 18.0 * depth, 0, 10, 0),
                      decoration: BoxDecoration(
                        color: selected || hovering ? t.tint(0.12) : null,
                        borderRadius: BorderRadius.circular(10),
                        border: hovering ? Border.all(color: t.accent) : null,
                      ),
                      child: Row(
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => onToggle(f.path),
                            child: Padding(
                              padding: const EdgeInsets.all(2),
                              child: Transform.rotate(
                                angle: expanded.contains(f.path) ? 1.5708 : 0,
                                child: Icon(
                                  Icons.chevron_right,
                                  size: 16,
                                  color: t.subtle,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(Icons.folder_outlined, size: 18, color: t.muted),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              f.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                color: selected ? t.accent : t.textSecondary,
                              ),
                            ),
                          ),
                          FutureBuilder<FolderCounts>(
                            future: library.countsOf(f.path),
                            builder: (context, c) => Text(
                              c.hasData && c.data!.notes > 0
                                  ? '${c.data!.notes}'
                                  : '',
                              style: TextStyle(fontSize: 12, color: t.subtle),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              if (expanded.contains(f.path))
                _TreeLevel(
                  library: library,
                  folder: f.path,
                  depth: depth + 1,
                  expanded: expanded,
                  onToggle: onToggle,
                ),
            ],
          ],
        );
      },
    );
  }
}

// --- phone layout ---------------------------------------------------------------

class _PhoneLibrary extends StatelessWidget {
  const _PhoneLibrary({
    required this.library,
    required this.onOpenSettings,
    this.sync,
  });

  final LibraryController library;
  final VoidCallback onOpenSettings;
  final SyncController? sync;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final folder = library.folder;
    final parent = folder.parent;
    final state = _stateOrNull(context, library);
    final folders = library.folders;
    final files = library.files;
    final crumbs = folder.isRoot
        ? ''
        : [
            l10n.storageDevice,
            ...folder.segments.take(folder.segments.length - 1),
          ].join(' › ');
    return PopScope(
      canPop: folder.isRoot,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && parent != null) library.openFolder(parent);
      },
      child: Scaffold(
        backgroundColor: t.background,
        body: SafeArea(
          bottom: false,
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: 44,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              if (parent != null)
                                TextButton.icon(
                                  onPressed: () => library.openFolder(parent),
                                  icon: const Icon(
                                    Icons.chevron_left,
                                    size: 20,
                                  ),
                                  label: Text(
                                    parent.isRoot
                                        ? l10n.storageDevice
                                        : parent.name,
                                  ),
                                )
                              else
                                const SizedBox.shrink(),
                              Row(
                                children: [
                                  IconButton(
                                    tooltip: l10n.importNote,
                                    onPressed: () =>
                                        importFlow(context, library),
                                    icon: const Icon(
                                      Icons.file_download_outlined,
                                    ),
                                    color: t.text,
                                  ),
                                  if (sync != null)
                                    SyncButton(sync: sync!, color: t.text),
                                  IconButton(
                                    tooltip: l10n.librarySettingsTab,
                                    onPressed: onOpenSettings,
                                    icon: const Icon(Icons.settings_outlined),
                                    color: t.text,
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        if (crumbs.isNotEmpty)
                          Text(
                            crumbs,
                            style: TextStyle(fontSize: 13, color: t.muted),
                          ),
                        const SizedBox(height: 2),
                        Text(
                          _title(l10n, folder),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.56,
                            color: t.text,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            _SortChip(library: library, compact: true),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child:
                        state ??
                        RefreshIndicator(
                          onRefresh: library.refresh,
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 180),
                            children: [
                              if (folders.isNotEmpty)
                                InkCard(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(13),
                                    child: Column(
                                      children: [
                                        for (var i = 0; i < folders.length; i++)
                                          FolderRow(
                                            key: ValueKey(folders[i].path),
                                            entry: folders[i],
                                            library: library,
                                            last: i == folders.length - 1,
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (folders.isNotEmpty && files.isNotEmpty)
                                const SizedBox(height: 16),
                              if (files.isNotEmpty)
                                GridView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  gridDelegate:
                                      const SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: 2,
                                        mainAxisExtent: 260,
                                        mainAxisSpacing: 16,
                                        crossAxisSpacing: 14,
                                      ),
                                  itemCount: files.length,
                                  itemBuilder: (context, i) => NoteCard(
                                    key: ValueKey(files[i].path),
                                    entry: files[i],
                                    library: library,
                                    draggable: false,
                                  ),
                                ),
                            ],
                          ),
                        ),
                  ),
                ],
              ),
              Positioned(
                right: 20,
                bottom: 96,
                child: Semantics(
                  button: true,
                  label: l10n.libraryNewNote,
                  child: GestureDetector(
                    onTap: () => createNoteFlow(context, library),
                    child: Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: t.accent,
                        borderRadius: BorderRadius.circular(20),
                        boxShadow: [
                          BoxShadow(
                            color: t.text.withValues(alpha: 0.25),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Icon(Icons.add, size: 26, color: t.onAccent),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _BottomBar(onOpenSettings: onOpenSettings),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.onOpenSettings});

  final VoidCallback onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    Widget item(
      IconData icon,
      String label,
      bool selected,
      VoidCallback? onTap,
    ) {
      final color = selected ? t.accent : t.muted;
      return Expanded(
        child: InkWell(
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 24, color: color),
              const SizedBox(height: 3),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      height: 80,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(top: BorderSide(color: t.border)),
      ),
      child: Row(
        children: [
          item(Icons.folder_outlined, l10n.libraryFoldersTab, true, null),
          item(
            Icons.settings_outlined,
            l10n.librarySettingsTab,
            false,
            onOpenSettings,
          ),
        ],
      ),
    );
  }
}
