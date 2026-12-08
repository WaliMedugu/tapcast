// Clip model: kept segments of the recording on the edited timeline.
// Clips (kept segments) are the source of truth; trims are derived from them.
import 'dart:math' as math;

class ClipRegion {
  const ClipRegion({
    required this.id,
    required this.startMs,
    required this.endMs,
    this.sourceStartMs,
    this.speed = 1,
    this.muted = false,
    this.volume = 1,
  });

  final String id;

  /// Where the clip sits on the output timeline.
  final int startMs;
  final int endMs;

  /// Where the clip reads from in the recording. Defaults to [startMs].
  final int? sourceStartMs;
  final double speed;
  final bool muted;

  /// 0..2, applied on top of [muted].
  final double volume;

  double get safeSpeed => speed.isFinite && speed > 0 ? speed : 1;

  int get sourceStart => sourceStartMs ?? startMs;

  int get sourceEnd =>
      (sourceStart + math.max(0, endMs - startMs) * safeSpeed).round();

  ClipRegion copyWith({
    String? id,
    int? startMs,
    int? endMs,
    int? sourceStartMs,
    double? speed,
    bool? muted,
    double? volume,
  }) =>
      ClipRegion(
        id: id ?? this.id,
        startMs: startMs ?? this.startMs,
        endMs: endMs ?? this.endMs,
        sourceStartMs: sourceStartMs ?? this.sourceStartMs,
        speed: speed ?? this.speed,
        muted: muted ?? this.muted,
        volume: volume ?? this.volume,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'startMs': startMs,
        'endMs': endMs,
        if (sourceStartMs != null) 'sourceStartMs': sourceStartMs,
        'speed': speed,
        if (muted) 'muted': true,
        if (volume != 1) 'volume': volume,
      };

  static ClipRegion? fromJson(Object? json) {
    if (json is! Map || json['id'] is! String) return null;
    final start = json['startMs'];
    final end = json['endMs'];
    if (start is! num || end is! num || !start.isFinite || !end.isFinite) return null;
    final s = math.max(0, start.round());
    final e = end.round();
    if (e <= s) return null;
    final source = json['sourceStartMs'];
    final speed = json['speed'];
    final volume = json['volume'];
    return ClipRegion(
      id: json['id'] as String,
      startMs: s,
      endMs: e,
      sourceStartMs: source is num && source.isFinite ? source.round() : null,
      speed: speed is num && speed.isFinite && speed > 0 ? speed.toDouble() : 1,
      muted: json['muted'] == true,
      volume: volume is num && volume.isFinite ? volume.toDouble().clamp(0.0, 2.0) : 1,
    );
  }
}

class TrimRegion {
  const TrimRegion(this.id, this.startMs, this.endMs);
  final String id;
  final int startMs;
  final int endMs;
}

List<ClipRegion> sortClips(List<ClipRegion> clips) =>
    [...clips]..sort((a, b) => a.startMs.compareTo(b.startMs));

int getTimelineDurationMs(List<ClipRegion> clips, int sourceDurationMs) {
  if (clips.isEmpty) return math.max(0, sourceDurationMs);
  return clips.fold(0, (d, c) => math.max(d, math.max(0, c.endMs)));
}

int _nearestBoundary(int timeMs, List<ClipRegion> clips, bool fromTimeline) {
  var nearest = timeMs;
  var nearestDistance = double.infinity;
  for (final clip in clips) {
    final boundaries = [
      (clip.startMs, clip.sourceStart),
      (clip.endMs, clip.sourceEnd),
    ];
    for (final (timeline, source) in boundaries) {
      final input = fromTimeline ? timeline : source;
      final distance = (timeMs - input).abs().toDouble();
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearest = fromTimeline ? source : timeline;
      }
    }
  }
  return nearest;
}

int mapTimelineToSource(num timeMs, List<ClipRegion> clips) {
  final rounded = timeMs.round();
  final sorted = sortClips(clips);
  for (final clip in sorted) {
    if (timeMs < clip.startMs || timeMs >= clip.endMs) continue;
    return (clip.sourceStart + (rounded - clip.startMs) * clip.safeSpeed).round();
  }
  if (sorted.isEmpty) return rounded;
  return _nearestBoundary(rounded, sorted, true);
}

int mapSourceToTimeline(num timeMs, List<ClipRegion> clips) {
  final rounded = timeMs.round();
  final sorted = sortClips(clips);
  for (final clip in sorted) {
    if (timeMs < clip.sourceStart || timeMs >= clip.sourceEnd) continue;
    return (clip.startMs + (rounded - clip.sourceStart) / clip.safeSpeed).round();
  }
  if (sorted.isEmpty) return rounded;
  return _nearestBoundary(rounded, sorted, false);
}

ClipRegion? findClipAt(num timelineMs, List<ClipRegion> clips) {
  for (final clip in sortClips(clips)) {
    if (timelineMs >= clip.startMs && timelineMs < clip.endMs) return clip;
  }
  return null;
}

/// Source ranges no clip covers become trims.
List<TrimRegion> clipsToTrims(List<ClipRegion> clips, int totalDurationMs) {
  if (clips.isEmpty) return const [];
  final spans = clips
      .map((c) => (start: c.sourceStart, end: c.sourceEnd))
      .where((s) => s.end > s.start)
      .toList()
    ..sort((a, b) => a.start.compareTo(b.start));
  final trims = <TrimRegion>[];
  var cursor = 0;
  var id = 1;
  for (final span in spans) {
    if (span.start > cursor) trims.add(TrimRegion('trim-gap-${id++}', cursor, span.start));
    cursor = math.max(cursor, span.end);
  }
  if (cursor < totalDurationMs) {
    trims.add(TrimRegion('trim-gap-${id++}', cursor, totalDurationMs));
  }
  return trims;
}

/// Closes gaps so clips play back to back, keeping each clip's source in-point.
List<ClipRegion> closeClipGaps(List<ClipRegion> clips) {
  var cursor = 0;
  return [
    for (final clip in sortClips(clips))
      () {
        final length = clip.endMs - clip.startMs;
        final moved = clip.copyWith(
          startMs: cursor,
          endMs: cursor + length,
          sourceStartMs: clip.sourceStart,
        );
        cursor += length;
        return moved;
      }(),
  ];
}
