// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';
import 'package:inkflux_storage/inkflux_storage.dart';

import '../l10n/app_localizations.dart';
import '../settings/app_settings.dart';
import '../settings/folder_service.dart';
import '../settings/sync_interfaces.dart';
import '../theme/ink_tokens.dart';
import 'about_screen.dart';
import 'appearance_settings.dart';
import 'common.dart';
import 'export_settings.dart';
import 'nextcloud_settings.dart';
import 'onboarding_screen.dart';
import 'settings_widgets.dart';
import 'sync_settings.dart';
import 'writing_settings.dart';

enum SettingsSection {
  general,
  storage,
  sync,
  appearance,
  newNotes,
  input,
  gestures,
  editor,
  export,
  about,
}

/// Settings: where the notes are, folder options, and About. A sidebar on
/// wide screens, a list on phones.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.storage,
    required this.folderPath,
    required this.folders,
    required this.onChangeFolder,
    this.services = const StorageServices(),
  });

  final SettingsController settings;
  final NoteStorage storage;
  final String folderPath;
  final FolderService folders;

  /// The services behind Nextcloud, cache and the storage switch (stubs by
  /// default).
  final StorageServices services;

  /// Starts the change of the notes folder (the app decides what happens).
  final VoidCallback onChangeFolder;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  SettingsSection _section = SettingsSection.storage;

  Widget _content(SettingsSection s) => switch (s) {
    SettingsSection.general => GeneralSection(settings: widget.settings),
    SettingsSection.storage => StorageSettings(
      settings: widget.settings,
      storage: widget.storage,
      folderPath: widget.folderPath,
      folders: widget.folders,
      onChangeFolder: widget.onChangeFolder,
      services: widget.services,
    ),
    SettingsSection.sync => SyncSection(settings: widget.settings),
    SettingsSection.appearance => AppearanceSection(settings: widget.settings),
    SettingsSection.newNotes => NewNotesSection(settings: widget.settings),
    SettingsSection.input => InputSection(settings: widget.settings),
    SettingsSection.gestures => GesturesSection(settings: widget.settings),
    SettingsSection.editor => EditorSection(settings: widget.settings),
    SettingsSection.export => ExportSection(settings: widget.settings),
    SettingsSection.about => const AboutContent(),
  };

  String _label(AppLocalizations l10n, SettingsSection s) => switch (s) {
    SettingsSection.general => l10n.settingsGeneral,
    SettingsSection.storage => l10n.settingsStorageSync,
    SettingsSection.sync => l10n.settingsSync,
    SettingsSection.appearance => l10n.settingsAppearance,
    SettingsSection.newNotes => l10n.settingsNewNotes,
    SettingsSection.input => l10n.settingsInput,
    SettingsSection.gestures => l10n.settingsGestures,
    SettingsSection.editor => l10n.settingsEditor,
    SettingsSection.export => l10n.settingsExport,
    SettingsSection.about => l10n.settingsAbout,
  };

  IconData _icon(SettingsSection s) => switch (s) {
    SettingsSection.general => Icons.tune,
    SettingsSection.storage => Icons.cloud_sync_outlined,
    SettingsSection.sync => Icons.sync,
    SettingsSection.appearance => Icons.palette_outlined,
    SettingsSection.newNotes => Icons.note_add_outlined,
    SettingsSection.input => Icons.draw_outlined,
    SettingsSection.gestures => Icons.pinch_outlined,
    SettingsSection.editor => Icons.edit_note_outlined,
    SettingsSection.export => Icons.ios_share_outlined,
    SettingsSection.about => Icons.info_outline,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < wideLayoutBreakpoint) {
          return Scaffold(
            appBar: AppBar(title: Text(l10n.settingsTitle)),
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Material(
                  color: t.surface,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: t.border),
                  ),
                  child: Column(
                    children: [
                      for (final s in SettingsSection.values)
                        ListTile(
                          leading: Icon(_icon(s), color: t.accent),
                          title: Text(_label(l10n, s)),
                          trailing: Icon(Icons.chevron_right, color: t.subtle),
                          onTap: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => Scaffold(
                                appBar: AppBar(title: Text(_label(l10n, s))),
                                body: SingleChildScrollView(
                                  padding: const EdgeInsets.all(20),
                                  child: _content(s),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }
        return Scaffold(
          backgroundColor: t.background,
          body: Row(
            children: [
              Container(
                width: 280,
                padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
                decoration: BoxDecoration(
                  color: t.surface,
                  border: Border(right: BorderSide(color: t.border)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    InkWell(
                      onTap: () => Navigator.of(context).pop(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.arrow_back, size: 22),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                l10n.settingsTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final s in SettingsSection.values)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => setState(() => _section = s),
                          child: Container(
                            height: 44,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: _section == s ? t.tint(0.12) : null,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _icon(s),
                                  size: 20,
                                  color: _section == s
                                      ? t.accent
                                      : t.textSecondary,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    _label(l10n, s),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: _section == s
                                          ? FontWeight.w600
                                          : FontWeight.w500,
                                      color: _section == s
                                          ? t.accent
                                          : t.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 56,
                    vertical: 40,
                  ),
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 760),
                      child: _content(_section),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The "Storage & sync" section for the local mode.
class StorageSettings extends StatelessWidget {
  const StorageSettings({
    super.key,
    required this.settings,
    required this.storage,
    required this.folderPath,
    required this.folders,
    required this.onChangeFolder,
    this.services = const StorageServices(),
  });

  final SettingsController settings;
  final NoteStorage storage;
  final String folderPath;
  final FolderService folders;
  final VoidCallback onChangeFolder;
  final StorageServices services;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final s = settings.value;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.settingsStorageTitle,
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.56,
                color: t.text,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.settingsStorageIntro,
              style: TextStyle(fontSize: 15, height: 22 / 15, color: t.muted),
            ),
            const SizedBox(height: 26),
            SectionLabel(l10n.settingsStorageLabel),
            const SizedBox(height: 12),
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: s.storageMode == StorageMode.nextcloud
                  ? () => confirmStorageSwitch(
                      context,
                      StorageMode.local,
                      services,
                    )
                  : null,
              child: StorageOptionCard(
                icon: Icons.smartphone_outlined,
                title: l10n.storageDevice,
                description: folders.storesInsideApp
                    ? l10n.storageDeviceDescAndroid
                    : l10n.storageDeviceDesc,
                selected: s.storageMode != StorageMode.nextcloud,
                footer: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: t.surface,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: t.border),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              folderPath,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            _FolderStats(storage: storage),
                          ],
                        ),
                      ),
                      if (folders.canChooseFolder)
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 36),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          onPressed: onChangeFolder,
                          icon: const Icon(
                            Icons.folder_open_outlined,
                            size: 18,
                          ),
                          label: Text(l10n.changeFolder),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (folders.storesInsideApp) ...[
              const SizedBox(height: 10),
              Text(
                l10n.androidPrivateFolder,
                style: TextStyle(fontSize: 13, color: t.muted),
              ),
            ],
            const SizedBox(height: 14),
            InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: s.storageMode == StorageMode.nextcloud
                  ? null
                  : () => confirmStorageSwitch(
                      context,
                      StorageMode.nextcloud,
                      services,
                    ),
              child: StorageOptionCard(
                icon: Icons.cloud_outlined,
                title: l10n.storageNextcloud,
                description: l10n.storageNextcloudDesc,
                selected: s.storageMode == StorageMode.nextcloud,
                footer: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    NextcloudFields(settings: settings, services: services),
                    if (s.storageMode == StorageMode.nextcloud) ...[
                      const SizedBox(height: 14),
                      SettingRow(
                        title: l10n.clearCache,
                        description: l10n.clearCacheDesc,
                        control: OutlinedButton(
                          onPressed: () =>
                              runOrNotAvailable(context, services.cache.clear),
                          child: Text(l10n.clearCache),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 26),
            SectionLabel(l10n.settingsFolderLabel),
            SwitchRow(
              title: l10n.watchFolder,
              description: l10n.watchFolderDesc,
              value: s.watchFolder,
              onChanged: (v) =>
                  settings.update((c) => c.copyWith(watchFolder: v)),
            ),
            SwitchRow(
              title: l10n.showPdfs,
              description: l10n.showPdfsDesc,
              value: s.showPdfs,
              onChanged: (v) => settings.update((c) => c.copyWith(showPdfs: v)),
            ),
            const SizedBox(height: 26),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              decoration: BoxDecoration(
                color: t.tint(0.08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                l10n.syncWarning,
                style: TextStyle(
                  fontSize: 14,
                  height: 21 / 14,
                  color: t.textSecondary,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// "128 notes · 412 MB", counted in the background.
class _FolderStats extends StatefulWidget {
  const _FolderStats({required this.storage});

  final NoteStorage storage;

  @override
  State<_FolderStats> createState() => _FolderStatsState();
}

class _FolderStatsState extends State<_FolderStats> {
  late final Future<(int, int)> _stats = _measure(StoragePath.root);

  Future<(int, int)> _measure(StoragePath folder) async {
    var notes = 0;
    var bytes = 0;
    try {
      for (final e in await widget.storage.list(folder)) {
        if (e.isFolder) {
          final (n, b) = await _measure(e.path);
          notes += n;
          bytes += b;
        } else {
          if (e.kind == EntryKind.note) notes++;
          bytes += e.size;
        }
      }
    } on StorageException {
      // Not countable: shown as far as it got.
    }
    return (notes, bytes);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return FutureBuilder<(int, int)>(
      future: _stats,
      builder: (context, snap) => Text(
        snap.hasData
            ? l10n.folderStats(
                l10n.notesCount(snap.data!.$1),
                formatBytes(snap.data!.$2),
              )
            : l10n.folderStatsLoading,
        style: TextStyle(fontSize: 13, color: t.muted),
      ),
    );
  }
}
