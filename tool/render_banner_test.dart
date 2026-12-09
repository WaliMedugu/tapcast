// Renders the README banner (docs/banner.png, 1280x640) and the Play Store
// feature graphic and icon (fastlane/metadata/android/en-US/images).
// Run: flutter test tool/render_banner_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tapcast/ui/brand/logo.dart';

const _w = 1280.0;
const _h = 640.0;
const _red = Color(0xFFE60023);
const _ivory = Color(0xFFFAF7F5);

Future<void> _loadFigtree() async {
  final loader = FontLoader('Figtree');
  for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    final bytes = File('assets/fonts/figtree/Figtree-$weight.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

void _text(Canvas c, String s, Offset at, double size, FontWeight weight, Color color,
    {double letterSpacing = 0, double maxWidth = 700}) {
  final p = TextPainter(
    text: TextSpan(
      text: s,
      style: TextStyle(
          fontFamily: 'Figtree',
          fontSize: size,
          fontWeight: weight,
          color: color,
          letterSpacing: letterSpacing,
          height: 1.15),
    ),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: maxWidth);
  p.paint(c, at);
}

double _chip(Canvas c, String label, Offset at) {
  final p = TextPainter(
    text: TextSpan(
        text: label,
        style: const TextStyle(
            fontFamily: 'Figtree', fontSize: 19, fontWeight: FontWeight.w600, color: _ivory)),
    textDirection: TextDirection.ltr,
  )..layout();
  final r = RRect.fromRectAndRadius(
      Rect.fromLTWH(at.dx, at.dy, p.width + 32, 42), const Radius.circular(21));
  c.drawRRect(r, Paint()..color = Colors.white.withValues(alpha: 0.07));
  c.drawRRect(
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = Colors.white.withValues(alpha: 0.14));
  p.paint(c, at + const Offset(16, 10));
  return p.width + 32;
}

void _phone(Canvas c) {
  // Background card the phone sits on, like an exported Tapcast frame.
  const card = Rect.fromLTWH(800, 70, 400, 500);
  final cardR = RRect.fromRectAndRadius(card, const Radius.circular(36));
  c.drawRRect(
      cardR,
      Paint()
        ..shader = ui.Gradient.linear(card.topLeft, card.bottomRight,
            [const Color(0xFFFF5A6E), _red, const Color(0xFF7A0016)], [0, 0.55, 1]));

  // Soft shadow + phone body.
  const body = Rect.fromLTWH(890, 110, 220, 440);
  final bodyR = RRect.fromRectAndRadius(body, const Radius.circular(34));
  c.drawRRect(bodyR.shift(const Offset(0, 18)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 22));
  c.drawRRect(bodyR, Paint()..color = const Color(0xFF111111));
  final screen = body.deflate(8);
  final screenR = RRect.fromRectAndRadius(screen, const Radius.circular(27));
  c.save();
  c.clipRRect(screenR);
  c.drawRect(screen, Paint()..color = _ivory);
  // A pretend app UI, zoomed in around the tap.
  final ink = Paint()..color = const Color(0xFF141413).withValues(alpha: 0.10);
  c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(screen.left + 18, screen.top + 46, 120, 16),
      const Radius.circular(8)), Paint()..color = const Color(0xFF141413).withValues(alpha: 0.75));
  for (var i = 0; i < 4; i++) {
    c.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(screen.left + 18, screen.top + 84 + i * 62, screen.width - 36, 48),
            const Radius.circular(12)),
        ink);
  }
  final button = Rect.fromLTWH(screen.left + 18, screen.bottom - 86, screen.width - 36, 50);
  c.drawRRect(RRect.fromRectAndRadius(button, const Radius.circular(25)), Paint()..color = _red);
  // Tap ripple on the button.
  final tap = Offset(button.center.dx + 30, button.center.dy);
  for (final (r, a) in [(44.0, 0.18), (30.0, 0.32)]) {
    c.drawCircle(tap, r, Paint()..color = Colors.white.withValues(alpha: a));
  }
  c.drawCircle(tap, 15, Paint()..color = Colors.white.withValues(alpha: 0.95));
  c.restore();
  // Status pill and home bar.
  c.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(body.center.dx, screen.top + 16), width: 64, height: 18),
          const Radius.circular(9)),
      Paint()..color = const Color(0xFF111111));
  c.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(body.center.dx, screen.bottom - 10), width: 80, height: 5),
          const Radius.circular(3)),
      Paint()..color = const Color(0xFF141413).withValues(alpha: 0.6));
}

void _paintBanner(Canvas c) {
    c.drawRect(
        const Rect.fromLTWH(0, 0, _w, _h),
        Paint()
          ..shader = ui.Gradient.linear(const Offset(0, 0), const Offset(_w, _h),
              [const Color(0xFF2A2726), const Color(0xFF171515)]));
    // Red glow behind the phone.
    c.drawCircle(
        const Offset(1000, 320),
        420,
        Paint()
          ..shader = ui.Gradient.radial(const Offset(1000, 320), 420,
              [_red.withValues(alpha: 0.28), _red.withValues(alpha: 0)]));

    c.save();
    c.translate(80, 92);
    const LogoPainter().paint(c, const Size(84, 84));
    c.restore();
    _text(c, 'Tapcast', const Offset(184, 98), 62, FontWeight.w800, _ivory, letterSpacing: -1.5);
    _text(c, 'Screen recordings that\nlook edited.', const Offset(80, 220), 58, FontWeight.w800,
        _ivory, letterSpacing: -1.2);
    _text(c, 'Record your Android screen. Tapcast zooms in on every tap,\nframes it on a device and exports a polished MP4.',
        const Offset(80, 370), 23, FontWeight.w500, _ivory.withValues(alpha: 0.72));

    var x = 80.0;
    for (final label in ['Auto-zoom on taps', 'Device frames', 'Up to 4K', 'Free & open source']) {
      x += _chip(c, label, Offset(x, 480)) + 12;
    }
    _phone(c);
}

Future<void> _save(int w, int h, void Function(Canvas) paint, String path) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final image = await recorder.endRecording().toImage(w, h);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(bytes!.buffer.asUint8List());
}

const _store = 'fastlane/metadata/android/en-US/images';

void main() {
  test('render banner and store graphics', () async {
    await _loadFigtree();
    await _save(_w.toInt(), _h.toInt(), _paintBanner, 'docs/banner.png');
    // Play feature graphic: 1024x500, the banner scaled to fit.
    await _save(1024, 500, (c) {
      c.translate(0, -6);
      c.scale(0.8);
      _paintBanner(c);
    }, '$_store/featureGraphic.png');
    // Play icon: 512x512 full-bleed square (Play applies its own rounded mask).
    await _save(512, 512, (c) {
      c.drawRect(
          const Rect.fromLTWH(0, 0, 512, 512),
          Paint()
            ..shader = ui.Gradient.linear(Offset.zero, const Offset(512, 512),
                [const Color(0xFF3A3937), brandInk]));
      const LogoPainter(withBackground: false, foregroundScale: 0.86).paint(c, const Size(512, 512));
    }, '$_store/icon.png');
  });
}
