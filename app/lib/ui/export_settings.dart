// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../settings/app_settings.dart';
import 'settings_widgets.dart';

/// The "Export" section.
class ExportSection extends StatelessWidget {
  const ExportSection({super.key, required this.settings});

  final SettingsController settings;

  void _change(ExportSettings Function(ExportSettings) f) =>
      settings.update((s) => s.copyWith(export: f(s.export)));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final e = settings.value.export;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(
              title: l10n.exportSettingsTitle,
              intro: l10n.exportSettingsIntro,
            ),
            ChoiceRow<ExportFormat>(
              title: l10n.exportFormatLabel,
              description: l10n.exportFormatDesc,
              value: e.format,
              labels: const {
                ExportFormat.pdf: 'PDF',
                ExportFormat.png: 'PNG',
                ExportFormat.onf: '.onf',
              },
              onChanged: (v) => _change((c) => c.copyWith(format: v)),
            ),
            SwitchRow(
              title: l10n.exportIncludePaperLabel,
              description: l10n.exportIncludePaperDesc,
              value: e.includePaper,
              onChanged: (v) => _change((c) => c.copyWith(includePaper: v)),
            ),
          ],
        );
      },
    );
  }
}
