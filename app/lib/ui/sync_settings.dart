// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../settings/app_settings.dart';
import 'settings_widgets.dart';

/// The "Sync" section. The settings are saved; what they do is not written
/// yet (see docs/settings.md, section "Stubs").
class SyncSection extends StatelessWidget {
  const SyncSection({super.key, required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final sync = settings.value.sync;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(title: l10n.syncTitle, intro: l10n.syncIntro),
            ChoiceRow<SyncMode>(
              title: l10n.syncModeLabel,
              value: sync.mode,
              labels: {
                SyncMode.automatic: l10n.syncAutomatic,
                SyncMode.manual: l10n.syncManual,
              },
              onChanged: (v) => settings.update(
                (s) => s.copyWith(sync: s.sync.copyWith(mode: v)),
              ),
            ),
            ChoiceRow<ConflictBehavior>(
              title: l10n.conflictLabel,
              description: l10n.conflictHelp,
              value: sync.conflict,
              labels: {
                ConflictBehavior.keepBoth: l10n.conflictKeepBoth,
                ConflictBehavior.newerWins: l10n.conflictNewerWins,
              },
              onChanged: (v) => settings.update(
                (s) => s.copyWith(sync: s.sync.copyWith(conflict: v)),
              ),
            ),
          ],
        );
      },
    );
  }
}
