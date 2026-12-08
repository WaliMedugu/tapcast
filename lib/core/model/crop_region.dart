import '../motion/math_utils.dart';

/// Normalized 0..1 crop of the source frame.
class CropRegion {
  const CropRegion({
    this.x = 0,
    this.y = 0,
    this.width = 1,
    this.height = 1,
  });

  final double x;
  final double y;
  final double width;
  final double height;

  static const full = CropRegion();

  bool get isFull => x == 0 && y == 0 && width == 1 && height == 1;

  Map<String, dynamic> toJson() =>
      {'x': x, 'y': y, 'width': width, 'height': height};

  factory CropRegion.fromJson(Object? json) {
    if (json is! Map) return full;
    double read(Object? v, double fallback) =>
        v is num && v.isFinite ? clamp01(v.toDouble()) : fallback;
    final x = read(json['x'], 0);
    final y = read(json['y'], 0);
    final w = read(json['width'], 1);
    final h = read(json['height'], 1);
    if (w <= 0 || h <= 0) return full;
    return CropRegion(
      x: x,
      y: y,
      width: (x + w > 1) ? 1 - x : w,
      height: (y + h > 1) ? 1 - y : h,
    );
  }
}
