// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Counters that explain a slow frame. Plain numbers, so that counting costs
/// nothing.
class Trace {
  Trace._();

  /// A sync run is going on right now.
  static bool syncRunning = false;
  static int syncRuns = 0;

  /// Reloads of the library listing, and the file changes that asked for one.
  static int libraryRefreshes = 0;
  static int libraryWatchEvents = 0;
}

/// Prints slow frames with what was going on, in debug and profile builds
/// (never in a release build). Look for lines starting with `jank`.
///
/// A frame counts as slow if drawing it took longer than [slowMillis]. Every
/// ten seconds a summary line says how many frames were slow and what the
/// counters in [Trace] did meanwhile; if the slow frames come together with a
/// sync or with library reloads, those are the cause.
class JankMonitor {
  JankMonitor._();

  static bool _started = false;
  static const slowMillis = 40;

  static int _frames = 0;
  static int _slow = 0;
  static int _worst = 0;
  static int _syncRuns = 0;
  static int _refreshes = 0;
  static int _events = 0;
  static DateTime _since = DateTime.now();

  static void start() {
    if (_started || kReleaseMode) return;
    _started = true;
    _snapshot();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  static void _snapshot() {
    _syncRuns = Trace.syncRuns;
    _refreshes = Trace.libraryRefreshes;
    _events = Trace.libraryWatchEvents;
    _frames = 0;
    _slow = 0;
    _worst = 0;
    _since = DateTime.now();
  }

  static void _onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      _frames++;
      final total = t.totalSpan.inMilliseconds;
      if (total > _worst) _worst = total;
      if (total > slowMillis) {
        _slow++;
        debugPrint(
          'jank: frame $total ms (build ${t.buildDuration.inMilliseconds}, '
          'raster ${t.rasterDuration.inMilliseconds}) '
          'sync running: ${Trace.syncRunning}',
        );
      }
    }
    if (DateTime.now().difference(_since) >= const Duration(seconds: 10)) {
      debugPrint(
        'jank summary: $_frames frames, $_slow slow, worst $_worst ms; '
        'sync runs ${Trace.syncRuns - _syncRuns}, '
        'library reloads ${Trace.libraryRefreshes - _refreshes}, '
        'file events ${Trace.libraryWatchEvents - _events}',
      );
      _snapshot();
    }
  }
}
