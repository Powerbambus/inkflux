// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_storage/local.dart';

import 'exchange/file_exchange.dart';
import 'file_opening.dart';
import 'l10n/app_localizations.dart';
import 'library/library_controller.dart';
import 'nextcloud/local_change_journal.dart';
import 'nextcloud/nextcloud_service.dart';
import 'nextcloud/secure_credential_store.dart';
import 'nextcloud/sync_controller.dart';

import 'package:inkflux_sync/inkflux_sync.dart' show SyncHostError;

import 'settings/app_settings.dart';
import 'settings/credential_store.dart';
import 'settings/folder_service.dart';
import 'settings/sync_interfaces.dart';
import 'theme/ink_tokens.dart';
import 'ui/exchange_actions.dart';
import 'ui/library_actions.dart' show cloudCacheOf;
import 'ui/library_screen.dart';
import 'ui/onboarding_screen.dart';
import 'ui/settings_screen.dart';
import 'workspace/workspace_controller.dart';
import 'workspace/workspace_shell.dart';
import 'workspace/workspace_store.dart';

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
  _Session(
    this.storage,
    this.library,
    this.path,
    this.workspace, {
    this.sync,
    this.onClosed,
  });

  final NoteStorage storage;
  final LibraryController library;

  /// The notes that are open as tabs.
  final WorkspaceController workspace;

  /// The folder that is open: the notes folder, or the cache of Nextcloud.
  final String path;

  /// The sync of a Nextcloud library; null for a local folder.
  final SyncController? sync;

  /// Called last, for example to end the background isolate of the sync.
  final Future<void> Function()? onClosed;

  Future<void> close() async {
    sync?.dispose();
    workspace.dispose();
    library.dispose();
    await storage.close();
    await onClosed?.call();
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
    this.services,
    this.supportPath,
    this.credentials,
    this.workspaceStore,
    this.writeThumbnails = true,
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

  /// The services behind Nextcloud, cache and the storage switch. By default
  /// the real ones if [supportPath] is given, otherwise the stubs.
  final StorageServices? services;

  /// The app support directory: the Nextcloud cache lives below it. Without
  /// it the app has no Nextcloud mode.
  final String? supportPath;

  /// Where the app password is kept; the platform keystore by default.
  final CredentialStore? credentials;

  /// Where the open tabs are kept between runs; by default a file in
  /// [supportPath]. Without either the tabs are not kept.
  final WorkspaceStore? workspaceStore;

  /// Whether saving a note also writes its thumbnail (tests turn it off).
  final bool writeThumbnails;

  @override
  State<AppRoot> createState() => _AppRootState();
}

class _AppRootState extends State<AppRoot> with WidgetsBindingObserver {
  SettingsController? _settings;
  StorageServices _services = const StorageServices();
  NextcloudService? _nextcloud;
  _Session? _session;
  String? _unavailablePath;
  bool _booting = true;
  StreamSubscription<IncomingNote>? _incomingSub;
  final _shellKey = GlobalKey();

  /// A file that other apps handed to us before the library was ready.
  IncomingNote? _pendingIncoming;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
        // The context of the shell, so the note opens as a tab.
        final shell = _shellKey.currentContext;
        if (shell != null && shell.mounted) {
          unawaited(importIncoming(shell, session.library, note));
        } else if (mounted) {
          unawaited(importIncoming(context, session.library, note));
        }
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
    _setUpServices(settings);
    await _openForMode();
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

  void _setUpServices(SettingsController settings) {
    final support = widget.supportPath;
    if (support != null) {
      final nextcloud = NextcloudService(
        settings: settings,
        credentials: widget.credentials ?? const SecureCredentialStore(),
        supportPath: support,
        replaceSession: _replaceSession,
      );
      _nextcloud = nextcloud;
      _services = StorageServices(
        credentials: nextcloud.credentials,
        connection: nextcloud,
        remoteFolders: nextcloud,
        cache: nextcloud,
        switcher: nextcloud,
        conflicts: const PolicyConflictResolver(),
      );
    }
    _services = widget.services ?? _services;
  }

  /// Opens the library of the saved storage mode, if there is one.
  Future<void> _openForMode() async {
    final s = _settings!.value;
    final nextcloud = _nextcloud;
    if (s.storageMode == StorageMode.nextcloud && nextcloud != null) {
      await _open(nextcloud.cachePath, withSync: true);
      return;
    }
    final path = s.localFolderPath;
    if (s.isConfigured && path != null) await _open(path);
  }

  /// Closes the library, runs [change] (which may switch the storage mode or
  /// delete the cache) and opens the library again. Used by the Nextcloud
  /// services; leaves the settings screen, which belongs to the old library.
  Future<void> _replaceSession(Future<void> Function() change) async {
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    // Everything that is open is saved first; if that is not possible and the
    // user stays, nothing changes.
    if (!await (_session?.workspace.closeAll() ?? Future.value(true))) return;
    final old = _session;
    _session = null;
    await old?.close();
    await change();
    await _openForMode();
    if (mounted) setState(() {});
    _processIncoming();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Send changes when the app goes away, fetch others' when it returns.
    final sync = _session?.sync;
    sync?.setForeground(state == AppLifecycleState.resumed);
    if (state == AppLifecycleState.paused) {
      unawaited(sync?.syncIfAutomatic()); // send what was written
    } else if (state == AppLifecycleState.resumed) {
      unawaited(sync?.syncIfAutomatic(throttle: true));
    }
  }

  Future<void> _open(String path, {bool withSync = false}) async {
    final old = _session;
    _session = null;
    await old?.close();
    try {
      // The cache folder is gone after "clear cache".
      if (withSync) await Directory(path).create(recursive: true);
      final local = widget.storageFactory(path);
      // In Nextcloud mode the library also shows the PDF files that are on
      // the server only.
      SyncController? sync;
      NoteStorage storage = local;
      if (withSync) {
        try {
          // Starts the background isolate that does the sync.
          storage = await _nextcloud!.openCache(
            local,
            onChanged: (changed) => sync?.scheduleSoon(changed),
          );
        } on StorageActionException {
          // Settings or password missing: the cache is shown as it is, and
          // the sync says what is wrong.
        } on SyncHostError {
          // The isolate did not start: same.
        }
      }
      final library = LibraryController(
        storage: storage,
        settings: _settings!,
        now: widget.now,
      );
      await library.start();
      sync = withSync
          ? (SyncController(
              service: _nextcloud!,
              settings: _settings!,
              journal: LocalChangeJournal(_nextcloud!.journalPath),
              onFinished: () => unawaited(library.refresh()),
            )..start())
          : null;
      final workspace = WorkspaceController(
        storage: storage,
        libraryKey: '${_settings!.value.storageMode?.name}|$path',
        store: widget.workspaceStore ?? _defaultWorkspaceStore(),
        writeThumbnails: widget.writeThumbnails,
        autosaveDelay: () =>
            Duration(seconds: _settings!.value.editor.autosaveSeconds),
        refreshBeforeWake: withSync
            ? (p) async {
                await cloudCacheOf(library)?.files.refreshIfNewer(p);
              }
            : null,
      );
      workspace.libraryLocation = () {
        final folders = library.folder.segments;
        return folders.isEmpty
            ? (withSync ? _nextcloud!.label : path)
            : folders.join(' › ');
      };
      _session = _Session(
        storage,
        library,
        path,
        workspace,
        sync: sync,
        onClosed: withSync ? _nextcloud!.stopSyncClient : null,
      );
      _unavailablePath = null;
      if (_settings!.value.restoreTabs) unawaited(_restoreTabs(workspace));
    } on StorageException {
      _unavailablePath = path;
    } on FileSystemException {
      _unavailablePath = path;
    }
  }

  WorkspaceStore? _defaultWorkspaceStore() {
    final support = widget.supportPath;
    return support == null
        ? null
        : FileWorkspaceStore('$support/workspace.json');
  }

  /// Opens the tabs of the last run again, in the background.
  Future<void> _restoreTabs(WorkspaceController workspace) async {
    final saved = await workspace.store?.load();
    if (saved == null || !mounted) return;
    if (!identical(_session?.workspace, workspace)) return;
    await workspace.restore(saved);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
    // Everything that is open is saved before the folder changes.
    if (!await (_session?.workspace.closeAll() ?? Future.value(true))) return;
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
          services: _services,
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
      return WorkspaceShell(
        key: _shellKey,
        controller: session.workspace,
        library: LibraryScreen(
          library: session.library,
          onOpenSettings: _openSettings,
          sync: session.sync,
          storageLabel: session.sync == null
              ? session.path
              : AppLocalizations.of(context)
                    .storageNextcloudLabel(_nextcloud!.label),
        ),
      );
    }
    final unavailable = _unavailablePath;
    if (unavailable != null) {
      return _unavailable(context, unavailable);
    }
    return OnboardingScreen(
      onContinue: _continueOnboarding,
      storesInsideApp: widget.folders.storesInsideApp,
      settings: _nextcloud == null ? null : _settings,
      services: _nextcloud == null ? null : _services,
      onContinueNextcloud: () =>
          _services.switcher.switchTo(StorageMode.nextcloud),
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
