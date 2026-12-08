import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_600.dart';
import 'package:flutter/services.dart';

import '../../core/model/frame_style.dart';
import '../../l10n/strings.dart';
import '../theme/app_theme.dart';
import '../widgets/tap_widgets.dart';

String colorToHex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

Color hexToColor(String hex) {
  final v = int.tryParse(hex.replaceFirst('#', ''), radix: 16) ?? 0xFFFFFF;
  return Color(0xFF000000 | v);
}

/// Saturation/brightness square, hue slider and hex field.
class HsvColorPicker extends StatefulWidget {
  const HsvColorPicker({super.key, required this.initial, required this.onChanged});
  final Color initial;
  final ValueChanged<Color> onChanged;

  @override
  State<HsvColorPicker> createState() => _HsvColorPickerState();
}

class _HsvColorPickerState extends State<HsvColorPicker> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);
  late final _hex = TextEditingController(text: colorToHex(widget.initial));

  void _set(HSVColor hsv, {bool updateField = true}) {
    setState(() => _hsv = hsv);
    if (updateField) _hex.text = colorToHex(hsv.toColor());
    widget.onChanged(hsv.toColor());
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      AspectRatio(
        aspectRatio: 1.6,
        child: LayoutBuilder(builder: (context, box) {
          void pick(Offset p) {
            final s = (p.dx / box.maxWidth).clamp(0.0, 1.0);
            final v = 1 - (p.dy / box.maxHeight).clamp(0.0, 1.0);
            _set(_hsv.withSaturation(s).withValue(v));
          }

          return GestureDetector(
            onPanDown: (d) => pick(d.localPosition),
            onPanUpdate: (d) => pick(d.localPosition),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(children: [
                Positioned.fill(child: ColoredBox(color: HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor())),
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(gradient: LinearGradient(colors: [Colors.white, Color(0x00FFFFFF)])),
                  ),
                ),
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00000000), Colors.black]),
                    ),
                  ),
                ),
                Positioned(
                  left: _hsv.saturation * box.maxWidth - 11,
                  top: (1 - _hsv.value) * box.maxHeight - 11,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _hsv.toColor(),
                      border: Border.all(color: Colors.white, width: 3),
                      boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 4)],
                    ),
                  ),
                ),
              ]),
            ),
          );
        }),
      ),
      const SizedBox(height: 14),
      SizedBox(
        height: 28,
        child: LayoutBuilder(builder: (context, box) {
          void pick(double x) => _set(_hsv.withHue((x / box.maxWidth).clamp(0.0, 1.0) * 360));
          return GestureDetector(
            onPanDown: (d) => pick(d.localPosition.dx),
            onPanUpdate: (d) => pick(d.localPosition.dx),
            child: Stack(clipBehavior: Clip.none, children: [
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    gradient: LinearGradient(colors: [
                      for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h.toDouble(), 1, 1).toColor(),
                    ]),
                  ),
                ),
              ),
              Positioned(
                left: _hsv.hue / 360 * box.maxWidth - 14,
                top: 0,
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: HSVColor.fromAHSV(1, _hsv.hue, 1, 1).toColor(),
                    border: Border.all(color: Colors.white, width: 3),
                  ),
                ),
              ),
            ]),
          );
        }),
      ),
      const SizedBox(height: 14),
      Row(children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: _hsv.toColor(), borderRadius: BorderRadius.circular(10), border: Border.all(color: t.outline)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: TextField(
            controller: _hex,
            decoration: InputDecoration(
              filled: true,
              fillColor: t.raised,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              isDense: true,
            ),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')), LengthLimitingTextInputFormatter(7)],
            onSubmitted: (v) {
              final m = RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(v);
              if (m != null) _set(HSVColor.fromColor(hexToColor(m.group(1)!)), updateField: false);
            },
          ),
        ),
      ]),
    ]);
  }
}

/// Opens a sheet to pick one colour. Returns its hex, or null.
Future<String?> pickColor(BuildContext context, {String initial = '#635BFF', String? title}) {
  var current = hexToColor(initial);
  return FloatingSheet.show<String>(
    context,
    builder: (context) => FloatingSheet(
      title: title ?? tr('color.title', 'Custom colour'),
      onDone: () => Navigator.pop(context, colorToHex(current)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
        child: HsvColorPicker(initial: current, onChanged: (c) => current = c),
      ),
    ),
  );
}

/// Custom gradient editor: 2–5 colours and an angle.
Future<String?> editGradient(BuildContext context, {String? initial}) {
  final parsed = initial == null ? null : LinearGradientBackground.tryParse(initial);
  var angle = parsed?.angleDeg ?? 135;
  var colors = parsed == null
      ? ['#635BFF', '#22D3EE']
      : parsed.colors.map((c) => colorToHex(Color(c))).toList();
  return FloatingSheet.show<String>(
    context,
    builder: (context) => StatefulBuilder(builder: (context, setState) {
      final t = context.tap;
      final value = LinearGradientBackground.serialize(angle, colors);
      final g = LinearGradientBackground.tryParse(value)!;
      return FloatingSheet(
        title: tr('gradient.title', 'Custom gradient'),
        onDone: () => Navigator.pop(context, value),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            AspectRatio(
              aspectRatio: 2.2,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: CustomPaint(painter: GradientSwatchPainter(g)),
              ),
            ),
            const SizedBox(height: 16),
            TapSlider(
              label: tr('gradient.angle', 'Angle'),
              value: angle,
              min: 0,
              max: 360,
              format: (v) => '${v.round()}°',
              onChanged: (v) => setState(() => angle = v.roundToDouble()),
            ),
            const SizedBox(height: 8),
            Text(tr('gradient.colors', 'Colours'), style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 10),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (var i = 0; i < colors.length; i++)
                GestureDetector(
                  onTap: () async {
                    final picked = await pickColor(context, initial: colors[i]);
                    if (picked != null) setState(() => colors[i] = picked);
                  },
                  onLongPress: colors.length > 2
                      ? () {
                          HapticFeedback.mediumImpact();
                          setState(() => colors.removeAt(i));
                        }
                      : null,
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: hexToColor(colors[i]),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: t.outline),
                    ),
                  ),
                ),
              if (colors.length < 5)
                GestureDetector(
                  onTap: () => setState(() => colors.add('#FB7185')),
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(12)),
                    child: const Icon(LucideIcons600.plus),
                  ),
                ),
            ]),
            const SizedBox(height: 8),
            Text(tr('gradient.hint', 'Tap a colour to change it, hold to remove it.'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: t.textMuted)),
          ]),
        ),
      );
    }),
  );
}

class GradientSwatchPainter extends CustomPainter {
  GradientSwatchPainter(this.gradient);
  final LinearGradientBackground gradient;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          transform: GradientRotation((gradient.angleDeg - 90) * 3.1415926535 / 180),
          colors: [for (final v in gradient.colors) Color(v)],
          stops: gradient.stops,
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(GradientSwatchPainter old) => true;
}
