// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

/// A PNG of [w] by [h] pixels, made with the engine.
Future<Uint8List> makePng(WidgetTester tester, int w, int h) async {
  final bytes = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder)
      ..drawRect(
        ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        ui.Paint()..color = const ui.Color(0xFFE5484D),
      )
      ..drawRect(
        ui.Rect.fromLTWH(0, 0, w / 2, h / 2),
        ui.Paint()..color = const ui.Color(0xFF3548E8),
      );
    final image = await recorder.endRecording().toImage(w, h);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  });
  return bytes!;
}

/// Real asynchronous work (decoders, PDFium, files) only goes on while the
/// test waits in real time, and the widgets only while it pumps: the two take
/// turns.
Future<void> settleAsync(WidgetTester tester, {int rounds = 12}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }
}
