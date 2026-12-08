// Decides which zoom region drives the camera at a given time, and how strongly.
import 'dart:math' as math;

import '../model/crop_region.dart';
import '../model/zoom_region.dart';
import 'math_utils.dart';
import 'motion_presets.dart';
import 'zoom_transition.dart';

class ZoomTimingOptions {
  const ZoomTimingOptions({
    this.zoomInDurationMs,
    this.zoomOutDurationMs,
    this.connectZooms = true,
    this.connectedZoomGapMs,
    this.connectedZoomDurationMs,
    this.sourceCrop,
  });

  final double? zoomInDurationMs;
  final double? zoomOutDurationMs;
  final bool connectZooms;
  final double? connectedZoomGapMs;
  final double? connectedZoomDurationMs;
  final CropRegion? sourceCrop;

  bool get cinematic =>
      isCinematicZoomMotion(zoomInDurationMs, zoomOutDurationMs);

  double get zoomInTarget =>
      _positiveDuration(zoomInDurationMs, fallbackZoomInDurationMs);
  double get zoomOutTarget =>
      _positiveDuration(zoomOutDurationMs, fallbackZoomOutDurationMs);
}

double _positiveDuration(double? value, double fallback) =>
    value != null && value.isFinite ? math.max(1, value) : fallback;

/// Spring-settled entry and exit lengths, measured from the region edges.
/// Transition clocks are independent; short blocks overlap their ramps.
({double zoomInEnd, double zoomOutStart}) getZoomRegionTiming(
  int startMs,
  int endMs,
  ZoomTimingOptions options,
) {
  final inMs = getZoomTransitionDurationMs(options.zoomInTarget,
      cinematic: options.cinematic);
  final outMs = getZoomTransitionDurationMs(options.zoomOutTarget,
      cinematic: options.cinematic);
  return (zoomInEnd: startMs + inMs, zoomOutStart: endMs - outMs);
}

/// How far into its zoom a region is at [timeMs]: 0 = not zoomed, 1 = fully zoomed.
double computeRegionStrength(
  int startMs,
  int endMs,
  double timeMs,
  ZoomTimingOptions options,
) {
  if (timeMs <= startMs || timeMs >= endMs) return 0;
  final timing = getZoomRegionTiming(startMs, endMs, options);
  // Entry and exit run on independent clocks; on short blocks they overlap.
  final entry = sampleZoomTransition(
    (timeMs - startMs) / (timing.zoomInEnd - startMs),
    options.zoomInTarget,
    cinematic: options.cinematic,
  );
  final exit = sampleZoomTransition(
    (timeMs - timing.zoomOutStart) / (endMs - timing.zoomOutStart),
    options.zoomOutTarget,
    cinematic: options.cinematic,
  );
  return entry * (1 - exit);
}

/// A connected destination must arrive before its final release can start.
double getConnectedZoomEndMs(ZoomRegion region, ZoomTimingOptions options) {
  final exitMs = getZoomTransitionDurationMs(options.zoomOutTarget,
      cinematic: options.cinematic);
  return math.max(region.endMs.toDouble(), region.startMs + exitMs);
}

class _ConnectedPair {
  _ConnectedPair(this.current, this.next, this.transitionStart, this.transitionEnd);
  final ZoomRegion current;
  final ZoomRegion next;
  final double transitionStart;
  final double transitionEnd;
}

class ZoomCameraTarget {
  const ZoomCameraTarget({
    required this.region,
    required this.strength,
    required this.zoomingOut,
    this.blendedScale,
  });

  /// Active region with its focus resolved into the viewport and clamped.
  final ZoomRegion? region;
  final double strength;
  final bool zoomingOut;

  /// Set while panning between two connected regions.
  final double? blendedScale;

  double get scale => blendedScale ?? region?.scale ?? 1;

  static const none =
      ZoomCameraTarget(region: null, strength: 0, zoomingOut: false);
}

ZoomFocus _resolvedFocus(ZoomRegion region, double scale, CropRegion? crop) =>
    clampFocusToScale(projectFocusToViewport(region, crop), scale);

List<_ConnectedPair> _connectedPairs(
    List<ZoomRegion> regions, ZoomTimingOptions options) {
  final sorted = [...regions]..sort((a, b) => a.startMs.compareTo(b.startMs));
  final pairs = <_ConnectedPair>[];
  final gapLimit = options.connectedZoomGapMs != null &&
          options.connectedZoomGapMs!.isFinite
      ? clampDouble(options.connectedZoomGapMs!, 0, defaultConnectedZoomGapMs)
      : defaultConnectedZoomGapMs;
  final targetDurationMs = _positiveDuration(
      options.connectedZoomDurationMs, defaultConnectedZoomDurationMs);

  for (var i = sorted.length - 2; i >= 0; i--) {
    final current = sorted[i];
    final next = sorted[i + 1];
    final gapMs = next.startMs - current.endMs;
    if (gapMs < 0 ||
        gapMs > gapLimit ||
        current.endMs <= current.startMs ||
        next.endMs <= next.startMs) {
      continue;
    }
    final following = i + 2 < sorted.length ? sorted[i + 2] : null;
    final destinationEnd = getConnectedZoomEndMs(next, options);
    if (destinationEnd > next.endMs &&
        following != null &&
        following.endMs > following.startMs &&
        following.startMs < destinationEnd &&
        !pairs.any((p) => p.current.id == next.id)) {
      // A later block leaves no room for this zoom's connected exit.
      continue;
    }
    final transitionEnd =
        math.min(next.startMs.toDouble(), current.endMs + targetDurationMs);
    final transitionStart = gapMs == 0
        ? math.max(current.startMs.toDouble(), transitionEnd - targetDurationMs)
        : current.endMs.toDouble();
    if (transitionEnd <= transitionStart) continue;
    pairs.add(_ConnectedPair(current, next, transitionStart, transitionEnd));
  }
  return pairs;
}

/// A chain of connected regions shares one in/out envelope.
({int startMs, int endMs}) _chainBounds(
    ZoomRegion region, List<_ConnectedPair> pairs, ZoomTimingOptions options) {
  var first = region;
  var last = region;
  for (var i = 0; i < pairs.length; i++) {
    final incoming = pairs.where((p) => p.next.id == first.id).firstOrNull;
    if (incoming == null) break;
    first = incoming.current;
  }
  for (var i = 0; i < pairs.length; i++) {
    final outgoing = pairs.where((p) => p.current.id == last.id).firstOrNull;
    if (outgoing == null) break;
    last = outgoing.next;
  }
  return (
    startMs: first.startMs,
    endMs: first.id == last.id
        ? last.endMs
        : getConnectedZoomEndMs(last, options).round(),
  );
}

({double strength, bool zoomingOut}) _sampleEnvelope(ZoomRegion region,
    double timeMs, List<_ConnectedPair> pairs, ZoomTimingOptions options) {
  final chain = _chainBounds(region, pairs, options);
  final strength =
      computeRegionStrength(chain.startMs, chain.endMs, timeMs, options);
  return (
    strength: strength,
    zoomingOut: strength > 0 &&
        computeRegionStrength(chain.startMs, chain.endMs, timeMs + 0.5, options) <
            computeRegionStrength(
                chain.startMs, chain.endMs, timeMs - 0.5, options),
  );
}

ZoomCameraTarget? _activeRegion(List<ZoomRegion> regions, double timeMs,
    List<_ConnectedPair> pairs, ZoomTimingOptions options) {
  ZoomRegion? best;
  var bestStrength = 0.0;
  var bestZoomingOut = false;

  for (final region in regions) {
    final incoming = pairs.where((p) => p.next.id == region.id).firstOrNull;
    final activeStart = incoming?.transitionEnd ?? region.startMs.toDouble();
    final activeEnd = incoming != null && !pairs.any((p) => p.current.id == region.id)
        ? getConnectedZoomEndMs(region, options)
        : region.endMs.toDouble();
    if (timeMs < activeStart || timeMs >= activeEnd) continue;
    final envelope = _sampleEnvelope(region, timeMs, pairs, options);
    if (envelope.strength <= 0) continue;
    // Highest strength wins; ties go to the later region.
    if (best == null ||
        envelope.strength > bestStrength ||
        (envelope.strength == bestStrength && region.startMs > best.startMs)) {
      best = region;
      bestStrength = envelope.strength;
      bestZoomingOut = envelope.zoomingOut;
    }
  }

  if (best == null) return null;
  return ZoomCameraTarget(
    region: best.copyWith(
      focus: _resolvedFocus(best, best.scale, options.sourceCrop),
      focusSpace: FocusSpace.viewport,
    ),
    strength: bestStrength,
    zoomingOut: bestZoomingOut,
  );
}

ZoomCameraTarget? _connectedTransition(
    double timeMs, List<_ConnectedPair> pairs, ZoomTimingOptions options) {
  for (final pair in pairs) {
    if (timeMs < pair.transitionStart || timeMs >= pair.transitionEnd) continue;
    final startScale = pair.current.scale;
    final endScale = pair.next.scale;
    final progress = easeOutZoom((timeMs - pair.transitionStart) /
        (pair.transitionEnd - pair.transitionStart));
    final startFocus = _resolvedFocus(pair.current, startScale, options.sourceCrop);
    final endFocus = _resolvedFocus(pair.next, endScale, options.sourceCrop);
    final scale = startScale + (endScale - startScale) * progress;
    final envelope = _sampleEnvelope(pair.current, timeMs, pairs, options);
    return ZoomCameraTarget(
      region: pair.next.copyWith(
        focus: clampFocusToScale(
          ZoomFocus(
            startFocus.cx + (endFocus.cx - startFocus.cx) * progress,
            startFocus.cy + (endFocus.cy - startFocus.cy) * progress,
          ),
          scale,
        ),
        focusSpace: FocusSpace.viewport,
      ),
      strength: envelope.strength,
      zoomingOut: envelope.zoomingOut,
      blendedScale: scale,
    );
  }
  return null;
}

ZoomCameraTarget findDominantRegion(
  List<ZoomRegion> regions,
  double timeMs, [
  ZoomTimingOptions options = const ZoomTimingOptions(),
]) {
  final pairs =
      options.connectZooms ? _connectedPairs(regions, options) : <_ConnectedPair>[];
  if (options.connectZooms) {
    final transition = _connectedTransition(timeMs, pairs, options);
    if (transition != null) return transition;
  }
  return _activeRegion(regions, timeMs, pairs, options) ?? ZoomCameraTarget.none;
}

/// Translate/scale to apply to the video layer.
({double scale, double x, double y}) computeZoomTransform({
  required double stageWidth,
  required double stageHeight,
  required double maskX,
  required double maskY,
  required double maskWidth,
  required double maskHeight,
  required double zoomScale,
  required double progress,
  required double focusX,
  required double focusY,
}) {
  if (stageWidth <= 0 || stageHeight <= 0 || maskWidth <= 0 || maskHeight <= 0) {
    return (scale: 1, x: 0, y: 0);
  }
  final p = clamp01(progress);
  final focusPxX = maskX + focusX * maskWidth;
  final focusPxY = maskY + focusY * maskHeight;
  final scale = 1 + (zoomScale - 1) * p;
  final finalX = stageWidth / 2 - focusPxX * zoomScale;
  final finalY = stageHeight / 2 - focusPxY * zoomScale;
  return (scale: scale, x: finalX * p, y: finalY * p);
}
