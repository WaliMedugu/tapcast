import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/model/frame_style.dart';
import '../../core/model/overlay_settings.dart';
import '../../core/model/zoom_region.dart';
import '../../render/scene.dart';
import '../../render/touch_track.dart';
import '../theme/app_theme.dart';
import 'editor_controller.dart';

/// Live preview, laid out with the exporter's geometry.
///
/// Canvas objects: tap the frame or the webcam to
/// select it, then drag to move and pinch to resize. With a zoom selected,
/// drag aims the zoom and pinch steps through zoom depths.
class EditorPreview extends StatefulWidget {
  const EditorPreview({super.key, required this.controller});
  final EditorController controller;

  @override
  State<EditorPreview> createState() => _EditorPreviewState();
}

class _EditorPreviewState extends State<EditorPreview> {
  ui.Image? _backgroundImage;
  String? _loadedPath;
  int _pinchStartDepth = defaultZoomDepth;
  double _lastScale = 1;

  EditorController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
    _onChange();
  }

  @override
  void dispose() {
    c.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    final bg = Background.parse(c.editor.wallpaper);
    if (bg is ImageBackground && bg.path != _loadedPath) {
      _loadedPath = bg.path;
      loadImageFile(bg.path).then((img) {
        if (mounted && _loadedPath == bg.path) setState(() => _backgroundImage = img);
      });
    }
    if (mounted) setState(() {});
  }

  SceneGeometry _scene(double w, double h) => computeScene(c.project, w, h, autoStatusLight: c.autoStatusLight);

  @override
  Widget build(BuildContext context) {
    final canvas = canvasDimensions(c.project);
    return Center(
      child: AspectRatio(
        aspectRatio: canvas.width / canvas.height,
        child: LayoutBuilder(builder: (context, box) {
          final scene = _scene(box.maxWidth, box.maxHeight);
          final background = Background.parse(c.editor.wallpaper);
          final t = context.tap;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (d) => _onTap(d.localPosition, scene),
            onScaleStart: (d) {
              _lastScale = 1;
              final z = c.selectedZoom;
              if (z != null) _pinchStartDepth = z.depth;
              if (c.selection != Selection.none && c.selection != Selection.clip) c.beginGesture();
            },
            onScaleUpdate: (d) => _onDrag(d, scene),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(Shape.sm),
              child: Stack(fit: StackFit.expand, children: [
                if (background is VideoBackground && c.backgroundVideo != null)
                  _CoverVideo(controller: c.backgroundVideo!)
                else
                  CustomPaint(painter: _BackgroundPainter(background, _backgroundImage, scene.blurPx)),
                ValueListenableBuilder<double>(
                  valueListenable: c.timelineMs,
                  builder: (context, time, _) => _cameraLayer(scene, time, t),
                ),
                if (c.selectedZoom != null) _FocusMarker(scene: scene, zoom: c.selectedZoom!, controller: c),
              ]),
            ),
          );
        }),
      ),
    );
  }

  // ---------------------------------------------------------------- gestures

  Rect _webcamRectNow(SceneGeometry scene) {
    final cam = cameraAt(c.project, scene, c.timelineMs.value);
    return webcamRect(scene, c.editor.webcam, cam.scale);
  }

  void _onTap(Offset p, SceneGeometry scene) {
    final zoom = c.selectedZoom;
    if (zoom != null) {
      _aimAt(p, scene, zoom);
      return;
    }
    final w = c.editor.webcam;
    if (w.visible && c.webcamVideo != null && _webcamRectNow(scene).inflate(8).contains(p)) {
      c.select(Selection.webcam, 'webcam');
      return;
    }
    if (scene.shadowRect.contains(p)) {
      c.select(c.selection == Selection.frame ? Selection.none : Selection.frame, c.selection == Selection.frame ? null : 'frame');
      return;
    }
    c.select(Selection.none, null);
  }

  void _onDrag(ScaleUpdateDetails d, SceneGeometry scene) {
    final zoom = c.selectedZoom;
    if (zoom != null) {
      if (d.pointerCount >= 2) {
        final target = scaleForDepth(_pinchStartDepth) * d.scale;
        var best = zoom.depth;
        var bestDiff = double.infinity;
        zoomDepthScales.forEach((depth, scale) {
          final diff = (math.log(scale) - math.log(target)).abs();
          if (diff < bestDiff) {
            bestDiff = diff;
            best = depth;
          }
        });
        if (best != zoom.depth) {
          Haptics.tap();
          c.updateZoom(zoom.id, (z) => z.copyWith(depth: best), record: false);
        }
      } else {
        _aimAt(d.localFocalPoint, scene, zoom, record: false);
      }
      return;
    }
    switch (c.selection) {
      case Selection.frame:
        c.moveFrame(d.focalPointDelta.dx / scene.width, d.focalPointDelta.dy / scene.height);
        if (d.pointerCount >= 2) {
          c.scaleFrame(d.scale / _lastScale);
          _lastScale = d.scale;
        }
      case Selection.webcam:
        final r = _webcamRectNow(scene);
        final margin = c.editor.webcam.margin * scene.width / 1920;
        final freeW = math.max(1.0, scene.width - r.width - 2 * margin);
        final freeH = math.max(1.0, scene.height - r.height - 2 * margin);
        final (ax, ay) = c.editor.webcam.anchor;
        c.moveWebcam(ax + d.focalPointDelta.dx / freeW, ay + d.focalPointDelta.dy / freeH);
        if (d.pointerCount >= 2) {
          c.scaleWebcam(d.scale / _lastScale);
          _lastScale = d.scale;
        }
      default:
        break;
    }
  }

  void _aimAt(Offset local, SceneGeometry scene, ZoomRegion zoom, {bool record = true}) {
    final f = scene.frameRect;
    if (f.width <= 0 || f.height <= 0) return;
    final focus = clampFocusToScale(
      ZoomFocus(((local.dx - f.left) / f.width).clamp(0.0, 1.0), ((local.dy - f.top) / f.height).clamp(0.0, 1.0)),
      zoom.scale,
    );
    if (record) {
      c.setZoomFocus(zoom.id, focus);
    } else {
      c.updateZoom(zoom.id, (z) => z.copyWith(focus: focus, focusSpace: FocusSpace.viewport, mode: ZoomMode.manual),
          record: false);
    }
  }

  // ----------------------------------------------------------------- layers

  Widget _cameraLayer(SceneGeometry scene, double time, TapColors t) {
    final cam = cameraAt(c.project, scene, time);
    final touch = c.editor.touch;
    final frame = touch.anything ? touchFrameAt(c.taps, touch, time) : TouchFrame.empty;
    final webcam = c.editor.webcam;
    final frameSelected = c.selection == Selection.frame;
    return Stack(fit: StackFit.expand, children: [
      Transform(
        transform: Matrix4.identity()
          ..translateByDouble(cam.x, cam.y, 0, 1)
          ..scaleByDouble(cam.scale, cam.scale, 1, 1),
        child: Stack(fit: StackFit.expand, children: [
          CustomPaint(painter: _ShadowPainter(scene)),
          ClipPath(
            clipper: _PathClipper(scene.frameClip()),
            child: Stack(children: [
              Positioned.fromRect(rect: scene.videoRect, child: VideoPlayer(c.video)),
              if (scene.statusZone != null) _statusExtension(scene, time),
            ]),
          ),
          if (scene.device != null) CustomPaint(painter: _DevicePainter(scene)),
          if (touch.anything) CustomPaint(painter: _TouchPainter(scene, touch, frame)),
          if (frameSelected) CustomPaint(painter: _SelectionPainter(scene.shadowRect, scene.shadowRadius, t.accent)),
        ]),
      ),
      if (webcam.visible && c.webcamVideo != null) _webcam(scene, webcam, cam.scale, t),
    ]);
  }

  /// Phone status bar backdrop: the app's top colour as frosted glass over a
  /// soft blur of what sits just below it (the export draws the same thing).
  Widget _statusExtension(SceneGeometry scene, double time) {
    final zone = scene.statusZone!;
    final content = scene.contentRect;
    final base = c.statusColorAt(time);
    final veil = base.computeLuminance() > 0.5 ? Colors.white : Colors.black;
    final stripH = content.height * 0.05;
    return Positioned.fromRect(
      rect: zone,
      child: ClipRect(
        child: Stack(fit: StackFit.expand, children: [
          // Blurred top of the content, stretched to the bar's height.
          ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: zone.height * 0.5, sigmaY: zone.height * 0.5, tileMode: TileMode.clamp),
            child: Transform(
              alignment: Alignment.topCenter,
              transform: Matrix4.diagonal3Values(1, zone.height / stripH, 1),
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topLeft,
                  maxWidth: double.infinity,
                  maxHeight: double.infinity,
                  child: Transform.translate(
                    offset: Offset(scene.videoRect.left - zone.left, scene.videoRect.top - content.top),
                    child: SizedBox(width: scene.videoRect.width, height: scene.videoRect.height, child: VideoPlayer(c.video)),
                  ),
                ),
              ),
            ),
          ),
          AnimatedContainer(duration: Motion.medium, color: base.withValues(alpha: 0.72)),
          ColoredBox(color: veil.withValues(alpha: 0.06)),
        ]),
      ),
    );
  }

  Widget _webcam(SceneGeometry scene, WebcamSettings w, double cameraScale, TapColors t) {
    final rect = webcamRect(scene, w, cameraScale);
    final radius = webcamRadius(rect, w);
    final selected = c.selection == Selection.webcam;
    return Positioned.fromRect(
      rect: rect,
      child: Stack(fit: StackFit.expand, clipBehavior: Clip.none, children: [
        CustomPaint(painter: _WebcamShadowPainter(w)),
        ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Transform.flip(flipX: w.mirror, child: _CoverVideo(controller: c.webcamVideo!)),
        ),
        if (w.frameStyle == WebcamFrameStyle.standard)
          DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: Colors.white.withValues(alpha: 0.26), width: rect.shortestSide / 300 * 1.5),
            ),
          ),
        if (selected)
          Positioned(
            left: -4,
            top: -4,
            right: -4,
            bottom: -4,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius + 4),
                  border: Border.all(color: t.accent, width: 2),
                ),
              ),
            ),
          ),
      ]),
    );
  }
}

/// Video scaled to cover its box (backgrounds and the webcam).
class _CoverVideo extends StatelessWidget {
  const _CoverVideo({required this.controller});
  final VideoPlayerController controller;

  @override
  Widget build(BuildContext context) {
    final size = controller.value.size;
    if (size.isEmpty) return const ColoredBox(color: Colors.black);
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(width: size.width, height: size.height, child: VideoPlayer(controller)),
    );
  }
}

class _FocusMarker extends StatelessWidget {
  const _FocusMarker({required this.scene, required this.zoom, required this.controller});
  final SceneGeometry scene;
  final ZoomRegion zoom;
  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final focus = clampFocusToScale(projectFocusToViewport(zoom, controller.editor.cropRegion), zoom.scale);
    final f = scene.frameRect;
    final w = f.width / zoom.scale;
    final h = f.height / zoom.scale;
    final t = context.tap;
    return AnimatedPositioned(
      duration: Motion.fast,
      curve: Motion.emphasized,
      left: f.left + focus.cx * f.width - w / 2,
      top: f.top + focus.cy * f.height - h / 2,
      width: w,
      height: h,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: Border.all(color: t.accent, width: 2),
            borderRadius: BorderRadius.circular(Shape.sm),
            color: t.accent.withValues(alpha: 0.08),
          ),
          child: Align(
            alignment: Alignment.topLeft,
            child: Container(
              margin: const EdgeInsets.all(6),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(6)),
              child: Text('${zoom.scale}×',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: t.onAccent)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Clay outline with corner dots around the selected frame.
class _SelectionPainter extends CustomPainter {
  _SelectionPainter(this.rect, this.radius, this.color);
  final Rect rect;
  final double radius;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = rect.inflate(4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(r, Radius.circular(radius + 4)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
    for (final p in [r.topLeft, r.topRight, r.bottomLeft, r.bottomRight]) {
      canvas.drawCircle(p, 5, Paint()..color = Colors.white);
      canvas.drawCircle(p, 5, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color);
    }
  }

  @override
  bool shouldRepaint(_SelectionPainter old) => true;
}

class _BackgroundPainter extends CustomPainter {
  _BackgroundPainter(this.background, this.image, this.blurPx);
  final Background background;
  final ui.Image? image;
  final double blurPx;

  @override
  void paint(Canvas canvas, Size size) => paintBackground(canvas, size, background, image: image, blurPx: blurPx);

  @override
  bool shouldRepaint(_BackgroundPainter old) => true;
}

class _ShadowPainter extends CustomPainter {
  _ShadowPainter(this.scene);
  final SceneGeometry scene;

  @override
  void paint(Canvas canvas, Size size) => paintShadow(canvas, scene);

  @override
  bool shouldRepaint(_ShadowPainter old) => true;
}

class _DevicePainter extends CustomPainter {
  _DevicePainter(this.scene);
  final SceneGeometry scene;

  @override
  void paint(Canvas canvas, Size size) => paintDevice(canvas, scene);

  @override
  bool shouldRepaint(_DevicePainter old) => true;
}

class _TouchPainter extends CustomPainter {
  _TouchPainter(this.scene, this.settings, this.frame);
  final SceneGeometry scene;
  final TouchSettings settings;
  final TouchFrame frame;

  @override
  void paint(Canvas canvas, Size size) {
    paintTapEffects(canvas, scene, settings, frame);
    paintPointer(canvas, scene, settings, frame);
  }

  @override
  bool shouldRepaint(_TouchPainter old) => true;
}

class _WebcamShadowPainter extends CustomPainter {
  _WebcamShadowPainter(this.settings);
  final WebcamSettings settings;

  @override
  void paint(Canvas canvas, Size size) => paintWebcamShadow(canvas, Offset.zero & size, settings);

  @override
  bool shouldRepaint(_WebcamShadowPainter old) => true;
}

class _PathClipper extends CustomClipper<Path> {
  _PathClipper(this.path);
  final Path path;

  @override
  Path getClip(Size size) => path;

  @override
  bool shouldReclip(_PathClipper old) => true;
}
