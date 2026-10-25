// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_storage/local.dart';

import 'exchange/file_exchange.dart';
import 'file_opening.dart';
import 'l10n/app_localizations.dart';
import 'library/library_controller.dart';
import 'settings/app_settings.dart';
import 'settings/folder_service.dart';
import 'settings/sync_interfaces.dart';
import 'theme/ink_tokens.dart';
import 'ui/exchange_actions.dart';
import 'ui/library_screen.dart';
import 'ui/onboarding_screen.dart';
import 'ui/settings_screen.dart';

/// Creates the storage for the notes folder at a path.
typedef StorageFactory = NoteStorage Function(String folderPath);

/// The storage of a local folder. Temporary files left by a crash are
/// cleaned up in the background.
NoteStorage openLocalFolder(String path) {
  final storage = LocalFolderStorage(path);
  unawaited(storage.cleanStaleTemporaryFiles());
  return storage;
}

class _Session {
  _Session(this.storage, this.library, this.path);

  final NoteStorage storage;
  final LibraryController library;
  final String path;

  Future<void> close() async {
    library.dispose();
    await storage.close();
  }
}

/// The root of the app: first-run choice, then the library of the storage.
class AppRoot extends StatefulWidget {
  const AppRoot({
    super.key,
    required this.settingsStore,
    required this.folders,
    required this.exchange,
    this.storageFactory = openLocalFolder,
    this.initialFile,
    this.reader = readFileFromDisk,
    this.now,
    this.onSettingsReady,
    this.services = const StorageServices(),
  });

  final SettingsStore settingsStore;
  final FolderService folders;
  final FileExchange exchange;
  final StorageFactory storageFactory;

  /// A file to open at start (command-line argument).
  final String? initialFile;
  final FileReader reader;

  /// The clock of the library (for relative dates); tests pass their own.
  final DateTime Function()? now;

  /// Called once the settings are loaded (the app theme depends on them).
  final ValueChanged<SettingsController>? onSettingsReady;

  /// The services behind Nextcloud, cache and the storage switch (stubs by
  /// default).
  final StorageServices services;

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> {
  SettingsController? _settings;
  _Session? _session;
  String? _unavailablePath;
  bool _booting = true;
  StreamSubscription<IncomingNote>? _incomingSub;

  /// A file that other apps handed to us before the library was ready.
  IncomingNote? _pendingIncoming;

  @override
  void initState() {
    super.initState();
    _incomingSub = widget.exchange.incoming.listen(_onIncoming);
    unawaited(_boot());
  }

  void _onIncoming(IncomingNote note) {
    _pendingIncoming = note;
    _processIncoming();
  }

  /// Imports and opens a file handed over by another app, as soon as the
  /// library exists. The collision rule of the import applies.
  void _processIncoming() {
    final note = _pendingIncoming;
    final session = _session;
    if (note == null || session == null || _booting) return;
    _pendingIncoming = null;
    // Not after the next frame: a frame may not be scheduled.
    unawaited(
      Future<void>.microtask(() {
        if (mounted) unawaited(importIncoming(context, session.library, note));
      }),
    );
  }

  Future<void> _boot() async {
    final settings = SettingsController(
      widget.settingsStore,
      await widget.settingsStore.load(),
    );
    _settings = settings;
    widget.onSettingsReady?.call(settings);
    final path = settings.value.localFolderPath;
    if (settings.value.isConfigured && path != null) await _open(path);
    _pendingIncoming ??= await widget.exchange.takeInitialIncoming();
    if (!mounted) return;
    setState(() => _booting = false);
    _processIncoming();
    final file = widget.initialFile;
    if (file != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) openFile(context, file, reader: widget.reader);
      });
    }
  }

  Future<void> _open(String path) async {
    final old = _session;
    _session = null;
    await old?.close();
    try {
      final storage = widget.storageFactory(path);
      final library = LibraryController(
        storage: storage,
        settings: _settings!,
        now: widget.now,
      );
      await library.start();
      _session = _Session(storage, library, path);
      _unavailablePath = null;
    } on StorageException {
      _unavailablePath = path;
    }
  }

  @override
  void dispose() {
    unawaited(_incomingSub?.cancel());
    unawaited(_session?.close());
    _settings?.dispose();
    super.dispose();
  }

  /// The first-run choice of "On this device".
  Future<void> _continueOnboarding() async {
    final l10n = AppLocalizations.of(context);
    final folders = widget.folders;
    final path = folders.canChooseFolder
        ? await folders.chooseFolder(l10n.chooseFolderTitle)
        : await folders.defaultFolder();
    if (path == null || !mounted) return;
    await _setFolder(path);
  }

  Future<void> _setFolder(String path) async {
    await _settings!.update(
      (s) => s.copyWith(storageMode: StorageMode.local, localFolderPath: path),
    );
    await _open(path);
    if (mounted) setState(() {});
    _processIncoming();
  }

  /// "Change folder" in the settings.
  Future<void> _changeFolder() async {
    final l10n = AppLocalizations.of(context);
    final path = await widget.folders.chooseFolder(l10n.chooseFolderTitle);
    if (path == null || !mounted) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.folderChangedTitle),
        content: Text(l10n.folderChangedBody(path)),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.useFolder),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    await _setFolder(path);
  }

  void _openSettings() {
    final session = _session;
    if (session == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SettingsScreen(
          settings: _settings!,
          storage: session.storage,
          folderPath: session.path,
          folders: widget.folders,
          onChangeFolder: _changeFolder,
          services: widget.services,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.ink;
    if (_booting) {
      return Scaffold(
        backgroundColor: t.background,
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final session = _session;
    if (session != null) {
      return LibraryScreen(
        library: session.library,
        onOpenSettings: _openSettings,
        storageLabel: session.path,
      );
    }
    final unavailable = _unavailablePath;
    if (unavailable != null) {
      return _unavailable(context, unavailable);
    }
    return OnboardingScreen(
      onContinue: _continueOnboarding,
      storesInsideApp: widget.folders.storesInsideApp,
    );
  }

  Widget _unavailable(BuildContext context, String path) {
    final l10n = AppLocalizations.of(context);
    final t = context.ink;
    return Scaffold(
      backgroundColor: t.background,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: t.dangerBackground,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(Icons.folder_off_outlined, color: t.danger),
                ),
                const SizedBox(height: 16),
                Text(
                  l10n.storageUnavailableTitle,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.storageUnavailableBody(path),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: t.muted),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    OutlinedButton(
                      onPressed: () async {
                        await _open(path);
                        if (mounted) setState(() {});
                      },
                      child: Text(l10n.retry),
                    ),
                    FilledButton(
                      onPressed: _continueOnboarding,
                      child: Text(l10n.chooseAnotherFolder),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
