// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../settings/app_settings.dart';
import 'settings_widgets.dart';

/// The "Appearance" section. Only reads and writes through the controller.
class AppearanceSection extends StatelessWidget {
  const AppearanceSection({super.key, required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final a = settings.value.appearance;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(
              title: l10n.appearanceTitle,
              intro: l10n.appearanceIntro,
            ),
            ChoiceRow<ThemePreference>(
              title: l10n.themeLabel,
              description: l10n.themeHelp,
              value: a.theme,
              labels: {
                ThemePreference.system: l10n.themeSystem,
                ThemePreference.light: l10n.themeLight,
                ThemePreference.dark: l10n.themeDark,
              },
              onChanged: (v) => settings.update(
                (s) => s.copyWith(appearance: s.appearance.copyWith(theme: v)),
              ),
            ),
            SwitchRow(
              title: l10n.invertPagesLabel,
              description: l10n.invertPagesHelp,
              value: a.invertPagesInDarkMode,
              onChanged: (v) => settings.update(
                (s) => s.copyWith(
                  appearance: s.appearance.copyWith(invertPagesInDarkMode: v),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
