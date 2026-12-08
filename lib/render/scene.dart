// Geometry and painting shared by the live preview and the exporter, so both
// draw the same picture: canvas, padded frame or phone mock-up, corners,
// shadow, camera, tap effects, pointer and webcam bubble.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../core/model/crop_region.dart';
import '../core/model/device_frame.dart';
import '../core/model/editor_project.dart';
import '../core/model/export_settings.dart';
import '../core/model/frame_style.dart';
import '../core/model/overlay_settings.dart';
import '../core/motion/zoom_region_utils.dart';
import 'touch_track.dart';

class SceneGeometry {
  const SceneGeometry({
    required this.width,
    required this.height,
    required this.frameRect,
    required this.videoRect,
    required this.crop,
    required this.radius,
    required this.shadowRect,
    required this.shadowRadius,
    required this.shadows,
    required this.blurPx,
    Rect? contentRect,
    this.device,
    this.landscape = false,
    this.statusZone,
    this.homeIndicator,
    this.statusLight = true,
  }) : contentRect = contentRect ?? frameRect;

  final double width;
  final double height;

  /// Visible video area (the whole screen when a phone frame is on); also the zoom mask.
  final Rect frameRect;

  /// Where the cropped video is mapped. Inside a phone with its status bar on,
  /// this sits below the status bar; above it the video's top row is extended.
  final Rect contentRect;

  /// Where the whole uncropped video is drawn so [crop] lands on [contentRect].
  final Rect videoRect;
  final CropRegion crop;
  final double radius;

  /// Shape that casts the shadow (the phone body when a frame is on).
  final Rect shadowRect;
  final double shadowRadius;
  final List<({double offsetY, double blur, double alpha})> shadows;
  final double blurPx;
  final DeviceFrameSpec? device;
  final bool landscape;

  /// Phone status bar area (drawn by us) and home indicator, when shown.
  final Rect? statusZone;
  final Rect? homeIndicator;

  /// Status bar icons are white (true) or black.
  final bool statusLight;

  Size get size => Size(width, height);

  Path frameClip() => _squirclePath(frameRect, radius);
  Path shadowPath() => device == null ? frameClip() : _roundedPath(shadowRect, shadowRadius);

  /// Normalized recorded-screen point → canvas point (camera space).
  Offset sourcePoint(double cx, double cy) =>
      Offset(videoRect.left + cx * videoRect.width, videoRect.top + cy * videoRect.height);
}

Path _squirclePath(Rect r, double radius) {
  final pts = squirclePoints(r.left, r.top, r.width, r.height, radius);
  final path = Path();
  if (pts.isEmpty) return path;
  path.moveTo(pts.first.x, pts.first.y);
  for (final p in pts.skip(1)) {
    path.lineTo(p.x, p.y);
  }
  return path..close();
}

Path _roundedPath(Rect r, double radius) =>
    Path()..addRRect(RRect.fromRectAndRadius(r, Radius.circular(radius)));

/// The user's crop, minus the recorded status / navigation bars when those are hidden
/// (always minus them inside a phone frame, which draws its own).
CropRegion effectiveCrop(EditorProject project) {
  final e = project.editor;
  final c = e.cropRegion;
  final inDevice = e.device != null;
  final cutTop = (inDevice || !e.showStatusBar) ? project.statusBarFrac : 0.0;
  final cutBottom = (inDevice || !e.showNavBar) ? project.navBarFrac : 0.0;
  final top = math.max(c.y, cutTop);
  final bottom = math.min(c.y + c.height, 1 - cutBottom);
  if (bottom - top < 0.05) return c;
  return CropRegion(x: c.x, y: top, width: c.width, height: bottom - top);
}

/// Canvas aspect (before any resolution tier), from the aspect-ratio option.
({int width, int height}) canvasDimensions(EditorProject project) {
  final e = project.editor;
  final device = e.device;
  final crop = effectiveCrop(project);
  if (device != null && e.aspectRatio == 'native') {
    // The canvas hugs the phone body.
    final landscape = project.sourceWidth * crop.width > project.sourceHeight * crop.height;
    final body = _bodySize(device, landscape);
    final scale = 1920 / math.max(body.width, body.height);
    return (width: (body.width * scale / 2).round() * 2, height: (body.height * scale / 2).round() * 2);
  }
  return calculateSourceDimensions(
    math.max(2, project.sourceWidth),
    math.max(2, project.sourceHeight),
    e.aspectRatio,
    cropWidth: crop.width,
    cropHeight: crop.height,
  );
}

/// Phone body size in screen-width units (portrait screen width = 1).
Size _bodySize(DeviceFrameSpec d, bool landscape) {
  final screenH = d.screenHeight / d.screenWidth;
  final w = 1 + 2 * d.bezel;
  final h = screenH + 2 * d.bezel;
  return landscape ? Size(h, w) : Size(w, h);
}

/// [crop] trimmed (centred) so it fills a rect of [aspect] without distortion.
CropRegion _coverCrop(CropRegion crop, double srcW, double srcH, double aspect) {
  final cw = crop.width * srcW;
  final ch = crop.height * srcH;
  if (cw <= 0 || ch <= 0) return crop;
  if (cw / ch > aspect) {
    final newW = ch * aspect / srcW;
    return CropRegion(x: crop.x + (crop.width - newW) / 2, y: crop.y, width: newW, height: crop.height);
  }
  // Taller than the screen: keep the top (apps keep their headers there).
  final newH = cw / aspect / srcH;
  return CropRegion(x: crop.x, y: crop.y, width: crop.width, height: newH);
}

Rect _place(Rect r, Offset center, double scale, Offset shift) => Rect.fromCenter(
      center: center + (r.center - center) * scale + shift,
      width: r.width * scale,
      height: r.height * scale,
    );

/// Lays the scene out on a [width] x [height] canvas (any unit: preview px or export px).
SceneGeometry computeScene(EditorProject project, double width, double height, {bool autoStatusLight = true}) {
  final e = project.editor;
  final srcW = math.max(1, project.sourceWidth).toDouble();
  final srcH = math.max(1, project.sourceHeight).toDouble();
  final shadows = resolveShadowLayers(width, e.shadowIntensity);
  final blurPx = e.backgroundBlur * width / shadowReferenceWidth;
  final device = e.device;
  final crop0 = effectiveCrop(project);
  final shift = Offset(e.frameOffsetX * width, e.frameOffsetY * height);
  final scale = e.frameScale;

  if (device == null) {
    final layout = computePaddedLayout(
      canvasWidth: width,
      canvasHeight: height,
      padding: e.padding,
      crop: crop0,
      videoWidth: srcW,
      videoHeight: srcH,
    );
    final raw = Rect.fromLTWH(layout.frameX, layout.frameY, layout.frameWidth, layout.frameHeight);
    final pivot = raw.center;
    final frame = _place(raw, pivot, scale, shift);
    final video = _place(Rect.fromLTWH(layout.videoX, layout.videoY, layout.videoWidth, layout.videoHeight), pivot, scale, shift);
    final radius = scale == 1 && shift == Offset.zero
        ? scaleBorderRadius(frame.width, frame.height, e.borderRadius, canvasWidth: width, canvasHeight: height)
        : scaleBorderRadius(frame.width, frame.height, e.borderRadius);
    return SceneGeometry(
      width: width,
      height: height,
      frameRect: frame,
      videoRect: video,
      crop: crop0,
      radius: radius,
      shadowRect: frame,
      shadowRadius: radius,
      shadows: shadows,
      blurPx: blurPx,
    );
  }

  final landscape = srcW * crop0.width > srcH * crop0.height;
  final body = _bodySize(device, landscape);
  final layout = computePaddedLayout(
    canvasWidth: width,
    canvasHeight: height,
    padding: e.padding,
    crop: CropRegion.full,
    videoWidth: body.width * 1000,
    videoHeight: body.height * 1000,
  );
  final rawBody = Rect.fromLTWH(layout.frameX, layout.frameY, layout.frameWidth, layout.frameHeight);
  final pivot = rawBody.center;
  final bodyRect = _place(rawBody, pivot, scale, shift);
  final unit = math.min(bodyRect.width, bodyRect.height) / (1 + 2 * device.bezel); // screen short side
  final screen = bodyRect.deflate(device.bezel * unit);

  // The phone's own status bar sits on top; the recording fills the rest, uncropped in width.
  final statusH = device.statusBarFraction * (landscape ? screen.width : screen.height);
  final showStatus = e.showStatusBar && !landscape;
  final content = showStatus ? Rect.fromLTRB(screen.left, screen.top + statusH, screen.right, screen.bottom) : screen;
  final crop = _coverCrop(crop0, srcW, srcH, content.width / content.height);
  final videoW = content.width / crop.width;
  final videoH = content.height / crop.height;

  Rect? indicator;
  if (e.showNavBar) {
    final w = device.homeIndicatorWidth * unit;
    final h = device.homeIndicatorHeight * unit;
    final b = device.homeIndicatorBottom * unit;
    indicator = landscape
        ? Rect.fromCenter(center: Offset(screen.center.dx, screen.bottom - b - h / 2), width: w * 1.4, height: h)
        : Rect.fromCenter(center: Offset(screen.center.dx, screen.bottom - b - h / 2), width: w, height: h);
  }
  final statusLight = switch (e.statusBarText) { 'light' => true, 'dark' => false, _ => autoStatusLight };

  return SceneGeometry(
    width: width,
    height: height,
    frameRect: screen,
    contentRect: content,
    videoRect: Rect.fromLTWH(content.left - crop.x * videoW, content.top - crop.y * videoH, videoW, videoH),
    crop: crop,
    radius: device.screenRadius * unit,
    shadowRect: bodyRect,
    shadowRadius: device.bodyRadius * unit,
    shadows: shadows,
    blurPx: blurPx,
    device: device,
    landscape: landscape,
    statusZone: showStatus ? Rect.fromLTRB(screen.left, screen.top, screen.right, screen.top + statusH) : null,
    homeIndicator: indicator,
    statusLight: statusLight,
  );
}

/// Camera transform at a timeline time: frame and shadow scale and move, the background stays.
({double scale, double x, double y}) cameraAt(
    EditorProject project, SceneGeometry scene, double timelineMs) {
  final target = findDominantRegion(
      project.editor.zoomRegions, timelineMs, project.editor.zoomTiming);
  final region = target.region;
  if (region == null || target.strength <= 0) return (scale: 1, x: 0, y: 0);
  return computeZoomTransform(
    stageWidth: scene.width,
    stageHeight: scene.height,
    maskX: scene.frameRect.left,
    maskY: scene.frameRect.top,
    maskWidth: scene.frameRect.width,
    maskHeight: scene.frameRect.height,
    zoomScale: target.scale,
    progress: target.strength,
    focusX: region.focus.cx,
    focusY: region.focus.cy,
  );
}

// ------------------------------------------------------------------ background

/// Paints the background (solid, gradient or photo with optional blur).
/// Video backgrounds are drawn by the caller; this paints a dark fallback.
void paintBackground(Canvas canvas, Size size, Background background,
    {ui.Image? image, double blurPx = 0}) {
  final rect = Offset.zero & size;
  switch (background) {
    case SolidBackground(:final argb):
      canvas.drawRect(rect, Paint()..color = Color(argb));
    case LinearGradientBackground(:final angleDeg, :final colors, :final stops):
      // CSS angles: 0deg points up, 90deg points right.
      final rad = (angleDeg - 90) * math.pi / 180;
      final dir = Offset(math.cos(rad), math.sin(rad));
      final half = (size.width * dir.dx.abs() + size.height * dir.dy.abs()) / 2;
      final c = rect.center;
      canvas.drawRect(
        rect,
        Paint()..shader = ui.Gradient.linear(c - dir * half, c + dir * half, [for (final v in colors) Color(v)], stops),
      );
    case ImageBackground():
      if (image == null) {
        canvas.drawRect(rect, Paint()..color = const Color(0xFF1E1E24));
        return;
      }
      final src = Size(image.width.toDouble(), image.height.toDouble());
      final fitted = applyBoxFit(BoxFit.cover, src, size);
      final srcRect = Alignment.center.inscribe(fitted.source, Offset.zero & src);
      final paint = Paint()..filterQuality = FilterQuality.medium;
      if (blurPx > 0) {
        canvas.saveLayer(rect, Paint());
        canvas.clipRect(rect);
        paint.imageFilter = ui.ImageFilter.blur(sigmaX: blurPx, sigmaY: blurPx, tileMode: TileMode.clamp);
      }
      canvas.drawImageRect(image, srcRect, rect, paint);
      if (blurPx > 0) canvas.restore();
    case VideoBackground():
      canvas.drawRect(rect, Paint()..color = const Color(0xFF000000));
  }
}

/// The frame's two-layer drop shadow.
void paintShadow(Canvas canvas, SceneGeometry scene) {
  final path = scene.shadowPath();
  for (final s in scene.shadows) {
    canvas.drawPath(
      path.shift(Offset(0, s.offsetY)),
      Paint()
        ..color = const Color(0xFF000000).withValues(alpha: s.alpha.clamp(0.0, 1.0))
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, (s.blur / 2).clamp(0.1, 400)),
    );
  }
}

// --------------------------------------------------------------- phone frame

/// Phone body with a transparent screen hole, side buttons and the camera cutout.
void paintDevice(Canvas canvas, SceneGeometry scene) {
  final d = scene.device;
  if (d == null) return;
  final body = scene.shadowRect;
  final unit = math.min(body.width, body.height) / (1 + 2 * d.bezel);
  final bodyR = scene.shadowRadius;

  // Side buttons sit just outside the body.
  final btn = Paint()..color = Color(d.edgeColor);
  final t = unit * 0.012;
  if (!scene.landscape) {
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(body.right - t * 0.4, body.top + body.height * 0.2, t, body.height * 0.1), Radius.circular(t)), btn);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(body.right - t * 0.4, body.top + body.height * 0.33, t, body.height * 0.06), Radius.circular(t)), btn);
  } else {
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(body.left + body.width * 0.2, body.top - t * 0.6, body.width * 0.1, t), Radius.circular(t)), btn);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(body.left + body.width * 0.33, body.top - t * 0.6, body.width * 0.06, t), Radius.circular(t)), btn);
  }

  final outer = RRect.fromRectAndRadius(body, Radius.circular(bodyR));
  final screenPath = scene.frameClip();
  final ring = Path.combine(PathOperation.difference, Path()..addRRect(outer), screenPath);

  // Metal band, then the black glass bezel inside it.
  canvas.drawPath(
    ring,
    Paint()
      ..shader = ui.Gradient.linear(
        body.topLeft,
        body.bottomRight,
        [Color(d.edgeColor), Color.lerp(Color(d.edgeColor), const Color(0xFFFFFFFF), 0.35)!, Color(d.edgeColor)],
        const [0, 0.5, 1],
      ),
  );
  final band = unit * (d.flatEdges ? 0.009 : 0.012);
  final inner = RRect.fromRectAndRadius(body.deflate(band), Radius.circular(math.max(0, bodyR - band)));
  canvas.drawPath(
    Path.combine(PathOperation.difference, Path()..addRRect(inner), screenPath),
    Paint()..color = Color(d.bodyColor),
  );

  // Camera cutout, centred on the short edge at the top.
  final s = scene.frameRect;
  final cutW = d.cutoutWidth * unit;
  final cutH = d.cutoutHeight * unit;
  final gap = d.cutoutTop * unit;
  final Rect cut = scene.landscape
      ? Rect.fromCenter(center: Offset(s.left + gap + cutH / 2, s.center.dy), width: cutH, height: cutW)
      : Rect.fromCenter(center: Offset(s.center.dx, s.top + gap + cutH / 2), width: cutW, height: cutH);
  canvas.drawRRect(
    RRect.fromRectAndRadius(cut, Radius.circular(math.min(cut.width, cut.height) / 2)),
    Paint()..color = const Color(0xFF000000),
  );
  if (d.cutout == CutoutKind.punchHole) {
    canvas.drawCircle(cut.center, cut.shortestSide * 0.22, Paint()..color = const Color(0xFF1B2333));
  } else {
    // The island's lens glint.
    canvas.drawCircle(Offset(cut.right - cut.height * 0.55, cut.center.dy), cut.height * 0.2,
        Paint()..color = const Color(0xFF111A2B));
  }

  if (scene.statusZone != null) paintStatusBar(canvas, scene, cut);
  final home = scene.homeIndicator;
  if (home != null) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(home, Radius.circular(home.height / 2)),
      Paint()..color = (scene.statusLight ? const Color(0xFFFFFFFF) : const Color(0xFF000000)).withValues(alpha: 0.85),
    );
  }

  // Glass: a faint diagonal sheen and a hairline where the glass meets the bezel.
  canvas.save();
  canvas.clipPath(screenPath);
  canvas.drawRect(
    s,
    Paint()
      ..shader = ui.Gradient.linear(
        s.topLeft,
        s.bottomRight,
        const [Color(0x0FFFFFFF), Color(0x00FFFFFF), Color(0x00FFFFFF), Color(0x08FFFFFF)],
        const [0, 0.35, 0.7, 1],
      ),
  );
  canvas.restore();
  canvas.drawPath(
    screenPath,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.6, unit * 0.0025)
      ..color = const Color(0x33000000),
  );
}

/// The phone's own status bar: iOS (time left of the island, signal, Wi-Fi,
/// battery on the right) or One UI (time and icons along the top edge).
void paintStatusBar(Canvas canvas, SceneGeometry scene, Rect cutout) {
  final zone = scene.statusZone!;
  final d = scene.device!;
  final color = scene.statusLight ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
  final h = zone.height;
  final fill = Paint()..color = color;

  void text(String value, Offset centerLeft, double size, FontWeight weight, {bool centered = false}) {
    final tp = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(color: color, fontSize: size, fontWeight: weight, letterSpacing: -0.2, height: 1),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final dx = centered ? centerLeft.dx - tp.width / 2 : centerLeft.dx;
    tp.paint(canvas, Offset(dx, centerLeft.dy - tp.height / 2));
  }

  void signal(Offset origin, double barW, double maxH) {
    for (var i = 0; i < 4; i++) {
      final bh = maxH * (0.4 + 0.2 * i);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(origin.dx + i * barW * 1.55, origin.dy + maxH - bh, barW, bh),
          Radius.circular(barW * 0.35),
        ),
        fill,
      );
    }
  }

  void wifi(Offset center, double r) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.22
      ..strokeCap = StrokeCap.round
      ..color = color;
    for (final k in [1.0, 0.66]) {
      canvas.drawArc(Rect.fromCircle(center: center, radius: r * k), -math.pi * 0.75, math.pi * 0.5, false, p);
    }
    canvas.drawCircle(center + Offset(0, -r * 0.1), r * 0.14, fill);
  }

  void battery(Offset topLeft, double w, double bh, {double level = 0.86}) {
    final body = RRect.fromRectAndRadius(Rect.fromLTWH(topLeft.dx, topLeft.dy, w, bh), Radius.circular(bh * 0.3));
    canvas.drawRRect(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = bh * 0.09
        ..color = color.withValues(alpha: 0.45),
    );
    final inset = bh * 0.16;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(topLeft.dx + inset, topLeft.dy + inset, (w - inset * 2) * level, bh - inset * 2),
        Radius.circular(bh * 0.18),
      ),
      fill,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(topLeft.dx + w + bh * 0.08, topLeft.dy + bh * 0.32, bh * 0.12, bh * 0.36),
          Radius.circular(bh * 0.06)),
      fill..color = color.withValues(alpha: 0.45),
    );
    fill.color = color;
  }

  if (d.isIos) {
    // iOS: icons share the island's centre line, in the two "ears".
    final cy = cutout.center.dy;
    final leftEar = (zone.left + cutout.left) / 2;
    text('9:41', Offset(leftEar, cy), h * 0.3, FontWeight.w600, centered: true);
    final rightEar = (cutout.right + zone.right) / 2;
    final iconH = h * 0.2;
    final total = iconH * 1.6 + iconH * 1.1 + iconH * 2.1 + iconH * 0.9;
    var x = rightEar - total / 2;
    signal(Offset(x, cy - iconH / 2), iconH * 0.26, iconH);
    x += iconH * 1.6 + iconH * 0.35;
    wifi(Offset(x + iconH * 0.55, cy + iconH * 0.45), iconH * 0.85);
    x += iconH * 1.1 + iconH * 0.35;
    battery(Offset(x, cy - iconH * 0.5), iconH * 2.1, iconH);
  } else {
    // One UI: small time at the left edge, icons and percentage at the right.
    final cy = cutout.center.dy;
    final margin = zone.width * 0.06;
    text('12:45', Offset(zone.left + margin, cy), h * 0.36, FontWeight.w500);
    final iconH = h * 0.3;
    final pct = TextPainter(
      text: TextSpan(text: '86%', style: TextStyle(color: color, fontSize: h * 0.32, fontWeight: FontWeight.w500, height: 1)),
      textDirection: TextDirection.ltr,
    )..layout();
    var x = zone.right - margin - pct.width;
    pct.paint(canvas, Offset(x, cy - pct.height / 2));
    x -= iconH * 1.05 + iconH * 0.3;
    battery(Offset(x, cy - iconH * 0.42), iconH * 0.95, iconH * 0.84);
    x -= iconH * 1.3;
    signal(Offset(x, cy - iconH / 2), iconH * 0.22, iconH);
    x -= iconH * 1.1;
    wifi(Offset(x + iconH * 0.4, cy + iconH * 0.42), iconH * 0.8);
  }
}

// ----------------------------------------------------------- touch overlay

Color parseHexColor(String hex) {
  final v = int.tryParse(hex.replaceFirst('#', ''), radix: 16) ?? 0xFFFFFF;
  return Color(0xFF000000 | v);
}

/// Effect and pointer size reference: a cursor height scaled to the canvas.
double touchBaseSize(SceneGeometry scene, TouchSettings s) =>
    28 * s.pointerSize * (math.max(scene.width, scene.height) / 1920);

/// Draws tap effects (camera space).
void paintTapEffects(Canvas canvas, SceneGeometry scene, TouchSettings s, TouchFrame frame) {
  if (s.effect == TapEffect.none) return;
  final h = touchBaseSize(scene, s);
  final color = parseHexColor(s.effectColor);
  final sw = math.max(2.0, h * 0.08);
  for (final (cx, cy, p) in frame.effects) {
    final c = scene.sourcePoint(cx, cy);
    final reveal = 1 - p;
    final alpha = p * s.effectOpacity;
    final base = math.max(12.0, h * 0.55 * s.effectScale);
    Paint ring(double width, double a) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = color.withValues(alpha: a.clamp(0.0, 1.0));
    switch (s.effect) {
      case TapEffect.ripple:
        final r = math.max(0.5, (1 - p * p * p) * h * 1.95 * s.effectScale);
        canvas.drawCircle(c, r, Paint()..color = color.withValues(alpha: (p * 0.35 * s.effectOpacity).clamp(0.0, 1.0)));
      case TapEffect.spotlight:
        final glow = base + reveal * h * s.effectScale;
        final inner = math.max(base * 0.72, glow * 0.76);
        canvas.drawCircle(c, glow, ring(math.max(1.25, sw * 0.68), alpha * 0.28));
        canvas.drawCircle(c, inner, ring(math.max(1.5, sw * 0.75), alpha * 0.5));
      case TapEffect.echo:
        final outer = base + reveal * h * 1.22 * s.effectScale;
        final inner = math.max(base * 0.58, outer * 0.62);
        canvas.drawCircle(c, outer, ring(sw, alpha * 0.72));
        canvas.drawCircle(c, inner, ring(math.max(1.4, sw * 0.72), alpha * 0.42));
        canvas.drawCircle(c, math.max(3.0, base * 0.18), Paint()..color = color.withValues(alpha: (alpha * 0.14).clamp(0.0, 1.0)));
      case TapEffect.burst:
        final radius = math.max(12.0, h * s.effectScale);
        final phase = 1 - p;
        double ease(double v) => 1 - math.pow(1 - v, 3).toDouble();
        final start = math.max(6.0, radius * 0.2);
        final innerR = start + radius * 1.7 * ease(math.max(0, (phase - 0.18) / 0.82));
        final outerR = start + radius * (0.12 + 1.7 * ease(phase));
        final paint = Paint()
          ..strokeWidth = sw
          ..strokeCap = StrokeCap.round
          ..color = color.withValues(alpha: alpha.clamp(0.0, 1.0));
        for (var k = 0; k < 10; k++) {
          final a = -math.pi / 2 + k * math.pi / 5;
          final dir = Offset(math.cos(a), math.sin(a));
          canvas.drawLine(c + dir * innerR, c + dir * outerR, paint);
        }
      case TapEffect.none:
        break;
    }
  }
}

/// Pointer sprite height and hotspot for a style.
({double heightFactor, Offset hotspot}) pointerMetrics(PointerStyle style) => switch (style) {
      PointerStyle.touch => (heightFactor: 0.9, hotspot: const Offset(0.5, 0.5)),
      PointerStyle.classic => (heightFactor: 1.0, hotspot: const Offset(0.12, 0.06)),
      PointerStyle.inverted => (heightFactor: 1.0, hotspot: const Offset(0.12, 0.06)),
      PointerStyle.minimal => (heightFactor: 0.8, hotspot: const Offset(0.16, 0.12)),
    };

/// Draws a pointer of [height] whose box starts at [origin] (top-left).
void paintPointerSprite(Canvas canvas, PointerStyle style, Offset origin, double height, {double alpha = 1}) {
  canvas.save();
  canvas.translate(origin.dx, origin.dy);
  final shadow = Paint()
    ..color = const Color(0xFF000000).withValues(alpha: 0.35 * alpha)
    ..maskFilter = MaskFilter.blur(BlurStyle.normal, height * 0.06);
  switch (style) {
    case PointerStyle.touch:
      final r = height / 2;
      final c = Offset(r, r);
      canvas.drawCircle(c + Offset(0, height * 0.05), r * 0.9, shadow);
      canvas.drawCircle(c, r * 0.9, Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.55 * alpha));
      canvas.drawCircle(c, r * 0.9, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = height * 0.06
        ..color = const Color(0xFFFFFFFF).withValues(alpha: 0.95 * alpha));
    case PointerStyle.classic:
    case PointerStyle.inverted:
      final w = height;
      final arrow = Path()
        ..moveTo(0.12 * w, 0.06 * w)
        ..lineTo(0.12 * w, 0.86 * w)
        ..lineTo(0.31 * w, 0.68 * w)
        ..lineTo(0.45 * w, 0.98 * w)
        ..lineTo(0.58 * w, 0.92 * w)
        ..lineTo(0.45 * w, 0.63 * w)
        ..lineTo(0.70 * w, 0.63 * w)
        ..close();
      final fill = style == PointerStyle.classic ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
      final edge = style == PointerStyle.classic ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
      canvas.drawPath(arrow.shift(Offset(0, height * 0.04)), shadow);
      canvas.drawPath(arrow, Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = height * 0.09
        ..color = edge.withValues(alpha: alpha));
      canvas.drawPath(arrow, Paint()..color = fill.withValues(alpha: alpha));
    case PointerStyle.minimal:
      final w = height;
      final tri = Path()
        ..moveTo(0.16 * w, 0.12 * w)
        ..lineTo(0.84 * w, 0.42 * w)
        ..lineTo(0.5 * w, 0.52 * w)
        ..lineTo(0.38 * w, 0.88 * w)
        ..close();
      canvas.drawPath(tri.shift(Offset(0, height * 0.04)), shadow);
      canvas.drawPath(tri, Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = height * 0.08
        ..color = const Color(0xFFFFFFFF).withValues(alpha: alpha));
      canvas.drawPath(tri, Paint()..color = const Color(0xFF111111).withValues(alpha: alpha));
  }
  canvas.restore();
}

void paintPointer(Canvas canvas, SceneGeometry scene, TouchSettings s, TouchFrame frame) {
  if (!s.showPointer || frame.pointerAlpha <= 0) return;
  final m = pointerMetrics(s.pointerStyle);
  final h = touchBaseSize(scene, s) * m.heightFactor * frame.pointerScale;
  final at = scene.sourcePoint(frame.pointerX, frame.pointerY);
  paintPointerSprite(canvas, s.pointerStyle, at - Offset(m.hotspot.dx * h, m.hotspot.dy * h), h, alpha: frame.pointerAlpha);
}

// ------------------------------------------------------------------- webcam

/// Webcam bubble rectangle on the canvas (output space).
Rect webcamRect(SceneGeometry scene, WebcamSettings w, double cameraScale) {
  final minDim = math.min(scene.width, scene.height);
  final margin = w.margin * scene.width / 1920;
  final factor = w.reactToZoom ? 1 - (1 - 1 / math.max(1, cameraScale)) * 0.7 : 1.0;
  final width = math.min(minDim - 2 * margin, minDim * w.size / 100 * factor);
  final height = w.shape == WebcamShape.rectangle
      ? math.min(minDim - 2 * margin, minDim * w.height / 100 * factor)
      : width;
  final (ax, ay) = w.anchor;
  return Rect.fromLTWH(
    margin + (scene.width - width - 2 * margin) * ax,
    margin + (scene.height - height - 2 * margin) * ay,
    width,
    height,
  );
}

double webcamRadius(Rect r, WebcamSettings w) =>
    w.shape == WebcamShape.circle ? r.shortestSide / 2 : r.shortestSide / 2 * w.roundness / 100;

void paintWebcamShadow(Canvas canvas, Rect r, WebcamSettings w) {
  final s = (w.shadow * 2).clamp(0.0, 1.0);
  if (s <= 0) return;
  final size = r.shortestSide;
  final path = Path()..addRRect(RRect.fromRectAndRadius(r, Radius.circular(webcamRadius(r, w))));
  for (final (off, blur, alpha) in [(0.06, 0.14, 0.24), (0.01, 0.015, 0.38)]) {
    canvas.drawPath(
      path.shift(Offset(0, size * off * s)),
      Paint()
        ..color = const Color(0xFF000000).withValues(alpha: alpha * s)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, math.max(0.1, size * blur * s / 2)),
    );
  }
}

// --------------------------------------------------------------- export art

Future<ui.Image?> loadImageFile(String path) async {
  try {
    final file = File(path);
    if (!await file.exists()) return null;
    final codec = await ui.instantiateImageCodec(await file.readAsBytes());
    return (await codec.getNextFrame()).image;
  } catch (_) {
    return null;
  }
}

Future<void> _writePng(int width, int height, String outPath, void Function(Canvas c) paint) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final rendered = await recorder.endRecording().toImage(width, height);
  final bytes = await rendered.toByteData(format: ui.ImageByteFormat.png);
  await File(outPath).writeAsBytes(Uint8List.view(bytes!.buffer));
}

/// Renders the background at export size to a PNG the GPU exporter samples.
Future<void> renderBackgroundPng(EditorProject project, int width, int height, String outPath) async {
  final background = Background.parse(project.editor.wallpaper);
  ui.Image? image;
  if (background is ImageBackground) image = await loadImageFile(background.path);
  await _writePng(width, height, outPath, (c) {
    paintBackground(c, Size(width.toDouble(), height.toDouble()), background,
        image: image, blurPx: project.editor.backgroundBlur * width / shadowReferenceWidth);
  });
}

/// Phone body overlay (transparent screen) at export size.
Future<void> renderDeviceOverlayPng(SceneGeometry scene, String outPath) =>
    _writePng(scene.width.round(), scene.height.round(), outPath, (c) => paintDevice(c, scene));

/// Pointer sprite PNG; returns its hotspot as fractions.
Future<Offset> renderPointerPng(PointerStyle style, int height, String outPath) async {
  final m = pointerMetrics(style);
  await _writePng(height, height, outPath, (c) {
    paintPointerSprite(c, style, Offset.zero, height.toDouble());
  });
  return m.hotspot;
}
