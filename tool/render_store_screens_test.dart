// Composes Play Store screenshots (1080x1920) from raw phone captures.
//
// 1. Put raw captures in store/raw/1.png … store/raw/8.png (store/ is gitignored).
//    1.png is a frame from an exported Tapcast video (shown as-is, it already has
//    a phone mockup); 9.png, if present, is the raw "before" frame for shot 1.
//    The rest are app screens and get a phone bezel.
// 2. flutter test tool/render_store_screens_test.dart
// 3. Output: fastlane/metadata/android/<locale>/images/phoneScreenshots/N.png
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _w = 1080.0;
const _h = 1920.0;
const _red = Color(0xFFE60023);
const _ivory = Color(0xFFFAF7F5);

/// Caption per shot and locale: (highlighted part, rest).
const Map<int, Map<String, (String, String)>> _captions = {
  1: {
    'en-US': ('Auto zoom', '\non every tap'),
    'pt-BR': ('Zoom automático', '\nem cada toque'),
    'es-419': ('Zoom automático', '\nen cada toque'),
  },
  2: {
    'en-US': ('Screen recordings', '\nthat look edited'),
    'pt-BR': ('Gravações de tela', '\ncom cara de editadas'),
    'es-419': ('Grabaciones de pantalla', '\nque parecen editadas'),
  },
  3: {
    'en-US': ('Phone mockups', '\nin one tap'),
    'pt-BR': ('Mockup de celular', '\nem um toque'),
    'es-419': ('Mockup de teléfono', '\nen un toque'),
  },
  4: {
    'en-US': ('Studio backgrounds', '\n& wallpapers'),
    'pt-BR': ('Fundos de estúdio', '\ne papéis de parede'),
    'es-419': ('Fondos de estudio', '\ny fondos de pantalla'),
  },
  5: {
    'en-US': ('Show every tap', '\nso viewers follow'),
    'pt-BR': ('Mostre cada toque', '\npara quem assiste'),
    'es-419': ('Muestra cada toque', '\npara quien mira'),
  },
  6: {
    'en-US': ('Trim, split', '\n& change speed'),
    'pt-BR': ('Corte, divida', '\ne mude a velocidade'),
    'es-419': ('Recorta, divide', '\ny cambia la velocidad'),
  },
  7: {
    'en-US': ('Export in 4K', '\nwith no watermark'),
    'pt-BR': ('Exporte em 4K', '\nsem marca d\'água'),
    'es-419': ('Exporta en 4K', '\nsin marca de agua'),
  },
  8: {
    'en-US': ('No ads. No account.', '\nFully private.'),
    'pt-BR': ('Sem anúncios. Sem conta.', '\nTotalmente privado.'),
    'es-419': ('Sin anuncios. Sin cuenta.', '\nTotalmente privado.'),
  },
};

const Map<String, (String, String)> _beforeAfter = {
  'en-US': ('Before', 'After'),
  'pt-BR': ('Antes', 'Depois'),
  'es-419': ('Antes', 'Después'),
};

Future<void> _loadFigtree() async {
  final loader = FontLoader('Figtree');
  for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    final bytes = File('assets/fonts/figtree/Figtree-$weight.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

Future<ui.Image?> _load(String path) async {
  final f = File(path);
  if (!f.existsSync()) return null;
  final codec = await ui.instantiateImageCodec(f.readAsBytesSync());
  return (await codec.getNextFrame()).image;
}

void _background(Canvas c) {
  c.drawRect(
      const Rect.fromLTWH(0, 0, _w, _h),
      Paint()
        ..shader = ui.Gradient.linear(
            Offset.zero, const Offset(_w, _h), [const Color(0xFF2A2726), const Color(0xFF151313)]));
  c.drawCircle(
      const Offset(_w / 2, 1250),
      900,
      Paint()
        ..shader = ui.Gradient.radial(const Offset(_w / 2, 1250), 900,
            [_red.withValues(alpha: 0.30), _red.withValues(alpha: 0)]));
}

/// Draws the caption centred at the top and returns its bottom edge.
double _caption(Canvas c, (String, String) caption) {
  const style = TextStyle(fontFamily: 'Figtree', fontWeight: FontWeight.w800, height: 1.08, letterSpacing: -1.6);
  var size = 92.0;
  late TextPainter p;
  do {
    p = TextPainter(
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
      text: TextSpan(style: style.copyWith(fontSize: size), children: [
        TextSpan(text: caption.$1, style: const TextStyle(color: _red)),
        TextSpan(text: caption.$2, style: const TextStyle(color: _ivory)),
      ]),
    )..layout(maxWidth: 960);
    size -= 4;
  } while (p.computeLineMetrics().length > 2 && size > 56);
  p.paint(c, Offset((_w - p.width) / 2, 130));
  return 130 + p.height;
}

/// Draws [img] to cover [dst] without distortion; [alignY] picks which part
/// stays visible when the image is taller than the box (0 = top, 1 = bottom).
void _image(Canvas c, ui.Image img, Rect dst, double radius, {double alignY = 0}) {
  final iw = img.width.toDouble(), ih = img.height.toDouble();
  final scale = math.max(dst.width / iw, dst.height / ih);
  final sw = dst.width / scale, sh = dst.height / scale;
  final src = Rect.fromLTWH((iw - sw) / 2, (ih - sh) * alignY, sw, sh);
  c.save();
  c.clipRRect(RRect.fromRectAndRadius(dst, Radius.circular(radius)));
  c.drawImageRect(img, src, dst, Paint()..filterQuality = FilterQuality.high);
  c.restore();
}

void _shadow(Canvas c, RRect r) {
  c.drawRRect(
      r.shift(const Offset(0, 30)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 40));
}

/// App screen inside a simple phone bezel, running off the bottom edge.
void _phone(Canvas c, ui.Image screen, double top, {double width = 780, double dx = 0, double angle = 0}) {
  final h = width * screen.height / screen.width;
  final body = Rect.fromLTWH((_w - width) / 2 + dx, top, width, h);
  final bodyR = RRect.fromRectAndRadius(body, const Radius.circular(96));
  c.save();
  c.translate(body.center.dx, body.center.dy);
  c.rotate(angle);
  c.translate(-body.center.dx, -body.center.dy);
  _shadow(c, bodyR);
  c.drawRRect(bodyR, Paint()..color = const Color(0xFF0E0E0E));
  c.drawRRect(
      bodyR.deflate(2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = Colors.white.withValues(alpha: 0.10));
  _image(c, screen, body.deflate(18), 80);
  c.restore();
}

void _label(Canvas c, String text, Offset center, {bool strong = false}) {
  final p = TextPainter(
    textDirection: TextDirection.ltr,
    text: TextSpan(
        text: text,
        style: TextStyle(
            fontFamily: 'Figtree',
            fontWeight: FontWeight.w700,
            fontSize: 34,
            color: strong ? Colors.white : _ivory.withValues(alpha: 0.85))),
  )..layout();
  final r = RRect.fromRectAndRadius(
      Rect.fromCenter(center: center, width: p.width + 44, height: p.height + 20), const Radius.circular(40));
  c.drawRRect(r, Paint()..color = strong ? _red : Colors.black.withValues(alpha: 0.55));
  p.paint(c, center - Offset(p.width / 2, p.height / 2));
}

Future<void> _save(void Function(Canvas) paint, String path) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final image = await recorder.endRecording().toImage(_w.toInt(), _h.toInt());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(bytes!.buffer.asUint8List());
}

void main() {
  test('render store screenshots', () async {
    await _loadFigtree();
    final before = await _load('store/raw/9.png');
    var made = 0;
    for (final entry in _captions.entries) {
      final raw = await _load('store/raw/${entry.key}.png');
      if (raw == null) continue;
      for (final locale in entry.value.keys) {
        await _save((c) {
          _background(c);
          final bottom = _caption(c, entry.value[locale]!);
          final top = bottom + 90;
          if (entry.key == 1) {
            // The exported video frame, shown big; the raw recording peeks in behind it.
            const width = 760.0;
            final h = math.min(width * raw.height / raw.width, _h - top + 200);
            final card = Rect.fromLTWH(_w - width - 50, top, width, h);
            if (before != null) {
              _phone(c, before, top + 170, width: 380, dx: -310, angle: -0.06);
              _label(c, _beforeAfter[locale]!.$1, Offset(150, top + 120));
            }
            final r = RRect.fromRectAndRadius(card, const Radius.circular(56));
            _shadow(c, r);
            _image(c, raw, card, 56, alignY: 1);
            _label(c, _beforeAfter[locale]!.$2, Offset(card.center.dx, top), strong: true);
          } else {
            _phone(c, raw, top);
          }
        }, 'fastlane/metadata/android/$locale/images/phoneScreenshots/${entry.key}.png');
        made++;
      }
    }
    // ignore: avoid_print
    print('rendered $made screenshots');
  });
}
