// Auto-zoom: turns recorded taps into zoom regions (clusters, lead-in, hold, exit).
import 'dart:math' as math;

import '../model/clip_region.dart';
import '../model/touch_telemetry.dart';
import '../model/zoom_region.dart';
import 'zoom_region_utils.dart';
import 'zoom_transition.dart';

/// Max gap between taps before they split into separate zoom clusters.
const int clickClusterMergeGapMs = 2500;
const int autoZoomLeadInMs = 1000;

const int _doubleTapMaxGapMs = 450;
const double _doubleTapMaxDistance = 0.035;
const int _dragMinDurationMs = 200;
const double _dragMinDistance = 0.03;

enum TapKind { tap, doubleTap, drag }

class TapCandidate {
  const TapCandidate({
    required this.timeMs,
    required this.endTimeMs,
    required this.focus,
    required this.strength,
    required this.kind,
  });

  final int timeMs;
  final int endTimeMs;
  final ZoomFocus focus;
  final int strength;
  final TapKind kind;

  TapCandidate shifted(int timeMs, int endTimeMs) => TapCandidate(
      timeMs: timeMs, endTimeMs: endTimeMs, focus: focus, strength: strength, kind: kind);
}

class SuggestedZoom {
  const SuggestedZoom(this.start, this.end, this.focus);
  final int start;
  final int end;
  final ZoomFocus focus;
}

enum SuggestionStatus { ok, noTelemetry, noInteractions, noSlots }

class SuggestionResult {
  const SuggestionResult(this.status, this.suggestions);
  final SuggestionStatus status;
  final List<SuggestedZoom> suggestions;
}

/// Pairs each finger-down with its finger-up. Strengths rank
/// ranking: double-click 1500 > text-selection drag 1300 > plain click 900.
List<TapCandidate> detectTapCandidates(List<TouchSample> samples, int recordingEndMs) {
  final candidates = <TapCandidate>[];
  TouchSample? down;
  var maxDistance = 0.0;

  void finish(int endMs) {
    final d = down!;
    final isDrag = endMs - d.timeMs >= _dragMinDurationMs && maxDistance > _dragMinDistance;
    var kind = isDrag ? TapKind.drag : TapKind.tap;
    final previous = candidates.lastOrNull;
    if (!isDrag &&
        previous != null &&
        previous.kind == TapKind.tap &&
        d.timeMs - previous.endTimeMs <= _doubleTapMaxGapMs &&
        _distance(previous.focus, ZoomFocus(d.cx, d.cy)) <= _doubleTapMaxDistance) {
      kind = TapKind.doubleTap;
    }
    candidates.add(TapCandidate(
      timeMs: d.timeMs,
      endTimeMs: endMs,
      focus: ZoomFocus(d.cx, d.cy),
      strength: switch (kind) {
        TapKind.doubleTap => 1500,
        TapKind.drag => 1300,
        TapKind.tap => 900,
      },
      kind: kind,
    ));
    down = null;
    maxDistance = 0;
  }

  for (final sample in samples) {
    switch (sample.interaction) {
      case TouchInteraction.click:
        if (down != null) finish(sample.timeMs);
        down = sample;
      case TouchInteraction.move:
        if (down != null) {
          maxDistance = math.max(
              maxDistance, _distance(ZoomFocus(down!.cx, down!.cy), ZoomFocus(sample.cx, sample.cy)));
        }
      case TouchInteraction.mouseup:
        if (down != null) finish(sample.timeMs);
      case TouchInteraction.manualZoom:
        break;
    }
  }
  if (down != null) finish(recordingEndMs);
  return candidates;
}

double _distance(ZoomFocus a, ZoomFocus b) =>
    math.sqrt(math.pow(a.cx - b.cx, 2) + math.pow(a.cy - b.cy, 2));

class _Cluster {
  _Cluster(TapCandidate tap)
      : firstMs = tap.timeMs,
        lastMs = tap.timeMs,
        releaseMs = tap.endTimeMs,
        strongest = tap;
  final int firstMs;
  int lastMs;
  int releaseMs;
  TapCandidate strongest;
}

/// Group nearby taps and keep the strongest one as the focus.
List<_Cluster> _buildClusters(List<TapCandidate> taps) {
  final clusters = <_Cluster>[];
  for (final tap in [...taps]..sort((a, b) => a.timeMs.compareTo(b.timeMs))) {
    final cluster = clusters.lastOrNull;
    if (cluster == null || tap.timeMs - cluster.releaseMs > clickClusterMergeGapMs) {
      clusters.add(_Cluster(tap));
      continue;
    }
    cluster
      ..lastMs = tap.timeMs
      ..releaseMs = math.max(cluster.releaseMs, tap.endTimeMs);
    if (tap.strength > cluster.strongest.strength) cluster.strongest = tap;
  }
  return clusters;
}

/// Spring-settled entry/exit lengths for the current motion preset.
({double zoomInDurationMs, double entryMs, double exitMs}) zoomPresentationTiming(
    ZoomTimingOptions options) {
  return (
    zoomInDurationMs: options.zoomInTarget,
    entryMs: getZoomTransitionDurationMs(options.zoomInTarget, cinematic: options.cinematic),
    exitMs: getZoomTransitionDurationMs(options.zoomOutTarget, cinematic: options.cinematic),
  );
}

SuggestionResult buildTapZoomSuggestions({
  required List<TouchSample> telemetry,
  required int totalMs,
  List<ClipRegion> clips = const [],
  List<({int start, int end})> reservedSpans = const [],
  ZoomTimingOptions motion = const ZoomTimingOptions(),
}) {
  if (totalMs <= 0) return const SuggestionResult(SuggestionStatus.noSlots, []);
  if (telemetry.isEmpty) return const SuggestionResult(SuggestionStatus.noTelemetry, []);

  final recordingEndMs = clips.isEmpty
      ? totalMs
      : math.max(telemetry.last.timeMs, clips.map((c) => c.sourceEnd).reduce(math.max));
  final taps = detectTapCandidates(telemetry, recordingEndMs);
  if (taps.isEmpty) return const SuggestionResult(SuggestionStatus.noInteractions, []);

  // Telemetry is in recording time; zooms live on the edited timeline.
  // Project each kept source range separately so removed taps never snap onto a cut.
  final groups = clips.isEmpty
      ? [(candidates: taps, start: 0, end: totalMs)]
      : [
          for (final clip in sortClips(clips))
            (
              candidates: [
                for (final tap in taps)
                  if (!(tap.timeMs >= clip.sourceEnd ||
                      tap.endTimeMs < clip.sourceStart ||
                      (tap.endTimeMs == clip.sourceStart && tap.timeMs < clip.sourceStart)))
                    tap.shifted(
                      (clip.startMs +
                              (math.max(tap.timeMs, clip.sourceStart) - clip.sourceStart) /
                                  clip.safeSpeed)
                          .round(),
                      (clip.startMs +
                              (math.min(tap.endTimeMs, clip.sourceEnd) - clip.sourceStart) /
                                  clip.safeSpeed)
                          .round(),
                    ),
              ],
              start: math.max(0, clip.startMs),
              end: math.min(totalMs, clip.endMs),
            ),
        ];
  if (!groups.any((g) => g.candidates.isNotEmpty)) {
    return const SuggestionResult(SuggestionStatus.noInteractions, []);
  }

  final timing = zoomPresentationTiming(motion);
  final leadInMs = math.max(autoZoomLeadInMs.toDouble(), timing.entryMs);
  final suggestions = <SuggestedZoom>[];

  for (final group in groups) {
    final clusters = _buildClusters(group.candidates)
        .where((c) => !reservedSpans.any((s) => c.firstMs < s.end && c.releaseMs >= s.start))
        .toList();
    for (var i = 0; i < clusters.length; i++) {
      final c = clusters[i];
      final holdUntil = math.max(c.lastMs + timing.zoomInDurationMs, c.releaseMs.toDouble());
      final previousEnd = suggestions.lastOrNull?.end ?? 0;
      var start = math.max(
          math.max(group.start.toDouble(), (c.firstMs - leadInMs).floorToDouble()),
          previousEnd.toDouble());
      var end = math.min(group.end.toDouble(), (holdUntil + timing.exitMs).ceilToDouble());
      for (final span in reservedSpans) {
        if (span.end <= c.firstMs) start = math.max(start, span.end.toDouble());
        if (span.start > c.releaseMs) end = math.min(end, span.start.toDouble());
      }
      // Give this exit room while leaving a lead-in for the next tap.
      if (i + 1 < clusters.length) {
        end = math.min(end,
            math.max(c.releaseMs.toDouble(), (clusters[i + 1].firstMs - leadInMs).floorToDouble()));
      }
      final s = start.ceil();
      final e = end.floor();
      if (e <= s) continue;
      suggestions.add(SuggestedZoom(s, e, c.strongest.focus));
    }
  }

  if (suggestions.isEmpty) return const SuggestionResult(SuggestionStatus.noSlots, []);
  suggestions.sort((a, b) => a.start.compareTo(b.start));
  return SuggestionResult(SuggestionStatus.ok, suggestions);
}

/// Zoom markers placed during recording take priority over tap suggestions.
/// Each marker becomes [t, min(t + 1000, nextMarker, total)].
List<SuggestedZoom> buildManualMarkerZooms(List<TouchSample> telemetry, int totalMs) {
  final markers = telemetry.where((s) => s.interaction == TouchInteraction.manualZoom).toList();
  return [
    for (var i = 0; i < markers.length; i++)
      if (markers[i].timeMs < totalMs)
        SuggestedZoom(
          markers[i].timeMs,
          [markers[i].timeMs + 1000, if (i + 1 < markers.length) markers[i + 1].timeMs, totalMs]
              .reduce(math.min),
          ZoomFocus(markers[i].cx, markers[i].cy),
        ),
  ].where((z) => z.end > z.start).toList();
}

ZoomRegion suggestionToRegion(SuggestedZoom s, String id) => ZoomRegion(
      id: id,
      startMs: s.start,
      endMs: s.end,
      depth: defaultAutoZoomDepth,
      focus: s.focus,
      focusSpace: FocusSpace.source,
      mode: ZoomMode.auto,
    );
