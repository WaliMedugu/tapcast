// Easing helpers.
import 'dart:math' as math;

double clamp01(double value) => math.max(0, math.min(1, value));

double clampDouble(double value, double min, double max) =>
    math.max(min, math.min(max, value));

double _sampleCubicBezier(double a1, double a2, double t) {
  final oneMinusT = 1 - t;
  return 3 * a1 * oneMinusT * oneMinusT * t +
      3 * a2 * oneMinusT * t * t +
      t * t * t;
}

double _sampleCubicBezierDerivative(double a1, double a2, double t) {
  final oneMinusT = 1 - t;
  return 3 * a1 * oneMinusT * oneMinusT +
      6 * (a2 - a1) * oneMinusT * t +
      3 * (1 - a2) * t * t;
}

/// CSS-style cubic-bezier(x1, y1, x2, y2) evaluated at time [t].
/// Newton iterations first, then bisection as a safety net.
double cubicBezier(double x1, double y1, double x2, double y2, double t) {
  final targetX = clamp01(t);
  var solvedT = targetX;

  for (var i = 0; i < 8; i++) {
    final currentX = _sampleCubicBezier(x1, x2, solvedT) - targetX;
    final derivative = _sampleCubicBezierDerivative(x1, x2, solvedT);
    if (currentX.abs() < 1e-6 || derivative.abs() < 1e-6) break;
    solvedT -= currentX / derivative;
  }

  var lower = 0.0;
  var upper = 1.0;
  solvedT = clamp01(solvedT);
  for (var i = 0; i < 10; i++) {
    final currentX = _sampleCubicBezier(x1, x2, solvedT);
    if ((currentX - targetX).abs() < 1e-6) break;
    if (currentX < targetX) {
      lower = solvedT;
    } else {
      upper = solvedT;
    }
    solvedT = (lower + upper) / 2;
  }

  return _sampleCubicBezier(y1, y2, solvedT);
}

/// The zoom easing curve used everywhere zooms animate.
double easeOutZoom(double t) => cubicBezier(0.16, 1, 0.3, 1, t);
