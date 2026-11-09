// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/ink_tokens.dart';
import '../ui/ink_icon.dart';
import 'tab_status.dart';
import 'workspace_controller.dart';

/// Opens the list of open notes as a sheet from the bottom (phones).
Future<void> showTabSwitcher(
  BuildContext context,
  WorkspaceController workspace,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: false,
  backgroundColor: context.ink.surface,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
  ),
  builder: (_) => TabSwitcherSheet(controller: workspace),
);

/// The "Open notes" sheet: the library, then every open note with its folder,
/// its page and its state, and a button to close it.
class TabSwitcherSheet extends StatelessWidget {
  const TabSwitcherSheet({super.key, required this.controller});

  final WorkspaceController controller;

  String _folderOf(NoteTab tab) {
    final parent = tab.path.parent;
    if (parent == null || parent.isRoot) return '';
    return parent.segments.join(' › ');
  }

  String _subtitle(AppLocalizations l10n, NoteTab tab) {
    final folder = _folderOf(tab);
    final status = switch (markOf(tab)) {
      TabMark.unsaved ||
      TabMark.saving ||
      TabMark.failed => l10n.tabNotSavedYet,
      TabMark.readOnly => l10n.tabReadOnly,
      TabMark.missing => l10n.tabMovedOrDeleted,
      TabMark.none =>
        tab.pageCount > 0 ? l10n.tabPageOf(tab.page, tab.pageCount) : '',
    };
    return [folder, status].where((e) => e.isNotEmpty).join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return Semantics(
      scopesRoute: true,
      explicitChildNodes: true,
      label: l10n.openNotesTitle,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            final tabs = controller.tabs;
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 5,
                      decoration: BoxDecoration(
                        color: t.borderStrong,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                  SizedBox(
                    height: 44,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            l10n.openNotesTitle,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                        TextButton(
                          key: const Key('tabs-close-all'),
                          onPressed: tabs.isEmpty
                              ? null
                              : () async {
                                  final done = await controller.closeAll();
                                  if (done && context.mounted) {
                                    Navigator.of(context).pop();
                                  }
                                },
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 44),
                            foregroundColor: t.accent,
                            textStyle: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          child: Text(l10n.tabsCloseAllButton),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  _LibraryRow(
                    controller: controller,
                    selected: controller.active == null,
                  ),
                  const SizedBox(height: 6),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final tab in tabs)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: _NoteRow(
                              tab: tab,
                              selected: identical(controller.active, tab),
                              subtitle: _subtitle(l10n, tab),
                              onTap: () async {
                                final done = await controller.activate(tab);
                                if (done && context.mounted) {
                                  Navigator.of(context).pop();
                                }
                              },
                              onClose: () => unawaited(controller.close(tab)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({required this.controller, required this.selected});

  final WorkspaceController controller;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final location = controller.libraryLocation?.call() ?? '';
    return InkWell(
      key: const Key('tab-row-library'),
      borderRadius: BorderRadius.circular(14),
      onTap: () async {
        final done = await controller.activate(null);
        if (done && context.mounted) Navigator.of(context).pop();
      },
      child: Container(
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          border: Border.all(color: t.border),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: t.tint(0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.folder_outlined, size: 20, color: t.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.tabLibrary,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (location.isNotEmpty)
                    Text(
                      location,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 13, color: t.muted),
                    ),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check, size: 20, color: t.accent)
            else
              InkIcon(InkIcons.chevronRight, size: 20, color: t.subtle),
          ],
        ),
      ),
    );
  }
}

class _NoteRow extends StatelessWidget {
  const _NoteRow({
    required this.tab,
    required this.selected,
    required this.subtitle,
    required this.onTap,
    required this.onClose,
  });

  final NoteTab tab;
  final bool selected;
  final String subtitle;
  final VoidCallback onTap;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return ListenableBuilder(
      listenable: tab,
      builder: (context, _) {
        final mark = markOf(tab);
        return Material(
          color: selected ? t.tint(0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            key: Key('tab-row-${tab.id}'),
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: 68),
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 52,
                    decoration: BoxDecoration(
                      color: t.surface,
                      border: Border.all(color: t.border),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(
                      mark == TabMark.readOnly
                          ? Icons.lock_outline
                          : Icons.edit_outlined,
                      size: 18,
                      color: t.muted,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                tab.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: mark == TabMark.missing
                                      ? t.subtle
                                      : t.text,
                                  decoration: mark == TabMark.missing
                                      ? TextDecoration.lineThrough
                                      : null,
                                ),
                              ),
                            ),
                            if (mark == TabMark.unsaved ||
                                mark == TabMark.saving ||
                                mark == TabMark.failed) ...[
                              const SizedBox(width: 8),
                              TabMarkIcon(mark: mark),
                            ],
                          ],
                        ),
                        if (subtitle.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, color: t.muted),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (selected) Icon(Icons.check, size: 20, color: t.accent),
                  Semantics(
                    button: true,
                    label: '${l10n.tabClose}: ${tab.title}',
                    excludeSemantics: true,
                    child: InkResponse(
                      key: Key('tab-row-close-${tab.id}'),
                      radius: 22,
                      onTap: onClose,
                      child: SizedBox.square(
                        dimension: 44,
                        child: Center(
                          child: InkIcon(
                            InkIcons.close,
                            size: 20,
                            color: t.muted,
                          ),
                        ),
                      ),
                    ),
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
