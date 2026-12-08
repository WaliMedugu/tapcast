// Export sizes, bitrates and keyframe spacing for MP4 output.
import 'dart:math' as math;

import 'frame_style.dart';

enum ExportQuality { hd, medium, good, high, source, custom }

enum EncodingMode { fast, balanced, quality }

const List<int> mp4FrameRates = [24, 30, 60];

class ExportSettings {
  const ExportSettings({
    this.quality = ExportQuality.medium,
    this.frameRate = 30,
    this.encodingMode = EncodingMode.balanced,
    this.customWidth = 1920,
    this.customHeight = 1080,
  });

  final ExportQuality quality;
  final int frameRate;
  final EncodingMode encodingMode;
  final int customWidth;
  final int customHeight;

  ExportSettings copyWith({
    ExportQuality? quality,
    int? frameRate,
    EncodingMode? encodingMode,
    int? customWidth,
    int? customHeight,
  }) =>
      ExportSettings(
        quality: quality ?? this.quality,
        frameRate: frameRate ?? this.frameRate,
        encodingMode: encodingMode ?? this.encodingMode,
        customWidth: customWidth ?? this.customWidth,
        customHeight: customHeight ?? this.customHeight,
      );
}

const Map<ExportQuality, String> exportQualityLabels = {
  ExportQuality.hd: '720p',
  ExportQuality.medium: '1080p',
  ExportQuality.good: '1440p',
  ExportQuality.high: '4K',
  ExportQuality.source: 'Original',
  ExportQuality.custom: 'Custom',
};

int _even(double value) => math.max(2, (value / 2).floor() * 2);

/// Canvas size before the quality tier is applied.
({int width, int height}) calculateSourceDimensions(
  int sourceWidth,
  int sourceHeight,
  String aspectRatio, {
  double cropWidth = 1,
  double cropHeight = 1,
}) {
  final native = aspectRatio == 'native';
  final w = _even(sourceWidth * (native ? cropWidth : 1));
  final h = _even(sourceHeight * (native ? cropHeight : 1));
  if (native) return (width: w, height: h);

  final ratio = aspectRatioValue(aspectRatio, h > 0 ? w / h : 16 / 9);
  final longSide = math.max(w, h);
  final shortSide = math.min(w, h);
  final maxW = _even((ratio >= 1 ? longSide : shortSide).toDouble());
  final maxH = _even((ratio >= 1 ? shortSide : longSide).toDouble());
  if (maxW / maxH > ratio) {
    return (width: math.min(_even(maxH * ratio), maxW), height: maxH);
  }
  return (width: maxW, height: math.min(_even(maxW / ratio), maxH));
}

bool isValidCustomResolution(int width, int height) => [width, height]
    .every((n) => n >= 2 && n <= 8192 && n.isEven);

/// Tiers set the longest edge; Original keeps the canvas size.
({int width, int height}) calculateExportDimensions(
  int baseWidth,
  int baseHeight,
  ExportSettings settings,
) {
  final w = _even(baseWidth.toDouble());
  final h = _even(baseHeight.toDouble());
  switch (settings.quality) {
    case ExportQuality.custom:
      if (!isValidCustomResolution(settings.customWidth, settings.customHeight)) {
        throw ArgumentError('Enter even dimensions between 2 and 8192 pixels.');
      }
      return (width: settings.customWidth, height: settings.customHeight);
    case ExportQuality.source:
      return (width: w, height: h);
    case ExportQuality.hd:
    case ExportQuality.medium:
    case ExportQuality.good:
    case ExportQuality.high:
      final edge = const {
        ExportQuality.hd: 1280,
        ExportQuality.medium: 1920,
        ExportQuality.good: 2560,
        ExportQuality.high: 3840,
      }[settings.quality]!;
      final scale = edge / math.max(w, h);
      return (
        width: w >= h ? edge : _even(w * scale),
        height: h >= w ? edge : _even(h * scale),
      );
  }
}

const int _minBitrate = 2000000;
const int _hdPixels = 1280 * 720;
const int _fullHdPixels = 1920 * 1080;
const int _uhdPixels = 3840 * 2160;

int _interpolate(int pixels, int startBitrate, int endBitrate) {
  final p = ((pixels - _fullHdPixels) / (_uhdPixels - _fullHdPixels)).clamp(0.0, 1.0);
  return (startBitrate + (endBitrate - startBitrate) * p).round();
}

int _baseBitrate(int width, int height, ExportQuality quality) {
  final pixels = width * height;
  final source = quality == ExportQuality.source;
  if (pixels <= _hdPixels) return source ? 8000000 : 5000000;
  if (pixels <= _fullHdPixels) return source ? 12000000 : 8000000;
  if (pixels >= _uhdPixels) return source ? 45000000 : 35000000;
  return source
      ? _interpolate(pixels, 12000000, 45000000)
      : _interpolate(pixels, 8000000, 35000000);
}

int mp4Bitrate(int width, int height, ExportSettings settings) {
  final fpsMultiplier = math.sqrt(math.max(1, settings.frameRate / 30));
  final modeMultiplier = switch (settings.encodingMode) {
    EncodingMode.fast => 0.5,
    EncodingMode.balanced => 0.8,
    EncodingMode.quality => 1.0,
  };
  final requested =
      (_baseBitrate(width, height, settings.quality) * fpsMultiplier * modeMultiplier).round();
  final qualityFloor = settings.encodingMode == EncodingMode.quality
      ? (width * height * settings.frameRate * 0.3).round()
      : 0;
  return [_minBitrate, requested, qualityFloor].reduce(math.max);
}

/// Seconds between keyframes.
double keyframeIntervalSeconds(EncodingMode mode) => switch (mode) {
      EncodingMode.fast => 4,
      EncodingMode.balanced => 3,
      EncodingMode.quality => 2.5,
    };
