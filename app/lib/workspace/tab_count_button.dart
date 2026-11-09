// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/ink_tokens.dart';
import 'tab_switcher_sheet.dart';
import 'workspace_scope.dart';

/// The button of a phone's top bar that shows how many notes are open and
/// opens the list of them. Nothing is built without a workspace.
class TabCountButton extends StatelessWidget {
  const TabCountButton({super.key});

  @override
  Widget build(BuildContext context) {
    final workspace = WorkspaceScope.watch(context);
    if (workspace == null || workspace.tabs.isEmpty) {
      return const SizedBox.shrink();
    }
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    final count = workspace.tabs.length;
    return Semantics(
      button: true,
      label: l10n.tabsCountLabel(count),
      excludeSemantics: true,
      child: InkResponse(
        key: const Key('tab-count-button'),
        radius: 22,
        onTap: () => showTabSwitcher(context, workspace),
        child: SizedBox.square(
          dimension: 44,
          child: Center(
            child: Container(
              constraints: const BoxConstraints(minWidth: 24),
              height: 24,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border.all(color: t.text, width: 1.8),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                  color: t.text,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  height: 1,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
