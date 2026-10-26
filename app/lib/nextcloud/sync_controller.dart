// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:inkflux_storage/inkflux_storage.dart';
import 'package:inkflux_sync/inkflux_sync.dart';

import '../settings/app_settings.dart';
import '../settings/sync_interfaces.dart';
import 'nextcloud_service.dart';

enum SyncStatus { idle, syncing, synced, offline, failed }

/// Runs the sync of the open Nextcloud library: at the start, on a timer
/// (automatic mode), when the app goes to the background, and on request.
class SyncController extends ChangeNotifier {
  SyncController({
    required this.service,
    required this.settings,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final NextcloudService service;
  final SettingsController settings;
  final DateTime Function() _now;

  SyncStatus status = SyncStatus.idle;

  /// The result of the last run that reached the server.
  SyncReport? lastReport;
  DateTime? lastSync;

  Timer? _timer;
  SyncMode? _scheduledMode;
  int? _scheduledMinutes;
  Future<SyncReport?>? _running;
  bool _disposed = false;

  bool get automatic => settings.value.sync.mode == SyncMode.automatic;

  /// Starts the schedule and, in automatic mode, the first run.
  void start() {
    settings.addListener(_reschedule);
    _reschedule();
    if (automatic) unawaited(syncNow());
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

  /// A run in the background, if the user wants automatic sync.
  Future<void> syncIfAutomatic() async {
    if (automatic) await syncNow();
  }

  /// Runs a sync, or joins the one that is running. Null if it failed.
  Future<SyncReport?> syncNow() =>
      _running ??= _run().whenComplete(() => _running = null);

  Future<SyncReport?> _run() async {
    status = SyncStatus.syncing;
    _notify();
    try {
      final report = await service.syncOnce();
      lastReport = report;
      lastSync = _now();
      status = report.isClean ? SyncStatus.synced : SyncStatus.failed;
      return report;
    } on Offline {
      status = SyncStatus.offline;
    } on Unavailable {
      status = SyncStatus.offline;
    } on StorageException {
      status = SyncStatus.failed;
    } on StorageActionException {
      status = SyncStatus.failed;
    } finally {
      _notify();
    }
    return null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    settings.removeListener(_reschedule);
    super.dispose();
  }
}
