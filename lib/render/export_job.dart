import 'dart:async';
import 'dart:io';

import '../core/model/editor_project.dart';
import '../core/model/export_settings.dart';
import '../core/model/frame_style.dart';
import '../core/model/overlay_settings.dart';
import '../core/model/touch_telemetry.dart';
import '../data/library.dart';
import '../platform/native_bridge.dart';
import 'scene.dart';
import 'touch_track.dart';

class ExportPlan {
  const ExportPlan(this.width, this.height, this.supported);
  final int width;
  final int height;
  final bool supported;
}

/// Output size for [settings], and whether this phone's encoder can produce it.
Future<ExportPlan> planExport(EditorProject project, ExportSettings settings) async {
  final canvas = canvasDimensions(project);
  final dims = calculateExportDimensions(canvas.width, canvas.height, settings);
  final ok = await NativeBridge.instance.encoderSupports(dims.width, dims.height, settings.frameRate);
  return ExportPlan(dims.width, dims.height, ok);
}

/// Renders the edited video to an MP4, saves it to the gallery and returns both locations.
Future<({String path, String uri})> runExport({
  required LibraryItem item,
  required EditorProject project,
  required VideoInfo info,
  required ExportSettings settings,
  required List<TouchSample> telemetry,
  VideoInfo? webcamInfo,
  bool autoStatusLight = true,
  void Function(double progress)? onProgress,
}) async {
  final canvas = canvasDimensions(project);
  final dims = calculateExportDimensions(canvas.width, canvas.height, settings);
  final width = dims.width;
  final height = dims.height;
  final fps = settings.frameRate;
  final e = project.editor;

  await Directory(item.exportsDir).create(recursive: true);
  final dir = item.exportsDir;
  final backgroundPath = '$dir/background.png';
  await renderBackgroundPng(project, width, height, backgroundPath);

  final scene = computeScene(project, width.toDouble(), height.toDouble(), autoStatusLight: autoStatusLight);
  String? deviceOverlay;
  if (scene.device != null) {
    deviceOverlay = '$dir/device.png';
    await renderDeviceOverlayPng(scene, deviceOverlay);
  }

  final durationMs = project.timelineDurationMs;
  final frames = (durationMs * fps / 1000).ceil().clamp(1, 1 << 31);

  // Per-frame camera, touch and webcam data.
  final taps = e.touch.anything ? buildTapEvents(telemetry, e.clipRegions) : const <TapEvent>[];
  final webcamOn = e.webcam.visible && File(e.webcam.sourcePath!).existsSync();
  final camera = <double>[];
  final touchFrames = <double>[];
  final webcamFrames = <double>[];
  for (var i = 0; i < frames; i++) {
    final t = i * 1000 / fps;
    final c = cameraAt(project, scene, t);
    camera
      ..add(c.scale)
      ..add(c.x)
      ..add(c.y);
    if (taps.isNotEmpty) {
      final f = touchFrameAt(taps, e.touch, t);
      final p = scene.sourcePoint(f.pointerX, f.pointerY);
      touchFrames
        ..add(p.dx)
        ..add(p.dy)
        ..add(f.pointerScale)
        ..add(f.pointerAlpha);
      for (var k = 0; k < 3; k++) {
        if (k < f.effects.length) {
          final (cx, cy, pr) = f.effects[k];
          final q = scene.sourcePoint(cx, cy);
          touchFrames
            ..add(q.dx)
            ..add(q.dy)
            ..add(pr);
        } else {
          touchFrames.addAll(const [0, 0, 0]);
        }
      }
    }
    if (webcamOn) {
      final r = webcamRect(scene, e.webcam, c.scale);
      webcamFrames.addAll([r.left, r.top, r.width, r.height]);
    }
    if (i % 600 == 599) await Future<void>.delayed(Duration.zero); // keep the UI responsive
  }

  Map<String, Object?>? touch;
  if (taps.isNotEmpty) {
    String? sprite;
    var hotspot = const [0.5, 0.5];
    final metrics = pointerMetrics(e.touch.pointerStyle);
    final cursorHeight = touchBaseSize(scene, e.touch) * metrics.heightFactor;
    if (e.touch.showPointer) {
      sprite = '$dir/pointer.png';
      final h = await renderPointerPng(e.touch.pointerStyle, (cursorHeight * 2).ceil().clamp(16, 512), sprite);
      hotspot = [h.dx, h.dy];
    }
    final color = parseHexColor(e.touch.effectColor);
    touch = {
      'cursorSprite': sprite,
      'cursorHotspot': hotspot,
      'cursorHeight': cursorHeight,
      'effect': e.touch.effect.index,
      'effectColor': [color.r, color.g, color.b],
      'effectScale': e.touch.effectScale,
      'effectOpacity': e.touch.effectOpacity,
      'effectSize': touchBaseSize(scene, e.touch),
      'frames': touchFrames,
    };
  }

  Map<String, Object?>? webcam;
  if (webcamOn) {
    webcam = {
      'path': e.webcam.sourcePath,
      'offsetMs': e.webcam.timeOffsetMs,
      'rotation': webcamInfo?.rotation ?? 0,
      'mirror': e.webcam.mirror,
      'shape': e.webcam.shape.index,
      'roundness': e.webcam.shape == WebcamShape.circle ? 100.0 : e.webcam.roundness,
      'shadow': e.webcam.shadow,
      'rim': e.webcam.frameStyle == WebcamFrameStyle.standard,
      'crop': [0.0, 0.0, 1.0, 1.0],
      'frames': webcamFrames,
    };
  }

  final background = Background.parse(e.wallpaper);
  final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
  final output = '$dir/tapcast-$stamp.mp4';

  final sub = NativeBridge.instance.exportProgress.listen((p) => onProgress?.call(p));
  try {
    return await NativeBridge.instance.export({
      'input': item.videoPath,
      'output': output,
      'width': width,
      'height': height,
      'fps': fps,
      'bitrate': mp4Bitrate(width, height, settings),
      'keyframeSeconds': keyframeIntervalSeconds(settings.encodingMode),
      'durationMs': durationMs,
      'clips': [
        for (final c in e.clipRegions)
          {
            'timelineStartMs': c.startMs,
            'timelineEndMs': c.endMs,
            'sourceStartMs': c.sourceStart,
            'speed': c.safeSpeed,
            'volume': c.volume,
            'muted': c.muted,
          },
      ],
      'background': backgroundPath,
      'backgroundVideo': background is VideoBackground ? background.path : null,
      'frame': [scene.frameRect.left, scene.frameRect.top, scene.frameRect.width, scene.frameRect.height],
      'crop': [scene.crop.x, scene.crop.y, scene.crop.width, scene.crop.height],
      'contentRect': [scene.contentRect.left, scene.contentRect.top, scene.contentRect.width, scene.contentRect.height],
      'statusFrost': scene.statusZone != null,
      'radius': scene.radius,
      'shadowRect': [scene.shadowRect.left, scene.shadowRect.top, scene.shadowRect.width, scene.shadowRect.height],
      'shadowRadius': scene.shadowRadius,
      'shadows': [
        for (final s in scene.shadows) ...[s.offsetY, s.blur, s.alpha],
      ],
      'deviceOverlay': deviceOverlay,
      'camera': camera,
      'rotation': info.rotation,
      'audio': info.hasAudio,
      'touch': touch,
      'webcam': webcam,
    });
  } finally {
    await sub.cancel();
  }
}
