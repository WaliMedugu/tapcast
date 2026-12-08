// Motion presets: how fast zooms ease in and out.

enum MotionPresetId { focused, cinematic }

class MotionPreset {
  const MotionPreset({
    required this.id,
    required this.label,
    required this.zoomInDurationMs,
    required this.zoomOutDurationMs,
  });

  final MotionPresetId id;
  final String label;
  final double zoomInDurationMs;
  final double zoomOutDurationMs;
}

const double _regularZoomMs = 200;
const double _smoothMotionSpeed = 0.7;

const Map<MotionPresetId, MotionPreset> motionPresets = {
  MotionPresetId.focused: MotionPreset(
    id: MotionPresetId.focused,
    label: 'Focused',
    zoomInDurationMs: _regularZoomMs,
    zoomOutDurationMs: _regularZoomMs / 0.7,
  ),
  MotionPresetId.cinematic: MotionPreset(
    id: MotionPresetId.cinematic,
    label: 'Cinematic',
    zoomInDurationMs: _regularZoomMs / _smoothMotionSpeed,
    zoomOutDurationMs:
        _regularZoomMs / (_smoothMotionSpeed * _smoothMotionSpeed),
  ),
};

const MotionPreset defaultMotionPreset = MotionPreset(
  id: MotionPresetId.focused,
  label: 'Focused',
  zoomInDurationMs: _regularZoomMs,
  zoomOutDurationMs: _regularZoomMs / 0.7,
);

/// Fallbacks used only when a duration is missing.
const double fallbackZoomInDurationMs = 1522.575;
const double fallbackZoomOutDurationMs = 1015.05;
const double defaultConnectedZoomGapMs = 500;
const double defaultConnectedZoomDurationMs = 1000;

bool isCinematicZoomMotion(double? zoomInMs, double? zoomOutMs) {
  final preset = motionPresets[MotionPresetId.cinematic]!;
  return zoomInMs == preset.zoomInDurationMs &&
      zoomOutMs == preset.zoomOutDurationMs;
}

MotionPresetId? matchMotionPreset(double zoomInMs, double zoomOutMs) {
  for (final preset in motionPresets.values) {
    if (preset.zoomInDurationMs == zoomInMs &&
        preset.zoomOutDurationMs == zoomOutMs) {
      return preset.id;
    }
  }
  return null;
}
