// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_sync/inkflux_sync.dart';

import '../diagnostics/jank_monitor.dart';
import '../settings/app_settings.dart';
import '../settings/sync_interfaces.dart';
import 'local_change_journal.dart';
import 'nextcloud_service.dart';

enum SyncStatus { idle, syncing, synced, offline, failed }

/// Runs the sync of the open Nextcloud library: at the start, on a timer
/// (automatic mode), when the app goes to the background or comes back, and on
/// request.
///
/// - Triggers that arrive while a sync runs do not start a second one; if
///   they come from a change in the app, one more run follows.
/// - A return to the app within [minGap] of the last sync does not sync again.
/// - Once a day (and at the first sync of a cache) the sync looks at the whole
///   server, not only at the folders whose token changed, as a safety net.
/// - Whatever goes wrong, the status ends as failed or offline, never stuck on
///   "syncing".
class SyncController extends ChangeNotifier {
  SyncController({
    required this.service,
    required this.settings,
    this.onFinished,
    LocalChangeJournal? journal,
    this.minGap = const Duration(seconds: 30),
    this.fullEvery = const Duration(hours: 24),
    this.saveDelay = const Duration(seconds: 8),
    this.saveMaxWait = const Duration(seconds: 60),
    this.pollEvery = const Duration(seconds: 45),
    DateTime Function()? now,
  }) : _journal = journal ?? LocalChangeJournal.inMemory(),
       _now = now ?? DateTime.now;

  final NextcloudService service;
  final SettingsController settings;

  /// Called after every run that reached the server, for example to refresh
  /// the library.
  final VoidCallback? onFinished;
  final Duration minGap;
  final Duration fullEvery;

  /// After the last change in the library the sync starts this much later (one
  /// run for a burst of saves), but at the latest [saveMaxWait] after the first.
  final Duration saveDelay;
  final Duration saveMaxWait;

  /// While the app is in front, the server is asked this often whether
  /// anything changed.
  final Duration pollEvery;
  final DateTime Function() _now;

  SyncStatus status = SyncStatus.idle;

  /// The result of the last run that reached the server.
  SyncReport? lastReport;
  DateTime? lastSync;

  /// While a run goes on: how many paths were looked at, and how many files
  /// were transferred or deleted so far.
  int visited = 0;
  int changes = 0;

  /// What the last run cost (also printed to the log).
  SyncStats? lastStats;

  Timer? _timer;
  Timer? _saveTimer;
  DateTime? _firstPending;
  Timer? _pollTimer;
  bool _foreground = true;
  Map<StoragePath, VersionToken?>? _seenTokens;
  SyncMode? _scheduledMode;
  int? _scheduledMinutes;
  Future<SyncReport?>? _running;
  bool _queued = false;
  bool _queuedFull = false;
  bool _disposed = false;

  bool get automatic => settings.value.sync.mode == SyncMode.automatic;

  /// Starts the schedule and the first run: always for a cache that was never
  /// synced (it is empty), otherwise in automatic mode.
  void start() {
    settings.addListener(_reschedule);
    _reschedule();
    _restartPolling();
    if (automatic || !service.hasSynced) unawaited(syncNow());
  }

  void _reschedule() {
    final s = settings.value.sync;
    if (s.mode == _scheduledMode && s.intervalMinutes == _scheduledMinutes) {
      return;
    }
    _scheduledMode = s.mode;
    _scheduledMinutes = s.intervalMinutes;
    _timer?.cancel();
    _timer = null;
    if (s.mode != SyncMode.automatic) return;
    _timer = Timer.periodic(
      Duration(minutes: s.intervalMinutes),
      (_) => unawaited(syncNow()),
    );
  }

  /// The paths the user changed since the last run began, and whether there may
  /// be other changes that nobody told us about (at the start, after a run
  /// that did not finish cleanly). A run only looks at the cache where this
  /// says so; see `SyncEngine.sync`.
  final LocalChangeJournal _journal;
  late final Future<void> _journalReady = _journal.load();
  Set<StoragePath> get _dirty => _journal.dirty;

  /// The user changed [path] in the library: send it soon. Several changes in a
  /// row (the editor saves every few seconds) make one run.
  void scheduleSoon(StoragePath path) {
    if (_dirty.length > 500) {
      _dirty.clear(); // too many to be worth naming
      _journal.unknown = true;
    } else {
      _dirty.add(path);
    }
    unawaited(_journal.save()); // so that closing the app loses nothing
    if (!automatic || _disposed) return;
    final now = _now();
    final first = _firstPending ??= now;
    _saveTimer?.cancel();
    final untilMax = saveMaxWait - now.difference(first);
    final wait = saveDelay < untilMax ? saveDelay : untilMax;
    _saveTimer = Timer(wait.isNegative ? Duration.zero : wait, () {
      _firstPending = null;
      if (!_disposed) unawaited(syncNow(again: true));
    });
  }

  /// Whether the app is in front. Only then is the server asked now and then
  /// whether anything changed; in the background that would only cost battery.
  void setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    _restartPolling();
  }

  void _restartPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (!_foreground || _disposed) return;
    _pollTimer = Timer.periodic(pollEvery, (_) => unawaited(_poll()));
  }

  /// One small request: has the server changed since the last run looked at
  /// it? If so, sync. Errors are not interesting here; the next run reports
  /// them.
  Future<void> _poll() async {
    final seen = _seenTokens;
    if (!automatic || _running != null || seen == null || _disposed) return;
    try {
      final now = await service.currentRemoteTokens();
      if (_disposed || _running != null) return;
      if (!_sameTokens(seen, now)) await syncNow();
    } on Object {
      // Offline or the like: nothing to do.
    }
  }

  static bool _sameTokens(
    Map<StoragePath, VersionToken?> a,
    Map<StoragePath, VersionToken?> b,
  ) {
    if (a.length != b.length) return false;
    for (final e in a.entries) {
      if (!b.containsKey(e.key) || b[e.key] != e.value) return false;
    }
    return true;
  }

  /// A run in the background, if the user wants automatic sync. With
  /// [throttle] it is skipped when the last run is recent. Without it (the app
  /// goes to the background) a sync that is already running is followed by one
  /// more, because what the user wrote meanwhile has not been sent.
  Future<void> syncIfAutomatic({bool throttle = false}) async {
    if (!automatic) return;
    final last = lastSync;
    if (throttle && last != null && _now().difference(last) < minGap) return;
    await syncNow(again: !throttle);
  }

  /// Runs a sync, or joins the one that is running; with [again] one more run
  /// follows the running one. Null if it failed. With [full] the whole server
  /// is looked at.
  Future<SyncReport?> syncNow({bool full = false, bool again = false}) {
    final running = _running;
    if (running != null) {
      if (again) {
        _queued = true;
        _queuedFull = _queuedFull || full;
      }
      return running;
    }
    return _running = _run(full).whenComplete(() {
      _running = null;
      if (_queued && !_disposed) {
        final queuedFull = _queuedFull;
        _queued = false;
        _queuedFull = false;
        unawaited(syncNow(full: queuedFull));
      }
    });
  }

  bool get _fullDue {
    final last = service.lastFullSync;
    return last == null || _now().difference(last) >= fullEvery;
  }

  Future<SyncReport?> _run(bool full) async {
    status = SyncStatus.syncing;
    Trace.syncRunning = true;
    Trace.syncRuns++;
    visited = 0;
    changes = 0;
    _notify();
    final fullNow = full || _fullDue;
    // What the user changed before this run began. Changes during the run are
    // collected anew and sent by the next one.
    await _journalReady;
    final Set<StoragePath>? onlyThese = fullNow || _journal.unknown
        ? null
        : {..._dirty};
    _dirty.clear();
    // While the run goes on nobody can say what it left; if the app is
    // closed now, the next start looks at everything.
    _journal.unknown = true;
    await _journal.save();
    try {
      final report = await service.syncOnce(
        full: fullNow,
        localChanges: onlyThese,
        onProgress: (visited, count) {
          this.visited = visited;
          changes = count;
          _notify();
          _logProgress();
        },
      );
      lastReport = report;
      lastStats = report.stats;
      // Only a clean run has looked at everything it was asked to.
      _journal.unknown = !report.isClean;
      await _journal.save();
      _seenTokens = report.topTokens;
      debugPrint('sync: ${report.stats}');
      lastSync = _now();
      status = report.isClean ? SyncStatus.synced : SyncStatus.failed;
      if (!_disposed &&
          (report.changedAnything || report.deferred.isNotEmpty)) {
        onFinished?.call(); // something is new in the cache
      }
      return report;
    } on Offline catch (e) {
      _journal.unknown = true;
      status = SyncStatus.offline;
      debugPrint('sync: offline ($e)');
    } on Unavailable catch (e) {
      _journal.unknown = true;
      status = SyncStatus.offline;
      debugPrint('sync: server unavailable ($e)');
    } on StorageException catch (e) {
      _journal.unknown = true;
      status = SyncStatus.failed;
      debugPrint('sync: failed ($e)');
    } on StorageActionException catch (e) {
      _journal.unknown = true;
      status = SyncStatus.failed;
      debugPrint('sync: cannot start ($e)');
    } on Object catch (e, stack) {
      _journal.unknown = true;
      // Never stay on "syncing" because of an error nobody expected.
      debugPrint('sync failed: $e\n$stack');
      status = SyncStatus.failed;
    } finally {
      Trace.syncRunning = false;
      _notify();
    }
    return null;
  }

  DateTime _lastLog = DateTime.fromMillisecondsSinceEpoch(0);

  /// A line for the log every few seconds while a run goes on (debug and
  /// profile builds show it), so that a long run can be told from a stuck one.
  void _logProgress() {
    final now = _now();
    if (now.difference(_lastLog) < const Duration(seconds: 5)) return;
    _lastLog = now;
    debugPrint('sync: running, $visited paths looked at, $changes changed');
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _saveTimer?.cancel();
    _pollTimer?.cancel();
    settings.removeListener(_reschedule);
    super.dispose();
  }
}
