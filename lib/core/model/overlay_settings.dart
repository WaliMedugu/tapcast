// Touch (pointer / tap effect) and webcam overlay settings.
import '../motion/math_utils.dart';

enum TapEffect { none, ripple, spotlight, echo, burst }

/// Pointer looks. Original vector drawings.
enum PointerStyle { touch, classic, inverted, minimal }

const List<String> tapEffectColors = [
  '#9CA3AF', '#FFFFFF', '#2563EB', '#EF4444', '#F59E0B',
  '#22C55E', '#A855F7', '#EC4899', '#14B8A6', '#F97316',
];

double _num(Map m, String k, double fallback, double min, double max) {
  final v = m[k];
  return v is num && v.isFinite ? clampDouble(v.toDouble(), min, max) : fallback;
}

class TouchSettings {
  const TouchSettings({
    this.showPointer = false,
    this.pointerStyle = PointerStyle.touch,
    this.pointerSize = 2.5,
    this.effect = TapEffect.ripple,
    this.effectColor = '#FFFFFF',
    this.effectScale = 1,
    this.effectOpacity = 1,
    this.effectDurationMs = 600,
    this.clickBounce = 2.5,
    this.clickBounceDurationMs = 230,
    this.hideWhenIdle = true,
  });

  final bool showPointer;
  final PointerStyle pointerStyle;
  final double pointerSize;
  final TapEffect effect;
  final String effectColor;
  final double effectScale;
  final double effectOpacity;
  final double effectDurationMs;
  final double clickBounce;
  final double clickBounceDurationMs;
  final bool hideWhenIdle;

  bool get anything => showPointer || effect != TapEffect.none;

  TouchSettings copyWith({
    bool? showPointer,
    PointerStyle? pointerStyle,
    double? pointerSize,
    TapEffect? effect,
    String? effectColor,
    double? effectScale,
    double? effectOpacity,
    double? effectDurationMs,
    double? clickBounce,
    double? clickBounceDurationMs,
    bool? hideWhenIdle,
  }) =>
      TouchSettings(
        showPointer: showPointer ?? this.showPointer,
        pointerStyle: pointerStyle ?? this.pointerStyle,
        pointerSize: pointerSize ?? this.pointerSize,
        effect: effect ?? this.effect,
        effectColor: effectColor ?? this.effectColor,
        effectScale: effectScale ?? this.effectScale,
        effectOpacity: effectOpacity ?? this.effectOpacity,
        effectDurationMs: effectDurationMs ?? this.effectDurationMs,
        clickBounce: clickBounce ?? this.clickBounce,
        clickBounceDurationMs: clickBounceDurationMs ?? this.clickBounceDurationMs,
        hideWhenIdle: hideWhenIdle ?? this.hideWhenIdle,
      );

  /// Written into the project's `editor` object.
  Map<String, dynamic> toJson() => {
        'showCursor': showPointer,
        'cursorStyle': pointerStyle.name,
        'cursorSize': pointerSize,
        'cursorClickEffect': effect.name,
        'cursorClickEffectColor': effectColor,
        'cursorClickEffectScale': effectScale,
        'cursorClickEffectOpacity': effectOpacity,
        'cursorClickEffectDurationMs': effectDurationMs,
        'cursorClickBounce': clickBounce,
        'cursorClickBounceDuration': clickBounceDurationMs,
        'cursorIdleHide': {'enabled': hideWhenIdle},
      };

  factory TouchSettings.fromJson(Map m) {
    final idle = m['cursorIdleHide'];
    final color = m['cursorClickEffectColor'];
    return TouchSettings(
      showPointer: m['showCursor'] == true,
      pointerStyle: PointerStyle.values.asNameMap()[m['cursorStyle']] ?? PointerStyle.touch,
      pointerSize: _num(m, 'cursorSize', 2.5, 0.5, 10),
      effect: m.containsKey('cursorClickEffect')
          ? TapEffect.values.asNameMap()[m['cursorClickEffect']] ?? TapEffect.none
          : TapEffect.ripple,
      effectColor: color is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color) ? color : '#FFFFFF',
      effectScale: _num(m, 'cursorClickEffectScale', 1, 0.5, 2),
      effectOpacity: _num(m, 'cursorClickEffectOpacity', 1, 0, 1),
      effectDurationMs: _num(m, 'cursorClickEffectDurationMs', 600, 120, 1200),
      clickBounce: _num(m, 'cursorClickBounce', 2.5, 0, 5),
      clickBounceDurationMs: _num(m, 'cursorClickBounceDuration', 230, 60, 500),
      hideWhenIdle: idle is Map ? idle['enabled'] != false : true,
    );
  }
}

enum WebcamShape { circle, squircle, rectangle }

enum WebcamFrameStyle { standard, softBlur }

/// 3 x 3 grid positions; values are (x, y) fractions of the free space.
const Map<String, (double, double)> webcamPositions = {
  'top-left': (0, 0),
  'top-center': (0.5, 0),
  'top-right': (1, 0),
  'center-left': (0, 0.5),
  'center': (0.5, 0.5),
  'center-right': (1, 0.5),
  'bottom-left': (0, 1),
  'bottom-center': (0.5, 1),
  'bottom-right': (1, 1),
};

class WebcamSettings {
  const WebcamSettings({
    this.enabled = false,
    this.sourcePath,
    this.timeOffsetMs = 0,
    this.mirror = true,
    this.shape = WebcamShape.circle,
    this.frameStyle = WebcamFrameStyle.softBlur,
    this.position = 'bottom-right',
    this.positionX = 1,
    this.positionY = 1,
    this.size = 34,
    this.height = 34,
    this.reactToZoom = true,
    this.roundness = 20,
    this.shadow = 0.2,
    this.margin = 24,
  });

  final bool enabled;
  final String? sourcePath;
  final int timeOffsetMs;
  final bool mirror;
  final WebcamShape shape;
  final WebcamFrameStyle frameStyle;

  /// One of [webcamPositions] or 'custom'.
  final String position;
  final double positionX;
  final double positionY;

  /// Width (and height unless rectangle) as % of the canvas's short side.
  final double size;
  final double height;
  final bool reactToZoom;
  final double roundness;
  final double shadow;

  /// Pixels at a 1920-wide canvas.
  final double margin;

  bool get visible => enabled && sourcePath != null;

  (double, double) get anchor =>
      position == 'custom' ? (positionX, positionY) : (webcamPositions[position] ?? (1, 1));

  WebcamSettings copyWith({
    bool? enabled,
    String? sourcePath,
    int? timeOffsetMs,
    bool? mirror,
    WebcamShape? shape,
    WebcamFrameStyle? frameStyle,
    String? position,
    double? positionX,
    double? positionY,
    double? size,
    double? height,
    bool? reactToZoom,
    double? roundness,
    double? shadow,
    double? margin,
  }) =>
      WebcamSettings(
        enabled: enabled ?? this.enabled,
        sourcePath: sourcePath ?? this.sourcePath,
        timeOffsetMs: timeOffsetMs ?? this.timeOffsetMs,
        mirror: mirror ?? this.mirror,
        shape: shape ?? this.shape,
        frameStyle: frameStyle ?? this.frameStyle,
        position: position ?? this.position,
        positionX: positionX ?? this.positionX,
        positionY: positionY ?? this.positionY,
        size: size ?? this.size,
        height: height ?? this.height,
        reactToZoom: reactToZoom ?? this.reactToZoom,
        roundness: roundness ?? this.roundness,
        shadow: shadow ?? this.shadow,
        margin: margin ?? this.margin,
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'sourcePath': sourcePath,
        'timeOffsetMs': timeOffsetMs,
        'mirror': mirror,
        'shape': shape.name,
        'previewFrame': frameStyle == WebcamFrameStyle.softBlur ? 'soft-blur' : 'standard',
        'positionPreset': position,
        'positionX': positionX,
        'positionY': positionY,
        'size': size,
        'width': size,
        'height': height,
        'reactToZoom': reactToZoom,
        'roundness': roundness,
        'roundnessVersion': 1,
        'shadow': shadow,
        'margin': margin,
      };

  factory WebcamSettings.fromJson(Object? json) {
    if (json is! Map) return const WebcamSettings();
    final preset = json['positionPreset'];
    final offset = json['timeOffsetMs'];
    return WebcamSettings(
      enabled: json['enabled'] == true,
      sourcePath: json['sourcePath'] is String ? json['sourcePath'] as String : null,
      timeOffsetMs: offset is num && offset.isFinite ? offset.round() : 0,
      mirror: json['mirror'] != false,
      shape: WebcamShape.values.asNameMap()[json['shape']] ?? WebcamShape.circle,
      frameStyle: json['previewFrame'] == 'standard' ? WebcamFrameStyle.standard : WebcamFrameStyle.softBlur,
      position: preset is String && (preset == 'custom' || webcamPositions.containsKey(preset)) ? preset : 'bottom-right',
      positionX: _num(json, 'positionX', 1, 0, 1),
      positionY: _num(json, 'positionY', 1, 0, 1),
      size: _num(json, 'width', _num(json, 'size', 34, 10, 100), 10, 100),
      height: _num(json, 'height', 34, 10, 100),
      reactToZoom: json['reactToZoom'] != false,
      roundness: _num(json, 'roundness', 20, 0, 100),
      shadow: _num(json, 'shadow', 0.2, 0, 1),
      margin: _num(json, 'margin', 24, 0, 96),
    );
  }
}
