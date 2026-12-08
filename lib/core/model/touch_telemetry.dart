// Tap telemetry saved next to each recording (`<video>.cursor.json`, version 2):
// a finger down is a "click", a finger up is a "mouseup", drags are "move".
import 'dart:convert';

import '../motion/math_utils.dart';

enum TouchInteraction { move, click, mouseup, manualZoom }

const int touchTelemetryVersion = 2;

class TouchSample {
  const TouchSample({
    required this.timeMs,
    required this.cx,
    required this.cy,
    this.interaction = TouchInteraction.move,
  });

  /// Recording time, pauses excluded.
  final int timeMs;

  /// Normalized 0..1 position on the captured screen.
  final double cx;
  final double cy;
  final TouchInteraction interaction;

  static const _wireNames = {
    TouchInteraction.move: 'move',
    TouchInteraction.click: 'click',
    TouchInteraction.mouseup: 'mouseup',
    TouchInteraction.manualZoom: 'manual-zoom',
  };

  Map<String, dynamic> toJson() => {
        'timeMs': timeMs,
        'cx': cx,
        'cy': cy,
        'interactionType': _wireNames[interaction],
        if (interaction == TouchInteraction.click ||
            interaction == TouchInteraction.mouseup)
          'mouseButton': 1,
      };

  static TouchSample? fromJson(Object? json) {
    if (json is! Map) return null;
    final t = json['timeMs'];
    final x = json['cx'];
    final y = json['cy'];
    if (t is! num || x is! num || y is! num) return null;
    if (!t.isFinite || !x.isFinite || !y.isFinite) return null;
    final type = json['interactionType'];
    final interaction = _wireNames.entries
            .where((e) => e.value == type)
            .map((e) => e.key)
            .firstOrNull ??
        // Other click kinds count as taps.
        (type is String && type.endsWith('click')
            ? TouchInteraction.click
            : TouchInteraction.move);
    return TouchSample(
      timeMs: t.round() < 0 ? 0 : t.round(),
      cx: clamp01(x.toDouble()),
      cy: clamp01(y.toDouble()),
      interaction: interaction,
    );
  }
}

String encodeTouchTelemetry(List<TouchSample> samples) =>
    const JsonEncoder.withIndent('  ').convert({
      'version': touchTelemetryVersion,
      'samples': samples.map((s) => s.toJson()).toList(),
    });

/// Accepts `{version, samples}` or a bare array, sorted by time.
List<TouchSample> decodeTouchTelemetry(String source) {
  final Object? decoded;
  try {
    decoded = jsonDecode(source);
  } on FormatException {
    return const [];
  }
  final raw = decoded is Map ? decoded['samples'] : decoded;
  if (raw is! List) return const [];
  return raw.map(TouchSample.fromJson).whereType<TouchSample>().toList()
    ..sort((a, b) => a.timeMs.compareTo(b.timeMs));
}

String telemetryPathForVideo(String videoPath) => '$videoPath.cursor.json';
