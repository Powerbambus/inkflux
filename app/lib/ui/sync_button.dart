// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';

import 'package:inkflux_sync/inkflux_sync.dart' show SyncReport;

import '../nextcloud/sync_controller.dart';

/// The sync icon of the library: shows the state of the last sync and starts
/// a new one.
class SyncButton extends StatelessWidget {
  const SyncButton({super.key, required this.sync, this.color});

  final SyncController sync;
  final Color? color;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: sync,
    builder: (context, _) {
      final l10n = AppLocalizations.of(context);
      final syncing = sync.status == SyncStatus.syncing;
      return GestureDetector(
        // A long press looks at the whole server, not only at what changed.
        onLongPress: syncing ? null : () => _run(context, full: true),
        child: IconButton(
          tooltip: syncing
              ? (sync.changes > 0
                    ? l10n.syncingCount(sync.changes)
                    : l10n.syncSyncing)
              : _idleTooltip(l10n),
          color: color,
          onPressed: syncing ? null : () => _run(context),
          icon: syncing
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(switch (sync.status) {
                  SyncStatus.synced => Icons.cloud_done_outlined,
                  SyncStatus.offline => Icons.cloud_off_outlined,
                  SyncStatus.failed => Icons.sync_problem_outlined,
                  _ => Icons.cloud_sync_outlined,
                }),
        ),
      );
    },
  );

  String _idleTooltip(AppLocalizations l10n) {
    final stats = sync.lastStats;
    if (stats == null) return l10n.syncNowHint;
    final seconds = (stats.duration.inMilliseconds / 1000).toStringAsFixed(1);
    return '${l10n.syncNowHint}\n'
        '${l10n.syncLastStats(seconds, stats.remoteTotal)}';
  }

  Future<void> _run(BuildContext context, {bool full = false}) async {
    final messenger = ScaffoldMessenger.of(context);
    final l10n = AppLocalizations.of(context);
    final report = await sync.syncNow(full: full);
    final message = syncMessage(l10n, sync.status, report);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

/// The sentence for the result of a manual sync.
String syncMessage(
  AppLocalizations l10n,
  SyncStatus status,
  SyncReport? report,
) {
  if (status == SyncStatus.offline) return l10n.syncOffline;
  if (report == null) return l10n.syncFailed;
  if (report.problems.isNotEmpty) {
    return l10n.syncProblems(report.problems.length);
  }
  if (report.conflicts.isNotEmpty) {
    return l10n.syncConflicts(report.conflicts.length);
  }
  return l10n.syncUpToDate;
}
