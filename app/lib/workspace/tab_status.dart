// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../editor/editor_session.dart';
import '../l10n/app_localizations.dart';
import '../theme/ink_tokens.dart';
import 'workspace_controller.dart';

/// What the save state of a tab looks like next to its title.
enum TabMark { none, unsaved, saving, failed, readOnly, missing }

TabMark markOf(NoteTab tab) {
  if (tab.problem != TabProblem.none) return TabMark.missing;
  switch (tab.saveState) {
    case SaveState.unsaved:
      return TabMark.unsaved;
    case SaveState.saving:
      return TabMark.saving;
    case SaveState.failed:
    case SaveState.conflict:
      return TabMark.failed;
    case SaveState.saved:
    case null:
      break;
  }
  return tab.kind == NoteTabKind.viewer && tab.problem == TabProblem.none
      ? TabMark.readOnly
      : TabMark.none;
}

/// The small mark that shows the state of a tab: a dot for unsaved changes, a
/// spinner while saving, an icon for a failed save, a lock for read-only and
/// a warning for a file that is gone.
class TabMarkIcon extends StatelessWidget {
  const TabMarkIcon({super.key, required this.mark});

  final TabMark mark;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    switch (mark) {
      case TabMark.none:
        return const SizedBox.shrink();
      case TabMark.unsaved:
        return Tooltip(
          message: l10n.saveStateUnsaved,
          child: Container(
            key: const Key('tab-mark-unsaved'),
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: t.accent, shape: BoxShape.circle),
          ),
        );
      case TabMark.saving:
        return Tooltip(
          message: l10n.saveStateSaving,
          child: SizedBox.square(
            key: const Key('tab-mark-saving'),
            dimension: 12,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: t.accent,
              backgroundColor: t.tint(0.25, t.surface),
            ),
          ),
        );
      case TabMark.failed:
        return Tooltip(
          message: l10n.tabFailedTip,
          child: Icon(
            Icons.error_outline,
            key: const Key('tab-mark-failed'),
            size: 16,
            color: t.danger,
          ),
        );
      case TabMark.readOnly:
        return Tooltip(
          message: l10n.tabReadOnly,
          child: Icon(
            Icons.lock_outline,
            key: const Key('tab-mark-readonly'),
            size: 16,
            color: t.muted,
          ),
        );
      case TabMark.missing:
        return Tooltip(
          message: l10n.tabMovedOrDeleted,
          child: const Icon(
            Icons.warning_amber_rounded,
            key: Key('tab-mark-missing'),
            size: 16,
            color: Color(0xFFB7791F),
          ),
        );
    }
  }
}
