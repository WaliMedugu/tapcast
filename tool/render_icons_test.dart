// Renders the launcher icons from the logo painter.
// Run: flutter test tool/render_icons_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tapcast/ui/brand/logo.dart';

Future<void> _render(LogoPainter painter, int size, String path) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  painter.paint(canvas, Size(size.toDouble(), size.toDouble()));
  final image = await recorder.endRecording().toImage(size, size);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(bytes!.buffer.asUint8List());
}

void main() {
  test('render launcher icons', () async {
    const res = 'android/app/src/main/res';
    const legacy = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192};
    const adaptive = {'mdpi': 108, 'hdpi': 162, 'xhdpi': 216, 'xxhdpi': 324, 'xxxhdpi': 432};
    for (final e in legacy.entries) {
      await _render(const LogoPainter(), e.value, '$res/mipmap-${e.key}/ic_launcher.png');
    }
    for (final e in adaptive.entries) {
      // Foreground only; the background colour comes from a resource. 66% safe zone.
      await _render(const LogoPainter(withBackground: false, foregroundScale: 0.62), e.value,
          '$res/mipmap-${e.key}/ic_launcher_foreground.png');
    }
    await _render(const LogoPainter(), 512, 'assets/brand/tapcast-logo-512.png');
  });
}
