// Tapcast project file (`.tapcast`, version 2).
// Plain UTF-8 JSON, 2-space indent; media is referenced by path, never embedded.
import 'dart:convert';
import 'dart:math' as math;

import '../motion/math_utils.dart';
import '../motion/motion_presets.dart';
import '../motion/zoom_region_utils.dart';
import 'clip_region.dart';
import 'crop_region.dart';
import 'device_frame.dart';
import 'frame_style.dart';
import 'overlay_settings.dart';
import 'zoom_region.dart';

const int projectVersion = 2;
const String projectFileExtension = 'tapcast';

/// Padding new projects start with, so the frame and background show .
const double defaultFreshPadding = 12;

class EditorState {
  const EditorState({
    this.wallpaper = defaultBackground,
    this.shadowIntensity = defaultShadowIntensity,
    this.backgroundBlur = 0,
    this.borderRadius = defaultBorderRadiusPercent,
    this.padding = const FramePadding.all(0),
    this.cropRegion = CropRegion.full,
    this.aspectRatio = 'native',
    this.deviceFrame,
    this.touch = const TouchSettings(),
    this.webcam = const WebcamSettings(),
    this.connectZooms = true,
    this.zoomInDurationMs = 200,
    this.zoomOutDurationMs = 200 / 0.7,
    this.connectedZoomGapMs = defaultConnectedZoomGapMs,
    this.connectedZoomDurationMs = defaultConnectedZoomDurationMs,
    this.zoomRegions = const [],
    this.clipRegions = const [],
    this.savedBackground,
    this.showStatusBar = false,
    this.showNavBar = false,
    this.statusBarText = 'auto',
    this.frameOffsetX = 0,
    this.frameOffsetY = 0,
    this.frameScale = 1,
  });

  final String wallpaper;
  final double shadowIntensity;
  final double backgroundBlur;
  final double borderRadius;
  final FramePadding padding;
  final CropRegion cropRegion;
  final String aspectRatio;

  /// Phone mock-up id from [deviceFrames], or null for a plain rounded frame.
  final String? deviceFrame;
  final TouchSettings touch;
  final WebcamSettings webcam;

  final bool connectZooms;
  final double zoomInDurationMs;
  final double zoomOutDurationMs;
  final double connectedZoomGapMs;
  final double connectedZoomDurationMs;

  final List<ZoomRegion> zoomRegions;
  final List<ClipRegion> clipRegions;

  /// Phone status bar / navigation bar. Off by default: they are cut from the
  /// recording (and, in a phone frame, replaced by that phone's own bar when on).
  final bool showStatusBar;
  final bool showNavBar;

  /// Status bar icon colour in a phone frame: 'auto', 'light' or 'dark'.
  final String statusBarText;

  /// Moves and scales the frame on the canvas (dragging and pinching it in the preview).
  final double frameOffsetX;
  final double frameOffsetY;
  final double frameScale;

  /// Aspect ratio and padding to restore when "Remove background" is turned off.
  final ({String aspectRatio, FramePadding padding})? savedBackground;

  DeviceFrameSpec? get device => deviceFrameById(deviceFrame);

  /// "Remove background": native canvas with no padding.
  bool get backgroundRemoved =>
      aspectRatio == 'native' &&
      padding.top == 0 &&
      padding.bottom == 0 &&
      padding.left == 0 &&
      padding.right == 0;

  ZoomTimingOptions get zoomTiming => ZoomTimingOptions(
        zoomInDurationMs: zoomInDurationMs,
        zoomOutDurationMs: zoomOutDurationMs,
        connectZooms: connectZooms,
        connectedZoomGapMs: connectedZoomGapMs,
        connectedZoomDurationMs: connectedZoomDurationMs,
        sourceCrop: cropRegion,
      );

  MotionPresetId? get motionPreset => matchMotionPreset(zoomInDurationMs, zoomOutDurationMs);

  EditorState copyWith({
    String? wallpaper,
    double? shadowIntensity,
    double? backgroundBlur,
    double? borderRadius,
    FramePadding? padding,
    CropRegion? cropRegion,
    String? aspectRatio,
    String? Function()? deviceFrame,
    TouchSettings? touch,
    WebcamSettings? webcam,
    bool? connectZooms,
    double? zoomInDurationMs,
    double? zoomOutDurationMs,
    List<ZoomRegion>? zoomRegions,
    List<ClipRegion>? clipRegions,
    ({String aspectRatio, FramePadding padding})? Function()? savedBackground,
    bool? showStatusBar,
    bool? showNavBar,
    String? statusBarText,
    double? frameOffsetX,
    double? frameOffsetY,
    double? frameScale,
  }) =>
      EditorState(
        wallpaper: wallpaper ?? this.wallpaper,
        shadowIntensity: shadowIntensity ?? this.shadowIntensity,
        backgroundBlur: backgroundBlur ?? this.backgroundBlur,
        borderRadius: borderRadius ?? this.borderRadius,
        padding: padding ?? this.padding,
        cropRegion: cropRegion ?? this.cropRegion,
        aspectRatio: aspectRatio ?? this.aspectRatio,
        deviceFrame: deviceFrame != null ? deviceFrame() : this.deviceFrame,
        touch: touch ?? this.touch,
        webcam: webcam ?? this.webcam,
        connectZooms: connectZooms ?? this.connectZooms,
        zoomInDurationMs: zoomInDurationMs ?? this.zoomInDurationMs,
        zoomOutDurationMs: zoomOutDurationMs ?? this.zoomOutDurationMs,
        connectedZoomGapMs: connectedZoomGapMs,
        connectedZoomDurationMs: connectedZoomDurationMs,
        zoomRegions: zoomRegions ?? this.zoomRegions,
        clipRegions: clipRegions ?? this.clipRegions,
        savedBackground: savedBackground != null ? savedBackground() : this.savedBackground,
        showStatusBar: showStatusBar ?? this.showStatusBar,
        showNavBar: showNavBar ?? this.showNavBar,
        statusBarText: statusBarText ?? this.statusBarText,
        frameOffsetX: frameOffsetX ?? this.frameOffsetX,
        frameOffsetY: frameOffsetY ?? this.frameOffsetY,
        frameScale: frameScale ?? this.frameScale,
      );

  EditorState withMotionPreset(MotionPresetId id) {
    final preset = motionPresets[id]!;
    return copyWith(
        zoomInDurationMs: preset.zoomInDurationMs, zoomOutDurationMs: preset.zoomOutDurationMs);
  }

  /// "Remove background": remembers and restores ratio and padding.
  EditorState withBackgroundRemoved(bool remove) {
    if (remove) {
      return copyWith(
        savedBackground: () => (aspectRatio: aspectRatio, padding: padding),
        aspectRatio: 'native',
        padding: const FramePadding.all(0),
      );
    }
    final saved = savedBackground;
    return copyWith(
      aspectRatio: saved?.aspectRatio ?? 'native',
      padding: saved?.padding ?? const FramePadding.all(25),
      savedBackground: () => null,
    );
  }

  Map<String, dynamic> toJson(int sourceDurationMs) => {
        'wallpaper': wallpaper,
        'shadowIntensity': shadowIntensity,
        'backgroundBlur': backgroundBlur,
        'borderRadius': borderRadius,
        'padding': padding.toJson(),
        'cropRegion': cropRegion.toJson(),
        'aspectRatio': aspectRatio,
        'deviceFrame': deviceFrame,
        ...touch.toJson(),
        'webcam': webcam.toJson(),
        'connectZooms': connectZooms,
        'zoomInDurationMs': zoomInDurationMs,
        'zoomOutDurationMs': zoomOutDurationMs,
        'connectedZoomGapMs': connectedZoomGapMs,
        'connectedZoomDurationMs': connectedZoomDurationMs,
        'zoomRegions': zoomRegions.map((z) => z.toJson()).toList(),
        'clipRegions': clipRegions.map((c) => c.toJson()).toList(),
        // Derived, kept for readers that only understand trims.
        'trimRegions': clipsToTrims(clipRegions, sourceDurationMs)
            .map((t) => {'id': t.id, 'startMs': t.startMs, 'endMs': t.endMs})
            .toList(),
        'showStatusBar': showStatusBar,
        'showNavBar': showNavBar,
        'statusBarText': statusBarText,
        'frameOffsetX': frameOffsetX,
        'frameOffsetY': frameOffsetY,
        'frameScale': frameScale,
        if (savedBackground != null)
          'savedBackground': {
            'aspectRatio': savedBackground!.aspectRatio,
            'padding': savedBackground!.padding.toJson(),
          },
      };

  /// Every field is optional on disk; defaults fill in and values are clamped.
  factory EditorState.fromJson(Object? json, {required int sourceDurationMs}) {
    final m = json is Map ? json : const {};
    double num_(String key, double fallback, double min, double max) {
      final v = m[key];
      return v is num && v.isFinite ? clampDouble(v.toDouble(), min, max) : fallback;
    }

    final ratio = m['aspectRatio'];
    var clips = (m['clipRegions'] is List ? m['clipRegions'] as List : const [])
        .map(ClipRegion.fromJson)
        .whereType<ClipRegion>()
        .toList();
    if (clips.isEmpty) {
      clips = [ClipRegion(id: 'clip-1', startMs: 0, endMs: math.max(1, sourceDurationMs))];
    }
    final saved = m['savedBackground'];
    final device = m['deviceFrame'];
    return EditorState(
      wallpaper: m['wallpaper'] is String ? m['wallpaper'] as String : defaultBackground,
      shadowIntensity: num_('shadowIntensity', defaultShadowIntensity, 0, 1),
      backgroundBlur: num_('backgroundBlur', 0, 0, maxBackgroundBlur),
      borderRadius: num_('borderRadius', defaultBorderRadiusPercent, 0, 50),
      padding: FramePadding.fromJson(m['padding']),
      cropRegion: CropRegion.fromJson(m['cropRegion']),
      aspectRatio: ratio is String && isValidAspectRatio(ratio) ? ratio : 'native',
      deviceFrame: device is String && deviceFrameById(device) != null ? device : null,
      touch: TouchSettings.fromJson(m),
      webcam: WebcamSettings.fromJson(m['webcam']),
      connectZooms: m['connectZooms'] != false,
      zoomInDurationMs: num_('zoomInDurationMs', defaultMotionPreset.zoomInDurationMs, 60, 4000),
      zoomOutDurationMs:
          num_('zoomOutDurationMs', defaultMotionPreset.zoomOutDurationMs, 60, 4000),
      connectedZoomGapMs: num_('connectedZoomGapMs', defaultConnectedZoomGapMs, 0, 500),
      connectedZoomDurationMs:
          num_('connectedZoomDurationMs', defaultConnectedZoomDurationMs, 60, 4000),
      zoomRegions: (m['zoomRegions'] is List ? m['zoomRegions'] as List : const [])
          .map(ZoomRegion.fromJson)
          .whereType<ZoomRegion>()
          .toList(),
      clipRegions: closeClipGaps(clips),
      showStatusBar: m['showStatusBar'] == true,
      showNavBar: m['showNavBar'] == true,
      statusBarText: const ['auto', 'light', 'dark'].contains(m['statusBarText']) ? m['statusBarText'] as String : 'auto',
      frameOffsetX: num_('frameOffsetX', 0, -1, 1),
      frameOffsetY: num_('frameOffsetY', 0, -1, 1),
      frameScale: num_('frameScale', 1, 0.2, 3),
      savedBackground: saved is Map && saved['aspectRatio'] is String
          ? (aspectRatio: saved['aspectRatio'] as String, padding: FramePadding.fromJson(saved['padding']))
          : null,
    );
  }
}

class EditorProject {
  const EditorProject({
    required this.projectId,
    required this.videoPath,
    required this.sourceDurationMs,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.editor,
    this.name = '',
    this.statusBarFrac = 0,
    this.navBarFrac = 0,
  });

  final String projectId;
  final String videoPath;
  final int sourceDurationMs;
  final int sourceWidth;
  final int sourceHeight;
  final EditorState editor;
  final String name;

  /// Height of the recorded status / navigation bar as a fraction of the video height.
  final double statusBarFrac;
  final double navBarFrac;

  int get timelineDurationMs => getTimelineDurationMs(editor.clipRegions, sourceDurationMs);

  EditorProject copyWith({EditorState? editor, String? name}) => EditorProject(
        projectId: projectId,
        videoPath: videoPath,
        sourceDurationMs: sourceDurationMs,
        sourceWidth: sourceWidth,
        sourceHeight: sourceHeight,
        editor: editor ?? this.editor,
        name: name ?? this.name,
        statusBarFrac: statusBarFrac,
        navBarFrac: navBarFrac,
      );

  /// A fresh project: one clip covering the whole recording, already framed.
  factory EditorProject.create({
    required String projectId,
    required String videoPath,
    required int durationMs,
    required int width,
    required int height,
    EditorState? defaults,
    double statusBarFrac = 0,
    double navBarFrac = 0,
  }) {
    final base = defaults ??
        const EditorState(padding: FramePadding.all(defaultFreshPadding), borderRadius: 4);
    return EditorProject(
      projectId: projectId,
      videoPath: videoPath,
      sourceDurationMs: durationMs,
      sourceWidth: width,
      sourceHeight: height,
      statusBarFrac: statusBarFrac,
      navBarFrac: navBarFrac,
      editor: base.copyWith(
        clipRegions: [ClipRegion(id: 'clip-1', startMs: 0, endMs: math.max(1, durationMs))],
      ),
    );
  }

  String encode() => const JsonEncoder.withIndent('  ').convert({
        'version': projectVersion,
        'projectId': projectId,
        'name': name,
        'videoPath': videoPath,
        'source': {
          'durationMs': sourceDurationMs,
          'width': sourceWidth,
          'height': sourceHeight,
          'statusBarFrac': statusBarFrac,
          'navBarFrac': navBarFrac,
        },
        'editor': editor.toJson(sourceDurationMs),
      });

  /// Tolerates a UTF-8 byte-order mark. Returns null when the file is not a project.
  static EditorProject? decode(String text) {
    final source = text.startsWith('﻿') ? text.substring(1) : text;
    final Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException {
      return null;
    }
    if (json is! Map ||
        json['version'] is! num ||
        json['videoPath'] is! String ||
        (json['videoPath'] as String).isEmpty ||
        json['editor'] is! Map) {
      return null;
    }
    final src = json['source'] is Map ? json['source'] as Map : const {};
    int readInt(Object? v) => v is num && v.isFinite ? v.round() : 0;
    final duration = readInt(src['durationMs']);
    return EditorProject(
      projectId: json['projectId'] is String ? json['projectId'] as String : '',
      name: json['name'] is String ? json['name'] as String : '',
      videoPath: json['videoPath'] as String,
      sourceDurationMs: duration,
      sourceWidth: readInt(src['width']),
      sourceHeight: readInt(src['height']),
      statusBarFrac: (src['statusBarFrac'] is num ? (src['statusBarFrac'] as num).toDouble() : 0.0).clamp(0.0, 0.2),
      navBarFrac: (src['navBarFrac'] is num ? (src['navBarFrac'] as num).toDouble() : 0.0).clamp(0.0, 0.2),
      editor: EditorState.fromJson(json['editor'], sourceDurationMs: duration),
    ).withGuessedBars();
  }

  /// Videos without recorder metadata (imports, older recordings): a portrait
  /// phone-screen shape almost always carries Android's status and gesture bars.
  EditorProject withGuessedBars() {
    if (statusBarFrac > 0 || navBarFrac > 0 || sourceWidth <= 0) return this;
    final ratio = sourceHeight / sourceWidth;
    if (ratio < 1.95 || ratio > 2.45) return this;
    return EditorProject(
      projectId: projectId,
      name: name,
      videoPath: videoPath,
      sourceDurationMs: sourceDurationMs,
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
      editor: editor,
      statusBarFrac: 0.042,
      navBarFrac: 0.018,
    );
  }
}
