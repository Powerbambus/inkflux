// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_test/flutter_test.dart';
import 'package:inkflux/fling.dart';

Future<void> glide(WidgetTester tester, {int seconds = 12}) async {
  for (var i = 0; i < seconds * 60; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

void main() {
  testWidgets('a flick glides about flingDistance and then stops', (
    tester,
  ) async {
    var total = Offset.zero;
    final fling = Fling(
      vsync: const TestVSync(),
      apply: (d) {
        total += d;
        return d;
      },
    );
    addTearDown(fling.dispose);
    fling.start(const Offset(0, -3000));
    await glide(tester);
    expect(fling.isGliding, isFalse);
    expect(total.dx, 0);
    expect(-total.dy, closeTo(flingDistance(3000), flingDistance(3000) * 0.08));
  });

  test('two or three flicks cross a long note', () {
    // A page of A4 is about 1120 logical pixels high at full size; a note of
    // 15 pages is crossed by three good flicks.
    expect(3 * flingDistance(3000), greaterThan(15 * 1120));
    // A slow drag, though, stays controlled.
    expect(flingDistance(400), lessThan(1500));
  });

  testWidgets('the glide stops at the end of the document', (tester) async {
    var y = 0.0;
    final fling = Fling(
      vsync: const TestVSync(),
      apply: (d) {
        final next = (y + d.dy).clamp(-500.0, 0.0);
        final moved = Offset(0, next - y);
        y = next;
        return moved;
      },
    );
    addTearDown(fling.dispose);
    fling.start(const Offset(0, -5000));
    await tester.pump();
    await glide(tester, seconds: 1);
    expect(y, -500);
    expect(fling.isGliding, isFalse);
  });

  testWidgets('a finger that rested before leaving does not fling', (
    tester,
  ) async {
    final fling = Fling(vsync: const TestVSync(), apply: (d) => d);
    addTearDown(fling.dispose);
    fling
      ..track(const Offset(0, -40), const Duration(milliseconds: 100))
      ..track(const Offset(0, -40), const Duration(milliseconds: 116))
      ..release(const Duration(milliseconds: 400));
    expect(fling.isGliding, isFalse);
    fling
      ..track(const Offset(0, -40), const Duration(milliseconds: 100))
      ..track(const Offset(0, -40), const Duration(milliseconds: 116))
      ..release(const Duration(milliseconds: 120));
    expect(fling.isGliding, isTrue);
    fling.stop();
    expect(fling.isGliding, isFalse);
  });
}
