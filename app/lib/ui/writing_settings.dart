// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../settings/app_settings.dart';
import '../theme/ink_tokens.dart';
import 'common.dart';
import 'settings_widgets.dart';

/// Builds a section from the current settings. Sections only read and write
/// through the controller.
class _Section extends StatelessWidget {
  const _Section({required this.settings, required this.rows});

  final SettingsController settings;
  final List<Widget> Function(BuildContext, AppSettings) rows;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: settings,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows(context, settings.value),
    ),
  );
}

/// The "General" section: how the app starts and how it handles several open
/// notes.
class GeneralSection extends StatelessWidget {
  const GeneralSection({super.key, required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return _Section(
      settings: settings,
      rows: (context, s) => [
        SectionHeader(title: l10n.settingsGeneral, intro: l10n.generalIntro),
        SectionLabel(l10n.openNotesTitle),
        SwitchRow(
          title: l10n.restoreTabsLabel,
          description: l10n.restoreTabsDesc,
          value: s.restoreTabs,
          onChanged: (v) => settings.update((c) => c.copyWith(restoreTabs: v)),
        ),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: t.tint(0.12),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, size: 20, color: t.accent),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  l10n.sharedToolsNote,
                  style: TextStyle(fontSize: 14, height: 1.5, color: t.text),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The "New notes" section.
class NewNotesSection extends StatelessWidget {
  const NewNotesSection({super.key, required this.settings});

  final SettingsController settings;

  void _change(NewNoteDefaults Function(NewNoteDefaults) f) =>
      settings.update((s) => s.copyWith(newNotes: f(s.newNotes)));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _Section(
      settings: settings,
      rows: (context, s) => [
        SectionHeader(title: l10n.newNotesTitle, intro: l10n.newNotesIntro),
        ChoiceRow<DefaultPaper>(
          title: l10n.paperLabel,
          value: s.newNotes.paper,
          labels: {
            DefaultPaper.followsTheme: l10n.paperFollowsTheme,
            DefaultPaper.light: l10n.paperColorLight,
            DefaultPaper.dark: l10n.paperColorDark,
            DefaultPaper.blank: l10n.paperBlank,
            DefaultPaper.grid: l10n.paperGrid,
            DefaultPaper.lined: l10n.paperRuled,
            DefaultPaper.dotted: l10n.paperDots,
          },
          onChanged: (v) => _change((c) => c.copyWith(paper: v)),
        ),
        ChoiceRow<DefaultPageFormat>(
          title: l10n.sizeLabel,
          value: s.newNotes.format,
          labels: {
            DefaultPageFormat.a4: 'A4',
            DefaultPageFormat.a5: 'A5',
            DefaultPageFormat.letter: 'Letter',
          },
          onChanged: (v) => _change((c) => c.copyWith(format: v)),
        ),
        ChoiceRow<DefaultOrientation>(
          title: l10n.orientationLabel,
          value: s.newNotes.orientation,
          labels: {
            DefaultOrientation.portrait: l10n.portrait,
            DefaultOrientation.landscape: l10n.landscape,
          },
          onChanged: (v) => _change((c) => c.copyWith(orientation: v)),
        ),
      ],
    );
  }
}

/// The "Pen & input" section.
class InputSection extends StatelessWidget {
  const InputSection({super.key, required this.settings});

  final SettingsController settings;

  void _change(InputSettings Function(InputSettings) f) =>
      settings.update((s) => s.copyWith(input: f(s.input)));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _Section(
      settings: settings,
      rows: (context, s) => [
        SectionHeader(title: l10n.inputTitle, intro: l10n.inputIntro),
        SwitchRow(
          title: l10n.onlyPenDrawsLabel,
          description: l10n.onlyPenDrawsDesc,
          value: s.input.onlyPenDraws,
          onChanged: (v) => _change((c) => c.copyWith(onlyPenDraws: v)),
        ),
        SliderRow(
          title: l10n.smoothingLabel,
          description: l10n.smoothingDesc,
          value: s.input.smoothing.toDouble(),
          min: InputSettings.smoothingRange.min.toDouble(),
          max: InputSettings.smoothingRange.max.toDouble(),
          divisions:
              InputSettings.smoothingRange.max -
              InputSettings.smoothingRange.min,
          format: (v) => v.round().toString(),
          onChanged: (v) => _change((c) => c.copyWith(smoothing: v.round())),
        ),
      ],
    );
  }
}

/// The "Gestures" section.
class GesturesSection extends StatelessWidget {
  const GesturesSection({super.key, required this.settings});

  final SettingsController settings;

  void _change(GestureSettings Function(GestureSettings) f) =>
      settings.update((s) => s.copyWith(gestures: f(s.gestures)));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _Section(
      settings: settings,
      rows: (context, s) => [
        SectionHeader(title: l10n.gesturesTitle, intro: l10n.gesturesIntro),
        SliderRow(
          title: l10n.zoomMinLabel,
          description: l10n.zoomMinDesc,
          value: s.gestures.zoomMin,
          min: GestureSettings.zoomMinRange.min,
          max: GestureSettings.zoomMinRange.max,
          divisions: 18,
          format: (v) => '${v.toStringAsFixed(2)}x',
          onChanged: (v) => _change((c) => c.copyWith(zoomMin: _round(v, 2))),
        ),
        SliderRow(
          title: l10n.zoomMaxLabel,
          description: l10n.zoomMaxDesc,
          value: s.gestures.zoomMax,
          min: GestureSettings.zoomMaxRange.min,
          max: GestureSettings.zoomMaxRange.max,
          divisions: 28,
          format: (v) => '${v.toStringAsFixed(1)}x',
          onChanged: (v) => _change((c) => c.copyWith(zoomMax: _round(v, 1))),
        ),
      ],
    );
  }
}

/// A slider value without float noise, so the saved file stays readable.
double _round(double v, int digits) => double.parse(v.toStringAsFixed(digits));

/// The "Editor" section.
class EditorSection extends StatelessWidget {
  const EditorSection({super.key, required this.settings});

  final SettingsController settings;

  void _change(EditorSettings Function(EditorSettings) f) =>
      settings.update((s) => s.copyWith(editor: f(s.editor)));

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return _Section(
      settings: settings,
      rows: (context, s) => [
        SectionHeader(title: l10n.editorTitle, intro: l10n.editorIntro),
        SliderRow(
          title: l10n.autosaveLabel,
          description: l10n.autosaveDesc,
          value: s.editor.autosaveSeconds.toDouble(),
          min: EditorSettings.autosaveRange.min.toDouble(),
          max: EditorSettings.autosaveRange.max.toDouble(),
          divisions:
              EditorSettings.autosaveRange.max -
              EditorSettings.autosaveRange.min,
          format: (v) => '${v.round()} s',
          onChanged: (v) =>
              _change((c) => c.copyWith(autosaveSeconds: v.round())),
        ),
        SwitchRow(
          title: l10n.rememberToolLabel,
          description: l10n.rememberToolDesc,
          value: s.editor.rememberTool,
          onChanged: (v) => _change((c) => c.copyWith(rememberTool: v)),
        ),
      ],
    );
  }
}
