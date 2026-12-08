// Closed-form damped harmonic oscillator: F = -kx - cv.
import 'dart:math' as math;

class SpringState {
  SpringState([this.value = 0]);
  double value;
  double velocity = 0;
  bool initialized = false;
}

class SpringConfig {
  const SpringConfig({
    required this.stiffness,
    required this.damping,
    required this.mass,
    this.restDelta = 0.0005,
    this.restSpeed = 0.02,
  });

  final double stiffness;
  final double damping;
  final double mass;
  final double restDelta;
  final double restSpeed;

  SpringConfig copyWith({double? damping, double? mass}) => SpringConfig(
        stiffness: stiffness,
        damping: damping ?? this.damping,
        mass: mass ?? this.mass,
        restDelta: restDelta,
        restSpeed: restSpeed,
      );
}

double clampDeltaMs(double deltaMs, [double fallbackMs = 1000 / 60]) {
  if (!deltaMs.isFinite || deltaMs <= 0) return fallbackMs;
  return math.min(80, math.max(1, deltaMs));
}

double _sinh(double x) => (math.exp(x) - math.exp(-x)) / 2;
double _cosh(double x) => (math.exp(x) + math.exp(-x)) / 2;

double _resolveSpringPosition(
  double t,
  double target,
  double initialDelta,
  double initialVelocity,
  double dampingRatio,
  double w0,
) {
  if (dampingRatio < 1) {
    final wd = w0 * math.sqrt(1 - dampingRatio * dampingRatio);
    final envelope = math.exp(-dampingRatio * w0 * t);
    return target -
        envelope *
            (((initialVelocity + dampingRatio * w0 * initialDelta) / wd) *
                    math.sin(wd * t) +
                initialDelta * math.cos(wd * t));
  }
  if (dampingRatio == 1) {
    return target -
        math.exp(-w0 * t) *
            (initialDelta + (initialVelocity + w0 * initialDelta) * t);
  }
  final wd = w0 * math.sqrt(dampingRatio * dampingRatio - 1);
  final envelope = math.exp(-dampingRatio * w0 * t);
  final freqT = math.min(wd * t, 300.0);
  return target -
      (envelope *
              ((initialVelocity + dampingRatio * w0 * initialDelta) *
                      _sinh(freqT) +
                  wd * initialDelta * _cosh(freqT))) /
          wd;
}

double stepSpringValue(
  SpringState state,
  double target,
  double deltaMs,
  SpringConfig config,
) {
  final safeDeltaMs = clampDeltaMs(deltaMs);

  if (!state.initialized || !state.value.isFinite) {
    state
      ..value = target
      ..velocity = 0
      ..initialized = true;
    return state.value;
  }

  if ((target - state.value).abs() <= config.restDelta &&
      state.velocity.abs() <= config.restSpeed) {
    state
      ..value = target
      ..velocity = 0;
    return state.value;
  }

  final w0 = math.sqrt(config.stiffness / config.mass);
  final dampingRatio =
      config.damping / (2 * math.sqrt(config.stiffness * config.mass));
  final initialDelta = target - state.value;
  final initialVelocity = -state.velocity;
  final tSec = safeDeltaMs / 1000;

  final current = _resolveSpringPosition(
      tSec, target, initialDelta, initialVelocity, dampingRatio, w0);

  // Overshoot guard: with a moving target, carried-over velocity can push an
  // overdamped spring past the target. Snap instead of wobbling.
  if (dampingRatio >= 1) {
    final crossed = (state.value <= target && current > target) ||
        (state.value >= target && current < target);
    if (crossed) {
      state
        ..value = target
        ..velocity = 0;
      return state.value;
    }
  }

  const epsilon = 0.0001;
  final ahead = _resolveSpringPosition(tSec + epsilon, target, initialDelta,
      initialVelocity, dampingRatio, w0);
  final velocity = (ahead - current) / epsilon;

  if (velocity.abs() <= config.restSpeed &&
      (target - current).abs() <= config.restDelta) {
    state
      ..value = target
      ..velocity = 0;
  } else {
    state
      ..value = current
      ..velocity = velocity;
  }
  return state.value;
}

/// Camera spring for zooms. Smoothness 0..1 maps onto the internal 0..2 range.
SpringConfig getZoomSpringConfig({
  double smoothness = 0.5,
  bool cinematic = false,
}) {
  final clamped = math.max(0.0, math.min(1.0, smoothness));
  if (clamped <= 0) {
    return const SpringConfig(
        stiffness: 1000,
        damping: 100,
        mass: 1,
        restDelta: 0.0001,
        restSpeed: 0.001);
  }
  final scaled = clamped * 2;
  final config = SpringConfig(
    stiffness: 100 / scaled,
    damping: 21,
    mass: 1.0 * scaled,
    restDelta: 0.0005,
    restSpeed: 0.015,
  );
  // Preserve the damping ratio while adding camera inertia.
  return cinematic
      ? config.copyWith(
          mass: config.mass * 1.6, damping: config.damping * math.sqrt(1.6))
      : config;
}
