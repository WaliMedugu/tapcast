import 'dart:math' as math;

import 'package:flutter/material.dart';

const Color brandYellow = Color(0xFFE60023); // brand red
const Color brandInk = Color(0xFF1F1D1D);

/// The Tapcast mark: a rounded play triangle with a tap ripple on its tip.
class TapcastLogo extends StatelessWidget {
  const TapcastLogo({super.key, this.size = 40, this.withBackground = true});
  final double size;
  final bool withBackground;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: LogoPainter(withBackground: withBackground)),
      );
}

class LogoPainter extends CustomPainter {
  const LogoPainter({this.withBackground = true, this.foregroundScale = 1.0});
  final bool withBackground;

  /// Shrinks the mark inside the canvas (adaptive icons need a safe zone).
  final double foregroundScale;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    if (withBackground) {
      final bg = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(s * 0.23));
      canvas.drawRRect(
        bg,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF3A3937), brandInk],
          ).createShader(Offset.zero & size),
      );
    }

    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(foregroundScale);
    canvas.translate(-size.width / 2, -size.height / 2);

    // Rounded play triangle.
    final a = Offset(s * 0.30, s * 0.22);
    final b = Offset(s * 0.30, s * 0.78);
    final tip = Offset(s * 0.80, s * 0.50);
    final tri = _roundedTriangle([a, tip, b], s * 0.07);
    canvas.drawPath(tri, Paint()..color = const Color(0xFFFAF7F5));

    // Tap ripple centred on the lower part of the triangle.
    final c = Offset(s * 0.60, s * 0.66);
    canvas.drawCircle(c, s * 0.085, Paint()..color = brandYellow);
    for (final (r, alpha) in [(0.15, 0.9), (0.215, 0.45)]) {
      canvas.drawCircle(
        c,
        s * r,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = s * 0.03
          ..color = brandYellow.withValues(alpha: alpha),
      );
    }
    canvas.restore();
  }

  Path _roundedTriangle(List<Offset> pts, double radius) {
    final path = Path();
    for (var i = 0; i < pts.length; i++) {
      final prev = pts[(i + pts.length - 1) % pts.length];
      final cur = pts[i];
      final next = pts[(i + 1) % pts.length];
      final d1 = (prev - cur);
      final d2 = (next - cur);
      final p1 = cur + d1 / d1.distance * radius;
      final p2 = cur + d2 / d2.distance * radius;
      if (i == 0) {
        path.moveTo(p1.dx, p1.dy);
      } else {
        path.lineTo(p1.dx, p1.dy);
      }
      path.quadraticBezierTo(cur.dx, cur.dy, p2.dx, p2.dy);
    }
    return path..close();
  }

  @override
  bool shouldRepaint(LogoPainter old) =>
      old.withBackground != withBackground || old.foregroundScale != foregroundScale;
}

/// Word mark: logo plus "Tapcast".
class TapcastWordmark extends StatelessWidget {
  const TapcastWordmark({super.key, this.height = 28});
  final double height;

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      TapcastLogo(size: height),
      SizedBox(width: height * 0.32),
      Text(
        'Tapcast',
        style: Theme.of(context).textTheme.titleLarge?.copyWith(
              fontFamily: 'Figtree',
              fontSize: height * 0.86,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
            ),
      ),
    ]);
  }
}

/// Unused helper kept for the splash animation's ripple timing.
double rippleRadius(double t) => 1 - math.pow(1 - t, 3).toDouble();
