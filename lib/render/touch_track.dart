// Turns recorded taps into what is drawn at a given timeline time: the
// pointer (position, size bounce, fade) and up to three tap effects.
import 'dart:math' as math;

import '../core/model/clip_region.dart';
import '../core/model/overlay_settings.dart';
import '../core/model/touch_telemetry.dart';

class TapEvent {
  const TapEvent(this.downMs, this.upMs, this.cx, this.cy);

  /// Timeline times.
  final double downMs;
  final double upMs;

  /// Normalized position on the recorded screen.
  final double cx;
  final double cy;
}

class TouchFrame {
  const TouchFrame({
    required this.pointerX,
    required this.pointerY,
    required this.pointerScale,
    required this.pointerAlpha,
    required this.effects,
  });

  final double pointerX;
  final double pointerY;
  final double pointerScale;
  final double pointerAlpha;

  /// (cx, cy, p) with p in (0, 1]; most recent last.
  final List<(double, double, double)> effects;

  static const empty = TouchFrame(pointerX: 0.5, pointerY: 0.5, pointerScale: 1, pointerAlpha: 0, effects: []);
}

const double _glideMs = 380;
const double _idleThresholdMs = 2000;
const double _fadeDelayMs = 500;
const double _fadeOutMs = 300;
const double _fadeInMs = 150;

/// Taps mapped from recording time onto the edited timeline; cut taps are dropped.
List<TapEvent> buildTapEvents(List<TouchSample> samples, List<ClipRegion> clips) {
  final events = <TapEvent>[];
  TouchSample? down;
  for (final s in samples) {
    if (s.interaction == TouchInteraction.click) {
      down = s;
    } else if (s.interaction == TouchInteraction.mouseup && down != null) {
      final clip = clips.where((c) => down!.timeMs >= c.sourceStart && down.timeMs < c.sourceEnd).firstOrNull;
      if (clip != null) {
        final d = clip.startMs + (down.timeMs - clip.sourceStart) / clip.safeSpeed;
        final u = clip.startMs + (math.min(s.timeMs, clip.sourceEnd) - clip.sourceStart) / clip.safeSpeed;
        events.add(TapEvent(d, math.max(d + 1, u), down.cx, down.cy));
      }
      down = null;
    }
  }
  events.sort((a, b) => a.downMs.compareTo(b.downMs));
  return events;
}

double _smooth(double t) {
  final x = t.clamp(0.0, 1.0);
  return x * x * (3 - 2 * x);
}

TouchFrame touchFrameAt(List<TapEvent> taps, TouchSettings s, double t) {
  if (taps.isEmpty || !s.anything) return TouchFrame.empty;

  // Index of the last tap that has started.
  var i = -1;
  for (var k = 0; k < taps.length; k++) {
    if (taps[k].downMs <= t) {
      i = k;
    } else {
      break;
    }
  }

  // Pointer position: rest on the last tap, glide to the next one just before it lands.
  double x, y;
  if (i < 0) {
    x = taps.first.cx;
    y = taps.first.cy;
  } else {
    final cur = taps[i];
    x = cur.cx;
    y = cur.cy;
    if (i + 1 < taps.length) {
      final next = taps[i + 1];
      final glideStart = math.max(cur.upMs, next.downMs - _glideMs);
      if (t > glideStart) {
        final k = _smooth((t - glideStart) / math.max(1, next.downMs - glideStart));
        x = cur.cx + (next.cx - cur.cx) * k;
        y = cur.cy + (next.cy - cur.cy) * k;
      }
    }
  }

  // Hide when idle: fade out after a quiet spell, fade back in before the next tap.
  var alpha = 1.0;
  if (s.hideWhenIdle) {
    final lastUp = i >= 0 ? taps[i].upMs : double.negativeInfinity;
    final nextDown = i + 1 < taps.length ? taps[i + 1].downMs : double.infinity;
    final quietOut = t - lastUp;
    final fadeOut = quietOut > _idleThresholdMs
        ? 1 - _smooth((quietOut - _idleThresholdMs - _fadeDelayMs + _fadeOutMs) / _fadeOutMs)
        : 1.0;
    final untilNext = nextDown - t;
    final gapBefore = nextDown - lastUp;
    final fadeIn = gapBefore > _idleThresholdMs
        ? _smooth(1 - (untilNext - _glideMs) / _fadeInMs)
        : 1.0;
    alpha = i < 0 ? _smooth(1 - (untilNext - _glideMs) / _fadeInMs) : math.max(fadeOut, fadeIn);
  }

  // Scale on tap.
  var scale = 1.0;
  if (i >= 0 && s.clickBounce > 0) {
    final age = t - taps[i].downMs;
    if (age < s.clickBounceDurationMs) {
      final bp = 1 - age / s.clickBounceDurationMs;
      scale = math.max(0.72, 1 - math.sin(bp * math.pi) * 0.08 * s.clickBounce);
    }
  }

  // Tap effects : ripple/burst pulse once over half the duration;
  // spotlight/echo hold at 0.75 while pressed, then fade over the duration.
  final effects = <(double, double, double)>[];
  if (s.effect != TapEffect.none) {
    for (var k = math.max(0, i - 4); k <= i; k++) {
      final tap = taps[k];
      final age = t - tap.downMs;
      double p;
      if (s.effect == TapEffect.ripple || s.effect == TapEffect.burst) {
        p = 1 - age / (s.effectDurationMs * 0.5);
      } else if (t < tap.upMs) {
        p = 0.75;
      } else {
        p = 0.75 * (1 - (t - tap.upMs) / s.effectDurationMs);
      }
      if (p > 0 && age >= 0) effects.add((tap.cx, tap.cy, math.min(1.0, p)));
    }
  }
  while (effects.length > 3) {
    effects.removeAt(0);
  }

  return TouchFrame(
    pointerX: x,
    pointerY: y,
    pointerScale: scale,
    pointerAlpha: s.showPointer ? alpha.clamp(0.0, 1.0) * 0.95 : 0,
    effects: effects,
  );
}
