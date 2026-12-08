// Zoom regions, depth levels and focus clamping.
import '../motion/math_utils.dart';
import 'crop_region.dart';

/// Normalized 0..1 point.
class ZoomFocus {
  const ZoomFocus(this.cx, this.cy);
  final double cx;
  final double cy;

  static const center = ZoomFocus(0.5, 0.5);

  Map<String, dynamic> toJson() => {'cx': cx, 'cy': cy};

  factory ZoomFocus.fromJson(Object? json) {
    if (json is! Map) return center;
    double read(Object? v) => v is num && v.isFinite ? clamp01(v.toDouble()) : 0.5;
    return ZoomFocus(read(json['cx']), read(json['cy']));
  }

  @override
  bool operator ==(Object other) =>
      other is ZoomFocus && other.cx == cx && other.cy == cy;

  @override
  int get hashCode => Object.hash(cx, cy);

  @override
  String toString() => 'ZoomFocus($cx, $cy)';
}

/// Depth 1..6.
const Map<int, double> zoomDepthScales = {
  1: 1.25,
  2: 1.5,
  3: 1.8,
  4: 2.2,
  5: 3.5,
  6: 5.0,
};
const int defaultZoomDepth = 3;
const int defaultAutoZoomDepth = defaultZoomDepth;

double scaleForDepth(int depth) =>
    zoomDepthScales[depth] ?? zoomDepthScales[defaultZoomDepth]!;

/// Taps are recorded in source coordinates; editor-picked targets in the cropped viewport.
enum FocusSpace { source, viewport }

/// "auto" follows the touch point, "manual" holds a fixed focus.
enum ZoomMode { auto, manual }

class ZoomRegion {
  const ZoomRegion({
    required this.id,
    required this.startMs,
    required this.endMs,
    this.depth = defaultZoomDepth,
    this.focus = ZoomFocus.center,
    this.focusSpace,
    this.mode,
  });

  final String id;

  /// Start and end on the edited output timeline, not the source.
  final int startMs;
  final int endMs;
  final int depth;
  final ZoomFocus focus;
  final FocusSpace? focusSpace;
  final ZoomMode? mode;

  double get scale => scaleForDepth(depth);

  FocusSpace get resolvedFocusSpace =>
      focusSpace ??
      (mode == ZoomMode.manual ? FocusSpace.viewport : FocusSpace.source);

  ZoomRegion copyWith({
    int? startMs,
    int? endMs,
    int? depth,
    ZoomFocus? focus,
    FocusSpace? focusSpace,
    ZoomMode? mode,
  }) =>
      ZoomRegion(
        id: id,
        startMs: startMs ?? this.startMs,
        endMs: endMs ?? this.endMs,
        depth: depth ?? this.depth,
        focus: focus ?? this.focus,
        focusSpace: focusSpace ?? this.focusSpace,
        mode: mode ?? this.mode,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'startMs': startMs,
        'endMs': endMs,
        'depth': depth,
        'focus': focus.toJson(),
        if (focusSpace != null) 'focusSpace': focusSpace!.name,
        if (mode != null) 'mode': mode!.name,
      };

  /// Normalised: whole ms, start >= 0, end >= start + 1.
  static ZoomRegion? fromJson(Object? json) {
    if (json is! Map || json['id'] is! String) return null;
    final rawStart = json['startMs'];
    final start = rawStart is num && rawStart.isFinite
        ? rawStart.round().clamp(0, 1 << 52)
        : 0;
    final rawEnd = json['endMs'];
    final end = rawEnd is num && rawEnd.isFinite ? rawEnd.round() : start + 1000;
    final rawDepth = json['depth'];
    final depth = rawDepth is int && zoomDepthScales.containsKey(rawDepth)
        ? rawDepth
        : defaultZoomDepth;
    return ZoomRegion(
      id: json['id'] as String,
      startMs: start,
      endMs: end < start + 1 ? start + 1 : end,
      depth: depth,
      focus: ZoomFocus.fromJson(json['focus']),
      focusSpace: FocusSpace.values.asNameMap()[json['focusSpace']],
      mode: ZoomMode.values.asNameMap()[json['mode']],
    );
  }
}

/// Keeps the visible window inside the frame at [zoomScale].
ZoomFocus clampFocusToScale(ZoomFocus focus, double zoomScale) {
  final margin = 1 / (2 * zoomScale);
  return ZoomFocus(
    clampDouble(clamp01(focus.cx), margin, 1 - margin),
    clampDouble(clamp01(focus.cy), margin, 1 - margin),
  );
}

/// Source-space points are re-expressed relative to the crop.
ZoomFocus projectFocusToViewport(ZoomRegion region, CropRegion? crop) {
  if (region.resolvedFocusSpace == FocusSpace.viewport || crop == null) {
    return region.focus;
  }
  if (crop.width <= 0 || crop.height <= 0) return region.focus;
  return ZoomFocus(
    (region.focus.cx - crop.x) / crop.width,
    (region.focus.cy - crop.y) / crop.height,
  );
}
