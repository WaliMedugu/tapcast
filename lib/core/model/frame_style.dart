// Frame styling: padding layout, squircle corners, shadow, backgrounds, aspect ratios.
import 'dart:math' as math;

import '../motion/math_utils.dart';
import 'crop_region.dart';

// ---------------------------------------------------------------- padding

const double paddingScaleFactor = 0.2;
const double advancedVerticalPaddingMax = 250;

/// Percent values 0..100 (vertical up to 250 when unlinked).
class FramePadding {
  const FramePadding({
    this.top = 0,
    this.bottom = 0,
    this.left = 0,
    this.right = 0,
    this.linked = true,
  });

  const FramePadding.all(double v)
      : top = v,
        bottom = v,
        left = v,
        right = v,
        linked = true;

  final double top;
  final double bottom;
  final double left;
  final double right;
  final bool linked;

  static const none = FramePadding();

  Map<String, dynamic> toJson() =>
      {'top': top, 'bottom': bottom, 'left': left, 'right': right, 'linked': linked};

  /// Older files store a single number.
  factory FramePadding.fromJson(Object? json) {
    if (json is num && json.isFinite) return FramePadding.all(clampDouble(json.toDouble(), 0, 100));
    if (json is! Map) return none;
    final linked = json['linked'] != false;
    double read(Object? v, double max) =>
        v is num && v.isFinite ? clampDouble(v.toDouble(), 0, max) : 0;
    final vMax = linked ? 100.0 : advancedVerticalPaddingMax;
    return FramePadding(
      top: read(json['top'], vMax),
      bottom: read(json['bottom'], vMax),
      left: read(json['left'], 100),
      right: read(json['right'], 100),
      linked: linked,
    );
  }
}

class PaddedLayout {
  const PaddedLayout({
    required this.scale,
    required this.frameX,
    required this.frameY,
    required this.frameWidth,
    required this.frameHeight,
    required this.videoX,
    required this.videoY,
    required this.videoWidth,
    required this.videoHeight,
  });

  final double scale;

  /// The visible (cropped) video rectangle on the canvas.
  final double frameX;
  final double frameY;
  final double frameWidth;
  final double frameHeight;

  /// Where the full, uncropped video is drawn so the crop lands in the frame.
  final double videoX;
  final double videoY;
  final double videoWidth;
  final double videoHeight;
}

PaddedLayout computePaddedLayout({
  required double canvasWidth,
  required double canvasHeight,
  required FramePadding padding,
  required CropRegion crop,
  required double videoWidth,
  required double videoHeight,
}) {
  final advanced = !padding.linked;
  final left = clampDouble(padding.left, 0, 100);
  final right = clampDouble(padding.right, 0, 100);
  final top = clampDouble(padding.top, 0, advanced ? advancedVerticalPaddingMax : 100);
  final bottom = clampDouble(padding.bottom, 0, advanced ? advancedVerticalPaddingMax : 100);

  final leftFrac = left / 100 * paddingScaleFactor;
  final rightFrac = right / 100 * paddingScaleFactor;
  final topFrac = math.min(top, 100) / 100 * paddingScaleFactor;
  final bottomFrac = math.min(bottom, 100) / 100 * paddingScaleFactor;

  final maxW = canvasWidth * math.max(0, 1 - leftFrac - rightFrac);
  final maxH = canvasHeight * math.max(0, 1 - topFrac - bottomFrac);

  final croppedW = videoWidth * crop.width;
  final croppedH = videoHeight * crop.height;
  final scale = math.min(
    croppedW > 0 ? maxW / croppedW : 0.0,
    croppedH > 0 ? maxH / croppedH : 0.0,
  );
  final frameW = croppedW * scale;
  final frameH = croppedH * scale;

  final centerX = leftFrac * canvasWidth + maxW / 2;
  final double centerY;
  if (advanced) {
    final travel = math.max(0.0, canvasHeight - frameH);
    final centered = travel / 2;
    final directional = centered + (top - bottom) / advancedVerticalPaddingMax * centered;
    centerY = math.min(travel, math.max(0.0, directional)) + frameH / 2;
  } else {
    centerY = topFrac * canvasHeight + maxH / 2;
  }

  final frameX = centerX - frameW / 2;
  final frameY = centerY - frameH / 2;
  return PaddedLayout(
    scale: scale,
    frameX: frameX,
    frameY: frameY,
    frameWidth: frameW,
    frameHeight: frameH,
    videoX: frameX - crop.x * videoWidth * scale,
    videoY: frameY - crop.y * videoHeight * scale,
    videoWidth: videoWidth * scale,
    videoHeight: videoHeight * scale,
  );
}

// ---------------------------------------------------------- corner radius

/// Percent of the shorter side, 0..50.
const double defaultBorderRadiusPercent = 1;
const double squircleExponent = 4;

/// Returns 0 when the video fills the output (rounding would expose the background).
double scaleBorderRadius(double width, double height, double percent,
    {double? canvasWidth, double? canvasHeight}) {
  if (width <= 0 || height <= 0) return 0;
  if (canvasWidth != null && canvasHeight != null) {
    final tolerance = math.max(1.0,
        math.max(canvasWidth / canvasHeight, canvasHeight / canvasWidth));
    if (width >= canvasWidth - tolerance && height >= canvasHeight - tolerance) return 0;
  }
  final r = math.min(width, height) * percent / 100;
  return math.max(0, math.min(r, math.min(width, height) / 2));
}

/// Quarter-superellipse corners (CSS `corner-shape: squircle`).
List<math.Point<double>> squirclePoints(
    double x, double y, double width, double height, double radius) {
  if (width <= 0 || height <= 0) return const [];
  final r = math.max(0.0, math.min(radius, math.min(width, height) / 2));
  final right = x + width;
  final bottom = y + height;
  if (r == 0) {
    return [math.Point(x, y), math.Point(right, y), math.Point(right, bottom), math.Point(x, bottom)];
  }
  final segments = math.min(96, math.max(8, 2 * math.sqrt(r).ceil()));
  final tr = <math.Point<double>>[];
  final br = <math.Point<double>>[];
  final bl = <math.Point<double>>[];
  final tl = <math.Point<double>>[];
  for (var i = 0; i <= segments; i++) {
    final angle = math.pi / 2 * (i / segments);
    final u = i == 0 ? 0.0 : math.sin(angle);
    final v = i == segments ? 0.0 : math.cos(angle);
    final s = r /
        math.pow(math.pow(u, squircleExponent) + math.pow(v, squircleExponent),
            1 / squircleExponent);
    final dx = u * s;
    final dy = v * s;
    tr.add(math.Point(right - r + dx, y + (r - dy)));
    br.add(math.Point(right - (r - dy), bottom - r + dx));
    bl.add(math.Point(x + r - dx, bottom - (r - dy)));
    tl.add(math.Point(x + (r - dy), y + r - dx));
  }
  final points = [...tr, ...br, ...bl, ...tl];
  return [
    for (var i = 0; i < points.length; i++)
      if (points[i] != points[(i + points.length - 1) % points.length]) points[i],
  ];
}

// ----------------------------------------------------------------- shadow

const double defaultShadowIntensity = 0.5;
const double shadowReferenceWidth = 640;

class ShadowLayer {
  const ShadowLayer(this.offsetScale, this.alphaScale, this.blurScale);
  final double offsetScale;
  final double alphaScale;
  final double blurScale;
}

/// Broad ambient layer plus a tight contact layer.
const List<ShadowLayer> videoShadowLayers = [
  ShadowLayer(12, 0.24, 28),
  ShadowLayer(2, 0.38, 3),
];

double videoShadowStrength(double intensity) =>
    clamp01(intensity.isFinite ? intensity : 0) * 2;

/// Concrete (offsetY, blur, alpha) per layer for a frame of [viewportWidth] px.
List<({double offsetY, double blur, double alpha})> resolveShadowLayers(
    double viewportWidth, double intensity) {
  final strength = videoShadowStrength(intensity);
  if (strength <= 0) return const [];
  final scale = viewportWidth / shadowReferenceWidth;
  return [
    for (final l in videoShadowLayers)
      (
        offsetY: l.offsetScale * scale * strength,
        blur: l.blurScale * scale * strength,
        alpha: l.alphaScale * strength,
      ),
  ];
}

// ------------------------------------------------------------- background

/// Blur 0..8, in px at the 640 px reference width.
const double maxBackgroundBlur = 8;

const List<String> presetGradients = [
  'linear-gradient(135deg, #dbeafe 0%, #a5b4fc 100%)',
  'linear-gradient(135deg, #e0e7ff 0%, #c4b5fd 100%)',
  'linear-gradient(135deg, #f3e8ff 0%, #fbcfe8 100%)',
  'linear-gradient(135deg, #ffe4e6 0%, #fed7aa 100%)',
  'linear-gradient(135deg, #ffedd5 0%, #fde68a 100%)',
  'linear-gradient(135deg, #d1fae5 0%, #a5f3fc 100%)',
  'linear-gradient(135deg, #cffafe 0%, #93c5fd 100%)',
  'linear-gradient(135deg, #e2e8f0 0%, #94a3b8 100%)',
  'linear-gradient(135deg, #64748b 0%, #1e293b 100%)',
  'linear-gradient(135deg, #312e81 0%, #6366f1 100%)',
  'linear-gradient(135deg, #0f172a 0%, #155e75 100%)',
  'linear-gradient(135deg, #134e4a 0%, #5eead4 100%)',
  'linear-gradient(135deg, #7c3aed 0%, #c084fc 100%)',
  'linear-gradient(135deg, #be185d 0%, #fb7185 100%)',
];

const List<String> presetColors = [
  '#FFFFFF', '#E2E8F0', '#94A3B8', '#334155', '#000000',
  '#BFDBFE', '#C4B5FD', '#FBCFE8', '#FED7AA', '#A7F3D0',
];

const String defaultBackground = 'linear-gradient(135deg, #cffafe 0%, #93c5fd 100%)';

sealed class Background {
  const Background();

  /// String encoding of a background: hex colour, CSS-style linear gradient, or a file path.
  static Background parse(String value) {
    final hex = _parseHex(value);
    if (hex != null) return SolidBackground(hex);
    final gradient = LinearGradientBackground.tryParse(value);
    if (gradient != null) return gradient;
    if (RegExp(r'\.(mp4|m4v|mov|webm|mkv|3gp)$', caseSensitive: false).hasMatch(value)) {
      return VideoBackground(value);
    }
    return ImageBackground(value);
  }
}

class SolidBackground extends Background {
  const SolidBackground(this.argb);
  final int argb;
}

class ImageBackground extends Background {
  const ImageBackground(this.path);
  final String path;
}

/// A looping, muted video behind the frame.
class VideoBackground extends Background {
  const VideoBackground(this.path);
  final String path;
}

class LinearGradientBackground extends Background {
  const LinearGradientBackground(this.angleDeg, this.colors, this.stops);
  final double angleDeg;
  final List<int> colors;
  final List<double> stops;

  static final _pattern = RegExp(r'^linear-gradient\(\s*(-?[\d.]+)deg\s*,(.*)\)$');
  static final _stop = RegExp(r'(#[0-9a-fA-F]{3,6})\s+([\d.]+)%');

  static LinearGradientBackground? tryParse(String value) {
    final m = _pattern.firstMatch(value.trim());
    if (m == null) return null;
    final colors = <int>[];
    final stops = <double>[];
    for (final s in _stop.allMatches(m.group(2)!)) {
      colors.add(_parseHex(s.group(1)!)!);
      stops.add(double.parse(s.group(2)!) / 100);
    }
    if (colors.length < 2) return null;
    return LinearGradientBackground(double.parse(m.group(1)!), colors, stops);
  }

  /// Custom gradients: 2..5 colours spread evenly.
  static String serialize(double angleDeg, List<String> hexColors) {
    final n = hexColors.length;
    final parts = [
      for (var i = 0; i < n; i++) '${hexColors[i]} ${(i / (n - 1) * 100).round()}%',
    ];
    return 'linear-gradient(${angleDeg.round()}deg, ${parts.join(', ')})';
  }
}

int? _parseHex(String value) {
  final m = RegExp(r'^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6})$').firstMatch(value.trim());
  if (m == null) return null;
  var hex = m.group(1)!;
  if (hex.length == 3) hex = hex.split('').map((c) => '$c$c').join();
  return 0xFF000000 | int.parse(hex, radix: 16);
}

// ----------------------------------------------------------- aspect ratio

const List<String> aspectRatioPresets = [
  'native', '16:9', '9:16', '1:1', '4:3', '4:5', '16:10', '10:16',
];

/// Aspect-ratio picker groups.
const Map<String, List<(String, String)>> aspectRatioGroups = {
  'basic': [('native', 'Auto'), ('9:16', '9:16'), ('16:9', '16:9'), ('1:1', '1:1'), ('4:5', '4:5')],
  'standard': [
    ('3:4', '3:4'), ('4:3', '4:3'), ('2:3', '2:3'), ('3:2', '3:2'),
    ('5:4', '5:4'), ('16:10', '16:10'), ('10:16', '10:16'),
  ],
  'social': [
    ('9:16', 'Story / Reel'), ('4:5', 'Instagram portrait'), ('1:1', 'Instagram post'),
    ('16:9', 'YouTube'), ('3:1', 'X cover'),
  ],
};

/// Custom "W:H" strings are accepted too.
double aspectRatioValue(String ratio, double nativeRatio) {
  if (ratio == 'native') return nativeRatio > 0 ? nativeRatio : 16 / 9;
  final m = RegExp(r'^(\d+):(\d+)$').firstMatch(ratio);
  if (m == null) return 16 / 9;
  final w = int.parse(m.group(1)!);
  final h = int.parse(m.group(2)!);
  return w > 0 && h > 0 ? w / h : 16 / 9;
}

bool isValidAspectRatio(String ratio) =>
    ratio == 'native' || RegExp(r'^[1-9]\d*:[1-9]\d*$').hasMatch(ratio);
