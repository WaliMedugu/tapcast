// The eased target driven through the camera spring, baked into a lookup table.
import 'math_utils.dart';
import 'spring.dart';

const double _sampleStepMs = 1000 / 240;
const double _settledProgress = 0.999;
const int _maxCachedProfiles = 32;

class _TransitionProfile {
  _TransitionProfile(this.durationMs, this.samples);
  final double durationMs;
  final List<double> samples;
}

final Map<String, _TransitionProfile> _profiles = {};

_TransitionProfile _getProfile(double targetDurationMs, bool cinematic) {
  final key = '$targetDurationMs:$cinematic';
  final cached = _profiles[key];
  if (cached != null) return cached;

  final spring = SpringState(0)..initialized = true;
  final config = getZoomSpringConfig(smoothness: 0.5, cinematic: cinematic);
  final samples = <double>[0];
  final maxSamples = ((targetDurationMs + 3000) / _sampleStepMs).ceil();
  for (var frame = 1; frame <= maxSamples; frame++) {
    final timeMs = frame * _sampleStepMs;
    final value = stepSpringValue(
      spring,
      easeOutZoom(timeMs / targetDurationMs),
      _sampleStepMs,
      config,
    );
    samples.add(value);
    if (timeMs >= targetDurationMs && value >= _settledProgress) break;
  }
  final finalValue = samples.last;
  final profile = _TransitionProfile(
    (samples.length - 1) * _sampleStepMs,
    samples.map((v) => clamp01(v / finalValue)).toList(growable: false),
  );
  if (_profiles.length >= _maxCachedProfiles) {
    _profiles.remove(_profiles.keys.first);
  }
  _profiles[key] = profile;
  return profile;
}

/// Full length of the transition including spring settling.
double getZoomTransitionDurationMs(double targetDurationMs,
        {bool cinematic = false}) =>
    _getProfile(targetDurationMs, cinematic).durationMs;

/// Time until the transition visibly completes (reaches 99%).
double getZoomTransitionVisibleDurationMs(double targetDurationMs,
    {bool cinematic = false}) {
  final samples = _getProfile(targetDurationMs, cinematic).samples;
  final index = samples.indexWhere((v) => v >= 0.99);
  final before = samples[index - 1];
  final fraction = (0.99 - before) / (samples[index] - before);
  return (index - 1 + fraction) * _sampleStepMs;
}

/// Progress 0..1 through the transition → eased value 0..1.
double sampleZoomTransition(double progress, double targetDurationMs,
    {bool cinematic = false}) {
  if (progress <= 0) return 0;
  if (progress >= 1) return 1;
  final samples = _getProfile(targetDurationMs, cinematic).samples;
  final index = progress * (samples.length - 1);
  final before = index.floor();
  return samples[before] + (samples[before + 1] - samples[before]) * (index - before);
}
