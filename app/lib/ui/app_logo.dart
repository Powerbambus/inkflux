// SPDX-FileCopyrightText: 2026 Lukas Heine (Heine Studios) and InkFlux contributors
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// The app icon of the first-run screen, the library header and the About
/// screen: a pen with a stroke on the accent blue. Drawn as a vector, so it is
/// sharp at every size. The geometry is the one of `assets/icon/icon-small.svg`.
class AppLogo extends StatelessWidget {
  const AppLogo({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size),
        painter: const _LogoPainter(),
      ),
    );
  }
}

class _LogoPainter extends CustomPainter {
  const _LogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 108);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 108, 108),
        const Radius.circular(29),
      ),
      Paint()..color = const Color(0xFF3548E8),
    );
    final fill = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..isAntiAlias = true;

    canvas.translate(54, 54);
    canvas.scale(1.3);
    canvas.translate(-54, -54);

    canvas.save();
    canvas.translate(4, -2);
    canvas.translate(54, 52);
    canvas.rotate(math.pi / 4);
    canvas.translate(-54, -52);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(48, 24, 12, 34),
        const Radius.circular(3),
      ),
      fill,
    );
    canvas.drawPath(
      Path()
        ..moveTo(48, 56)
        ..lineTo(60, 56)
        ..lineTo(54, 74)
        ..close(),
      fill,
    );
    canvas.restore();

    canvas.drawPath(
      Path()
        ..moveTo(30, 54)
        ..cubicTo(37, 54, 36, 66, 42, 66),
      Paint()
        ..color = const Color(0xFFFFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(_LogoPainter oldDelegate) => false;
}
