// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/painting.dart' show Offset;
import 'package:flutter/scheduler.dart';

/// How much faster than the finger the page starts to glide when the finger
/// leaves it. The page follows the finger 1:1 while it is down.
const flingSpeedFactor = 2.5;

/// How fast the glide slows down, per second: the speed is multiplied by
/// `exp(-flingFriction * t)`. Smaller values glide longer.
const flingFriction = 1.2;

/// A glide slower than this (logical pixels per second) stops.
const flingMinSpeed = 30.0;

/// Only the movement of this long before the finger leaves counts for its
/// speed; a finger that rested before leaving does not fling.
const flingSampleWindow = Duration(milliseconds: 100);

/// How far (logical pixels) a page glides after a finger left it at [speed]
/// (logical pixels per second): the area under the decaying speed.
double flingDistance(double speed) => speed * flingSpeedFactor / flingFriction;

/// The glide of a page after a one-finger scroll: the speed of the finger is
/// measured with [track], and [release] (or [start], with a speed that is
/// known) lets the page glide on until friction stops it, it meets the end of
/// the document, or [stop] is called (a new finger touches the page).
class Fling {
  Fling({required TickerProvider vsync, required this.apply}) {
    _ticker = vsync.createTicker(_tick);
  }

  /// Moves the view by the given distance and returns how far it moved, which
  /// is less when it met the edge of the document.
  final Offset Function(Offset delta) apply;

  late final Ticker _ticker;
  final _samples = <(Duration, Offset)>[];
  Offset _velocity = Offset.zero;
  Duration _last = Duration.zero;

  bool get isGliding => _ticker.isActive;

  /// The finger moved by [delta] at [at].
  void track(Offset delta, Duration at) {
    _samples.add((at, delta));
    while (_samples.length > 1 && at - _samples.first.$1 > flingSampleWindow) {
      _samples.removeAt(0);
    }
  }

  /// Forgets the movement so far (a new finger, a pinch).
  void reset() => _samples.clear();

  /// The finger left the page at [at].
  void release(Duration at) {
    final recent = [
      for (final s in _samples)
        if (at - s.$1 <= flingSampleWindow) s,
    ];
    _samples.clear();
    if (recent.length < 2) return;
    final span = (recent.last.$1 - recent.first.$1).inMicroseconds / 1e6;
    if (span <= 0) return;
    var moved = Offset.zero;
    for (var i = 1; i < recent.length; i++) {
      moved += recent[i].$2;
    }
    start(moved / span);
  }

  /// Lets the page glide on from a finger speed of [fingerSpeed] (logical
  /// pixels per second).
  void start(Offset fingerSpeed) {
    stop();
    final v = fingerSpeed * flingSpeedFactor;
    if (v.distance < flingMinSpeed) return;
    _velocity = v;
    _last = Duration.zero;
    _ticker.start();
  }

  void stop() {
    if (_ticker.isActive) _ticker.stop();
    _velocity = Offset.zero;
  }

  void _tick(Duration elapsed) {
    // A long frame (a hiccup) must not make the page jump.
    final dt = math.min(0.05, (elapsed - _last).inMicroseconds / 1e6);
    _last = elapsed;
    final wanted = _velocity * dt;
    final moved = apply(wanted);
    var vx = _velocity.dx;
    var vy = _velocity.dy;
    // An axis that met the edge stops.
    if (wanted.dx.abs() > 0.01 && moved.dx.abs() < 0.01) vx = 0;
    if (wanted.dy.abs() > 0.01 && moved.dy.abs() < 0.01) vy = 0;
    final decay = math.exp(-flingFriction * dt);
    _velocity = Offset(vx, vy) * decay;
    if (_velocity.distance < flingMinSpeed) stop();
  }

  void dispose() => _ticker.dispose();
}
