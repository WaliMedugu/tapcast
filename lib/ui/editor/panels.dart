import 'dart:io';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_600.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/model/crop_region.dart';
import '../../core/model/device_frame.dart';
import '../../core/model/frame_style.dart';
import '../../core/model/overlay_settings.dart';
import '../../core/model/zoom_region.dart';
import '../../core/motion/motion_presets.dart';
import '../../core/motion/zoom_suggestions.dart';
import '../../data/wallpapers.dart';
import '../../l10n/strings.dart';
import '../../render/scene.dart';
import '../../render/touch_track.dart';
import '../../settings/app_settings.dart';
import '../theme/app_theme.dart';
import '../widgets/tap_widgets.dart';
import 'color_tools.dart';
import 'editor_controller.dart';

enum ToolPanel { zoom, background, frame, ratio, touch, webcam, speed, volume }

void toast(BuildContext context, String message) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 2)));
}

/// Docked card that replaces the tool bar (Edits-style), with tabs and a ✓.
class DockedPanel extends StatefulWidget {
  const DockedPanel({super.key, required this.tabs, required this.onDone});
  final List<(String, Widget Function(BuildContext))> tabs;
  final VoidCallback onDone;

  @override
  State<DockedPanel> createState() => _DockedPanelState();
}

class _DockedPanelState extends State<DockedPanel> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      decoration: BoxDecoration(
        color: t.sheet,
        borderRadius: BorderRadius.circular(Shape.xl),
        border: Border.all(color: t.outline),
        boxShadow: const [BoxShadow(color: Color(0x12000000), blurRadius: 16, offset: Offset(0, -2))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 6, 0),
          child: Row(children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (var i = 0; i < widget.tabs.length; i++)
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() => _tab = i);
                      },
                      child: Padding(
                        padding: const EdgeInsets.only(right: 18, top: 8, bottom: 8),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          AnimatedDefaultTextStyle(
                            duration: Motion.fast,
                            style: Theme.of(context).textTheme.labelLarge!.copyWith(
                                  color: i == _tab ? t.text : t.textMuted,
                                ),
                            child: Text(widget.tabs[i].$1),
                          ),
                          const SizedBox(height: 4),
                          AnimatedContainer(
                            duration: Motion.medium,
                            curve: Motion.emphasized,
                            height: 2,
                            width: i == _tab ? 22 : 0,
                            decoration: BoxDecoration(color: t.accent, borderRadius: BorderRadius.circular(1)),
                          ),
                        ]),
                      ),
                    ),
                ]),
              ),
            ),
            IconButton(
              onPressed: () {
                HapticFeedback.selectionClick();
                widget.onDone();
              },
              icon: Icon(LucideIcons600.check, color: t.accent),
            ),
          ]),
        ),
        Divider(height: 1, color: t.outline),
        Flexible(
          child: AnimatedSwitcher(
            duration: Motion.medium,
            switchInCurve: Motion.emphasized,
            transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                position: Tween(begin: const Offset(0.04, 0), end: Offset.zero).animate(a),
                child: child,
              ),
            ),
            child: KeyedSubtree(
              key: ValueKey(_tab),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: widget.tabs[_tab].$2(context),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// Builds the docked panel for [panel].
Widget buildToolPanel(BuildContext context, EditorController c, ToolPanel panel, VoidCallback onDone) {
  final tabs = switch (panel) {
    ToolPanel.zoom => [
        (tr('zoom.tab', 'Zoom'), (BuildContext ctx) => _ZoomTab(c)),
        (tr('zoom.motion', 'Motion'), (BuildContext ctx) => _MotionTab(c)),
      ],
    ToolPanel.background => [
        (tr('bg.image', 'Image'), (BuildContext ctx) => _ImageTab(c)),
        (tr('bg.video', 'Video'), (BuildContext ctx) => _VideoTab(c)),
        (tr('bg.colors', 'Colours'), (BuildContext ctx) => _ColorsTab(c)),
      ],
    ToolPanel.frame => [
        (tr('frame.device', 'Device'), (BuildContext ctx) => _DeviceTab(c)),
        (tr('frame.style', 'Style'), (BuildContext ctx) => _FrameStyleTab(c)),
      ],
    ToolPanel.ratio => [
        (tr('ratio.tab', 'Ratio'), (BuildContext ctx) => _RatioTab(c)),
        (tr('ratio.crop', 'Crop'), (BuildContext ctx) => _CropTab(c)),
      ],
    ToolPanel.touch => [
        (tr('touch.taps', 'Taps'), (BuildContext ctx) => _TapEffectTab(c)),
        (tr('touch.pointer', 'Pointer'), (BuildContext ctx) => _PointerTab(c)),
      ],
    ToolPanel.webcam => [
        (tr('webcam.tab', 'Webcam'), (BuildContext ctx) => _WebcamTab(c)),
        (tr('webcam.layout', 'Layout'), (BuildContext ctx) => _WebcamLayoutTab(c)),
      ],
    ToolPanel.speed => [(tr('clip.speed', 'Speed'), (BuildContext ctx) => _SpeedTab(c))],
    ToolPanel.volume => [(tr('clip.volume', 'Volume'), (BuildContext ctx) => _VolumeTab(c))],
  };
  return DockedPanel(key: ValueKey(panel), tabs: tabs, onDone: onDone);
}

String _pct(double v) => '${(v * 100).round()}%';

// --------------------------------------------------------------------- zoom

class _ZoomTab extends StatelessWidget {
  const _ZoomTab(this.c);
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final zoom = c.selectedZoom;
    final t = context.tap;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (zoom != null) ...[
        TapSection(title: tr('zoom.amount', 'Zoom amount'), children: [
          TapSegmented<int>(
            values: zoomDepthScales.keys.toList(),
            selected: zoom.depth,
            label: (d) => '${zoomDepthScales[d]}×',
            dense: true,
            onChanged: (d) => c.updateZoom(zoom.id, (z) => z.copyWith(depth: d)),
          ),
          const SizedBox(height: 8),
          Text(tr('zoom.aimHint', 'Drag on the preview to aim, pinch to zoom further.'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: t.textMuted)),
        ]),
        TapSection(title: tr('zoom.follow', 'Follow'), children: [
          TapSegmented<ZoomMode>(
            values: const [ZoomMode.auto, ZoomMode.manual],
            selected: zoom.mode ?? ZoomMode.auto,
            label: (m) => m == ZoomMode.auto ? tr('zoom.auto', 'Taps') : tr('zoom.manual', 'Fixed spot'),
            dense: true,
            onChanged: (m) => c.updateZoom(zoom.id, (z) => z.copyWith(mode: m)),
          ),
        ]),
      ],
      Row(children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () {
              if (!c.addZoomAtPlayhead()) toast(context, tr('zoom.noRoom', 'No room for a zoom here. Move the playhead.'));
            },
            icon: const Icon(LucideIcons600.plus),
            label: Text(tr('zoom.add', 'Add zoom')),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: FilledButton.icon(
            onPressed: () {
              final status = c.autoZoom();
              toast(context, switch (status) {
                SuggestionStatus.ok => tr('zoom.autoDone', 'Zooms placed on your taps.'),
                SuggestionStatus.noTelemetry => tr('zoom.noTelemetry', 'No tap data in this video. Turn on tap tracking before recording.'),
                SuggestionStatus.noInteractions => tr('zoom.noTaps', 'No taps in the parts you kept.'),
                SuggestionStatus.noSlots => tr('zoom.noSlots', 'No room left for automatic zooms.'),
              });
            },
            icon: const Icon(LucideIcons600.sparkles, size: 18),
            label: Text(tr('zoom.autoButton', 'Auto-zoom')),
          ),
        ),
      ]),
    ]);
  }
}

class _MotionTab extends StatelessWidget {
  const _MotionTab(this.c);
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TapSection(title: tr('motion.preset', 'Motion preset'), children: [
        TapSegmented<MotionPresetId>(
          values: MotionPresetId.values,
          selected: c.editor.motionPreset,
          label: (p) => p == MotionPresetId.focused ? tr('motion.focused', 'Focused') : tr('motion.cinematic', 'Cinematic'),
          onChanged: c.setMotionPreset,
        ),
      ]),
      TapSwitchRow(
        title: tr('motion.connect', 'Connect zooms'),
        subtitle: tr('motion.connectHint', 'Pan straight to the next zoom instead of zooming out between them'),
        value: c.editor.connectZooms,
        onChanged: (v) => c.update((e) => e.copyWith(connectZooms: v)),
      ),
    ]);
  }
}

// --------------------------------------------------------------- background

class _ImageTab extends StatelessWidget {
  const _ImageTab(this.c);
  final EditorController c;

  Future<void> _add(BuildContext context) async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 3840);
    if (picked == null) return;
    final path = await Wallpapers.instance.importFile(picked.path);
    await AppSettings.instance.update((s) => s.customWallpapers = AppSettings.remember(s.customWallpapers, path));
    c.update((e) => e.copyWith(wallpaper: path));
  }

  @override
  Widget build(BuildContext context) {
    final current = c.editor.wallpaper;
    final isImage = Background.parse(current) is ImageBackground;
    final customs = AppSettings.instance.customWallpapers.where((p) => Background.parse(p) is ImageBackground && File(p).existsSync());
    return FutureBuilder<List<BuiltInWallpaper>>(
      future: Wallpapers.instance.list(),
      builder: (context, snap) {
        final builtIns = (snap.data ?? const []).where((w) => !w.isVideo);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 10, runSpacing: 10, children: [
            _AddTile(onTap: () => _add(context)),
            for (final p in customs)
              SwatchTile(
                selected: current == p,
                onTap: () => c.update((e) => e.copyWith(wallpaper: p)),
                child: Image.file(File(p), fit: BoxFit.cover, cacheWidth: 160),
              ),
            for (final w in builtIns)
              SwatchTile(
                selected: current.endsWith('/${w.file}'),
                onTap: () async {
                  final path = await Wallpapers.instance.materialize(w);
                  c.update((e) => e.copyWith(wallpaper: path));
                },
                child: Image.asset(w.asset, fit: BoxFit.cover, cacheWidth: 160),
              ),
          ]),
          if (isImage) ...[
            const SizedBox(height: 12),
            TapSlider(
              label: tr('bg.blur', 'Blur'),
              value: c.editor.backgroundBlur,
              min: 0,
              max: maxBackgroundBlur,
              format: (v) => v.toStringAsFixed(2),
              onChangeStart: c.beginGesture,
              onChanged: (v) => c.update((e) => e.copyWith(backgroundBlur: (v * 4).round() / 4), record: false),
            ),
          ],
        ]);
      },
    );
  }
}

class _VideoTab extends StatelessWidget {
  const _VideoTab(this.c);
  final EditorController c;

  Future<void> _add() async {
    final picked = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (picked == null) return;
    final path = await Wallpapers.instance.importFile(picked.path);
    await AppSettings.instance.update((s) => s.customWallpapers = AppSettings.remember(s.customWallpapers, path));
    c.update((e) => e.copyWith(wallpaper: path));
  }

  @override
  Widget build(BuildContext context) {
    final current = c.editor.wallpaper;
    final customs = AppSettings.instance.customWallpapers.where((p) => Background.parse(p) is VideoBackground && File(p).existsSync());
    return FutureBuilder<List<BuiltInWallpaper>>(
      future: Wallpapers.instance.list(),
      builder: (context, snap) {
        final builtIns = (snap.data ?? const []).where((w) => w.isVideo);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(spacing: 10, runSpacing: 10, children: [
            _AddTile(onTap: _add, icon: LucideIcons600.film),
            for (final p in [...customs, ...builtIns.map((w) => w.file)])
              SwatchTile(
                selected: current.endsWith(p.split('/').last),
                onTap: () async {
                  final w = builtIns.where((b) => b.file == p).firstOrNull;
                  final path = w == null ? p : await Wallpapers.instance.materialize(w);
                  c.update((e) => e.copyWith(wallpaper: path));
                },
                child: ColoredBox(
                  color: context.tap.raised,
                  child: const Icon(LucideIcons600.circlePlay),
                ),
              ),
          ]),
          const SizedBox(height: 10),
          Text(tr('bg.videoHint', 'Video backgrounds loop silently behind your recording.'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.tap.textMuted)),
        ]);
      },
    );
  }
}

class _ColorsTab extends StatelessWidget {
  const _ColorsTab(this.c);
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final current = c.editor.wallpaper;
    final settings = AppSettings.instance;
    Widget swatch(String value) => SwatchTile(
          size: 48,
          selected: current == value,
          onTap: () => c.update((e) => e.copyWith(wallpaper: value)),
          child: CustomPaint(painter: _BackgroundSwatchPainter(Background.parse(value))),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TapSection(
        title: tr('bg.gradients', 'Gradients'),
        children: [
          Wrap(spacing: 10, runSpacing: 10, children: [
            _AddTile(
              size: 48,
              onTap: () async {
                final g = await editGradient(context);
                if (g == null) return;
                await settings.update((s) => s.customGradients = AppSettings.remember(s.customGradients, g));
                c.update((e) => e.copyWith(wallpaper: g));
              },
            ),
            for (final g in settings.customGradients) swatch(g),
            for (final g in presetGradients) swatch(g),
          ]),
        ],
      ),
      TapSection(
        title: tr('bg.solid', 'Solid colours'),
        children: [
          Wrap(spacing: 10, runSpacing: 10, children: [
            _AddTile(
              size: 48,
              onTap: () async {
                final col = await pickColor(context);
                if (col == null) return;
                await settings.update((s) => s.customColors = AppSettings.remember(s.customColors, col));
                c.update((e) => e.copyWith(wallpaper: col));
              },
            ),
            for (final col in settings.customColors) swatch(col),
            for (final col in presetColors) swatch(col),
          ]),
        ],
      ),
    ]);
  }
}

class _AddTile extends StatelessWidget {
  const _AddTile({required this.onTap, this.size = 56, this.icon = LucideIcons600.plus});
  final VoidCallback onTap;
  final double size;
  final IconData icon;

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(color: context.tap.raised, borderRadius: BorderRadius.circular(14)),
          child: Icon(icon),
        ),
      );
}

class _BackgroundSwatchPainter extends CustomPainter {
  _BackgroundSwatchPainter(this.background);
  final Background background;

  @override
  void paint(Canvas canvas, Size size) => paintBackground(canvas, size, background);

  @override
  bool shouldRepaint(_BackgroundSwatchPainter old) => false;
}

// -------------------------------------------------------------------- frame

class _DeviceTab extends StatelessWidget {
  const _DeviceTab(this.c);
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final current = c.editor.deviceFrame;
    final t = context.tap;
    Widget tile(String? id, String label) {
      final selected = current == id;
      final spec = deviceFrameById(id);
      return GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          c.update((e) => e.copyWith(deviceFrame: () => id));
        },
        child: SizedBox(
          width: 84,
          child: Column(children: [
            AnimatedContainer(
              duration: Motion.fast,
              height: 112,
              width: 84,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: t.raised,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: selected ? t.accent : Colors.transparent, width: 2.5),
              ),
              child: spec == null
                  ? Icon(LucideIcons600.squareDashed, color: t.textMuted, size: 36)
                  : CustomPaint(painter: _DeviceThumbPainter(spec)),
            ),
            const SizedBox(height: 6),
            Text(label,
                maxLines: 2,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: selected ? t.text : t.textMuted)),
          ]),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          tile(null, tr('frame.frameless', 'Frameless')),
          for (final d in deviceFrames) Padding(padding: const EdgeInsets.only(left: 10), child: tile(d.id, d.name)),
        ]),
      ),
      const SizedBox(height: 14),
      TapSwitchRow(
        title: tr('frame.statusBar', 'Status bar'),
        subtitle: c.editor.device != null
            ? tr('frame.statusBarDevice', "Show {phone}'s own status bar at the top", {'phone': c.editor.device!.name})
            : tr('frame.statusBarPlain', 'Keep the recorded status bar (time, battery) in the video'),
        value: c.editor.showStatusBar,
        onChanged: (v) => c.update((e) => e.copyWith(showStatusBar: v)),
      ),
      if (c.editor.device != null && c.editor.showStatusBar) ...[
        const SizedBox(height: 4),
        TapSegmented<String>(
          values: const ['auto', 'light', 'dark'],
          selected: c.editor.statusBarText,
          dense: true,
          label: (v) => switch (v) {
            'light' => tr('frame.textLight', 'Light'),
            'dark' => tr('frame.textDark', 'Dark'),
            _ => tr('frame.textAuto', 'Auto'),
          },
          onChanged: (v) => c.update((e) => e.copyWith(statusBarText: v)),
        ),
        const SizedBox(height: 6),
      ],
      TapSwitchRow(
        title: c.editor.device?.isIos == true ? tr('frame.homeBar', 'Home bar') : tr('frame.navBar', 'Navigation bar'),
        subtitle: tr('frame.navBarHint', 'The gesture bar at the bottom of the screen'),
        value: c.editor.showNavBar,
        onChanged: (v) => c.update((e) => e.copyWith(showNavBar: v)),
      ),
      const SizedBox(height: 8),
      Text(
        tr('frame.deviceHint', "Your recording fills the phone's screen at full width. Tap the phone in the preview to move or resize it."),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ]);
  }
}

class _DeviceThumbPainter extends CustomPainter {
  _DeviceThumbPainter(this.spec);
  final DeviceFrameSpec spec;

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final bodyAspect = (1 + 2 * spec.bezel) / (spec.screenHeight / spec.screenWidth + 2 * spec.bezel);
    final w = h * bodyAspect;
    final body = Rect.fromCenter(center: size.center(Offset.zero), width: w, height: h);
    final unit = w / (1 + 2 * spec.bezel);
    canvas.drawRRect(RRect.fromRectAndRadius(body, Radius.circular(spec.bodyRadius * unit)), Paint()..color = Color(spec.edgeColor));
    final screen = body.deflate(spec.bezel * unit);
    canvas.drawRRect(
      RRect.fromRectAndRadius(screen, Radius.circular(spec.screenRadius * unit)),
      Paint()
        ..shader = const LinearGradient(colors: [Color(0xFF6A5AF9), Color(0xFF22D3EE)], begin: Alignment.topLeft, end: Alignment.bottomRight)
            .createShader(screen),
    );
    final cut = Rect.fromCenter(
      center: Offset(screen.center.dx, screen.top + spec.cutoutTop * unit + spec.cutoutHeight * unit / 2),
      width: spec.cutoutWidth * unit,
      height: spec.cutoutHeight * unit,
    );
    canvas.drawRRect(RRect.fromRectAndRadius(cut, Radius.circular(cut.height / 2)), Paint()..color = Colors.black);
  }

  @override
  bool shouldRepaint(_DeviceThumbPainter old) => false;
}

class _FrameStyleTab extends StatelessWidget {
  const _FrameStyleTab(this.c);
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final e = c.editor;
    final p = e.padding;
    final hasDevice = e.device != null;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TapSwitchRow(
        title: tr('frame.removeBg', 'Remove background'),
        subtitle: tr('frame.removeBgHint', 'Fit the canvas to the video, with no padding'),
        value: e.backgroundRemoved,
        onChanged: (v) => c.update((s) => s.withBackgroundRemoved(v)),
      ),
      TapSwitchRow(
        title: tr('frame.linkPadding', 'Same padding on all sides'),
        value: p.linked,
        onChanged: (v) {
          final avg = ((p.top + p.bottom + p.left + p.right) / 4).roundToDouble();
          c.update((s) => s.copyWith(
                padding: v
                    ? FramePadding.all(avg.clamp(0, 100))
                    : FramePadding(top: p.top, bottom: p.bottom, left: p.left, right: p.right, linked: false),
              ));
        },
      ),
      if (p.linked)
        TapSlider(
          label: tr('frame.padding', 'Padding'),
          value: p.top,
          min: 0,
          max: 100,
          format: (v) => '${v.round()}%',
          onChangeStart: c.beginGesture,
          onChanged: (v) => c.update((s) => s.copyWith(padding: FramePadding.all(v.roundToDouble())), record: false),
        )
      else ...[
        for (final (label, key, max) in [
          (tr('crop.top', 'Top'), 'top', advancedVerticalPaddingMax),
          (tr('crop.bottom', 'Bottom'), 'bottom', advancedVerticalPaddingMax),
          (tr('crop.left', 'Left'), 'left', 100.0),
          (tr('crop.right', 'Right'), 'right', 100.0),
        ])
          TapSlider(
            label: label,
            value: switch (key) { 'top' => p.top, 'bottom' => p.bottom, 'left' => p.left, _ => p.right },
            min: 0,
            max: max,
            format: (v) => '${v.round()}%',
            onChangeStart: c.beginGesture,
            onChanged: (v) {
              final r = v.roundToDouble();
              c.update(
                (s) => s.copyWith(
                  padding: FramePadding(
                    top: key == 'top' ? r : p.top,
                    bottom: key == 'bottom' ? r : p.bottom,
                    left: key == 'left' ? r : p.left,
                    right: key == 'right' ? r : p.right,
                    linked: false,
                  ),
                ),
                record: false,
              );
            },
          ),
      ],
      if (!hasDevice)
        TapSlider(
          label: tr('frame.radius', 'Corner radius'),
          value: e.borderRadius,
          min: 0,
          max: 50,
          format: (v) => '${v.toStringAsFixed(1)}%',
          onChangeStart: c.beginGesture,
          onChanged: (v) => c.update((s) => s.copyWith(borderRadius: (v * 10).round() / 10), record: false),
        ),
      TapSlider(
        label: tr('frame.shadow', 'Shadow'),
        value: e.shadowIntensity,
        min: 0,
        max: 1,
        format: _pct,
        onChangeStart: c.beginGesture,
        onChanged: (v) => c.update((s) => s.copyWith(shadowIntensity: (v * 100).round() / 100), record: false),
      ),
    ]);
  }
}

// -------------------------------------------------------------------- ratio

class _RatioTab extends StatelessWidget {
  const _RatioTab(this.c);
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final current = c.editor.aspectRatio;
    final t = context.tap;
    Widget tile(String ratio, String label) {
      final selected = current == ratio;
      final value = ratio == 'native' ? null : aspectRatioValue(ratio, 1);
      return GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          c.update((e) => e.copyWith(aspectRatio: ratio));
        },
        child: SizedBox(
          width: 76,
          child: Column(children: [
            AnimatedContainer(
              duration: Motion.fast,
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: t.raised,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: selected ? t.accent : Colors.transparent, width: 2.5),
              ),
              alignment: Alignment.center,
              child: value == null
                  ? Icon(LucideIcons600.sparkles, color: t.text, size: 22)
                  : Container(
                      width: value >= 1 ? 40 : 40 * value,
                      height: value >= 1 ? 40 / value : 40,
                      decoration: BoxDecoration(color: t.text, borderRadius: BorderRadius.circular(4)),
                    ),
            ),
            const SizedBox(height: 4),
            Text(label,
                maxLines: 2,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: selected ? t.text : t.textMuted)),
          ]),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final entry in aspectRatioGroups.entries)
        TapSection(
          title: switch (entry.key) {
            'basic' => tr('ratio.common', 'Common'),
            'standard' => tr('ratio.standard', 'Standard'),
            _ => tr('ratio.social', 'Social'),
          },
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final (ratio, label) in entry.value)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: tile(ratio, ratio == 'native' ? tr('ratio.auto', 'Auto') : label),
                  ),
              ]),
            ),
          ],
        ),
    ]);
  }
}

class _CropTab extends StatelessWidget {
  const _CropTab(this.c);
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final crop = c.editor.cropRegion;
    void setCrop({double? left, double? top, double? right, double? bottom}) {
      final l = left ?? crop.x;
      final t = top ?? crop.y;
      final r = right ?? (1 - crop.x - crop.width);
      final b = bottom ?? (1 - crop.y - crop.height);
      final w = (1 - l - r).clamp(0.05, 1.0);
      final h = (1 - t - b).clamp(0.05, 1.0);
      c.update((s) => s.copyWith(cropRegion: CropRegion(x: l, y: t, width: w, height: h)), record: false);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (label, value, apply) in [
        (tr('crop.top', 'Top'), crop.y, (double v) => setCrop(top: v)),
        (tr('crop.bottom', 'Bottom'), 1 - crop.y - crop.height, (double v) => setCrop(bottom: v)),
        (tr('crop.left', 'Left'), crop.x, (double v) => setCrop(left: v)),
        (tr('crop.right', 'Right'), 1 - crop.x - crop.width, (double v) => setCrop(right: v)),
      ])
        TapSlider(
          label: label,
          value: value,
          min: 0,
          max: 0.5,
          format: (v) => '${(v * 100).toStringAsFixed(1)}%',
          onChangeStart: c.beginGesture,
          onChanged: apply,
        ),
      Row(children: [
        Expanded(
          child: Text(tr('crop.hint', 'Tip: crop the top to hide the status bar.'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.tap.textMuted)),
        ),
        if (!crop.isFull)
          TextButton(
            onPressed: () => c.update((s) => s.copyWith(cropRegion: CropRegion.full)),
            child: Text(tr('common.reset', 'Reset')),
          ),
      ]),
    ]);
  }
}

// -------------------------------------------------------------------- touch

class _TapEffectTab extends StatelessWidget {
  const _TapEffectTab(this.c);
  final EditorController c;

  String _label(TapEffect e) => switch (e) {
        TapEffect.none => tr('touch.none', 'None'),
        TapEffect.ripple => tr('touch.ripple', 'Ripple'),
        TapEffect.spotlight => tr('touch.spotlight', 'Spotlight'),
        TapEffect.echo => tr('touch.echo', 'Echo'),
        TapEffect.burst => tr('touch.burst', 'Burst'),
      };

  @override
  Widget build(BuildContext context) {
    final s = c.editor.touch;
    final t = context.tap;
    void set(TouchSettings n, {bool record = true}) => c.update((e) => e.copyWith(touch: n), record: record);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (c.telemetry.isEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Text(tr('touch.noData', 'This video has no tap data, so nothing will show. Turn on tap tracking before recording.'),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: t.textMuted)),
        ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final e in TapEffect.values)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  set(s.copyWith(effect: e));
                },
                child: Column(children: [
                  AnimatedContainer(
                    duration: Motion.fast,
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      color: t.raised,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: s.effect == e ? t.accent : Colors.transparent, width: 2.5),
                    ),
                    child: _EffectPreview(effect: e, color: hexToColor(s.effectColor)),
                  ),
                  const SizedBox(height: 4),
                  Text(_label(e), style: Theme.of(context).textTheme.labelSmall),
                ]),
              ),
            ),
        ]),
      ),
      if (s.effect != TapEffect.none) ...[
        const SizedBox(height: 14),
        Text(tr('touch.color', 'Colour'), style: Theme.of(context).textTheme.labelLarge),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final col in tapEffectColors)
            GestureDetector(
              onTap: () => set(s.copyWith(effectColor: col)),
              child: AnimatedContainer(
                duration: Motion.fast,
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: hexToColor(col),
                  shape: BoxShape.circle,
                  border: Border.all(color: s.effectColor.toUpperCase() == col ? t.accent : t.outline, width: s.effectColor.toUpperCase() == col ? 3 : 1),
                ),
              ),
            ),
          GestureDetector(
            onTap: () async {
              final col = await pickColor(context, initial: s.effectColor);
              if (col != null) set(s.copyWith(effectColor: col));
            },
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: t.raised, shape: BoxShape.circle),
              child: const Icon(LucideIcons600.pipette, size: 18),
            ),
          ),
        ]),
        const SizedBox(height: 10),
        TapSlider(
          label: tr('touch.size', 'Size'),
          value: s.effectScale,
          min: 0.5,
          max: 2,
          format: (v) => '${v.toStringAsFixed(2)}×',
          onChangeStart: c.beginGesture,
          onChanged: (v) => set(s.copyWith(effectScale: v), record: false),
        ),
        TapSlider(
          label: tr('touch.opacity', 'Opacity'),
          value: s.effectOpacity,
          min: 0,
          max: 1,
          format: _pct,
          onChangeStart: c.beginGesture,
          onChanged: (v) => set(s.copyWith(effectOpacity: v), record: false),
        ),
        TapSlider(
          label: tr('touch.duration', 'Duration'),
          value: s.effectDurationMs,
          min: 120,
          max: 1200,
          format: (v) => '${v.round()} ms',
          onChangeStart: c.beginGesture,
          onChanged: (v) => set(s.copyWith(effectDurationMs: (v / 10).round() * 10.0), record: false),
        ),
      ],
    ]);
  }
}

/// Small animated loop of a tap effect for the picker tiles.
class _EffectPreview extends StatefulWidget {
  const _EffectPreview({required this.effect, required this.color});
  final TapEffect effect;
  final Color color;

  @override
  State<_EffectPreview> createState() => _EffectPreviewState();
}

class _EffectPreviewState extends State<_EffectPreview> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.effect == TapEffect.none) return Icon(LucideIcons600.ban, color: context.tap.textMuted);
    return AnimatedBuilder(
      animation: _a,
      builder: (context, _) => CustomPaint(
        painter: _EffectPreviewPainter(widget.effect, widget.color, _a.value),
      ),
    );
  }
}

class _EffectPreviewPainter extends CustomPainter {
  _EffectPreviewPainter(this.effect, this.color, this.t);
  final TapEffect effect;
  final Color color;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final scene = SceneGeometry(
      width: size.width,
      height: size.height,
      frameRect: Offset.zero & size,
      videoRect: Offset.zero & size,
      crop: CropRegion.full,
      radius: 0,
      shadowRect: Offset.zero & size,
      shadowRadius: 0,
      shadows: const [],
      blurPx: 0,
    );
    final settings = TouchSettings(effect: effect, effectColor: colorToHex(color), pointerSize: 0.6 * 1920 / 28 / 68 * 1.2);
    final age = t * 900;
    final p = effect == TapEffect.ripple || effect == TapEffect.burst
        ? 1 - age / 300
        : (age < 80 ? 0.75 : 0.75 * (1 - (age - 80) / 600));
    if (p <= 0) return;
    paintTapEffects(canvas, scene, settings, TouchFrame(pointerX: 0.5, pointerY: 0.5, pointerScale: 1, pointerAlpha: 0, effects: [(0.5, 0.5, p)]));
  }

  @override
  bool shouldRepaint(_EffectPreviewPainter old) => true;
}

class _PointerTab extends StatelessWidget {
  const _PointerTab(this.c);
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final s = c.editor.touch;
    final t = context.tap;
    void set(TouchSettings n, {bool record = true}) => c.update((e) => e.copyWith(touch: n), record: record);
    String label(PointerStyle p) => switch (p) {
          PointerStyle.touch => tr('pointer.touch', 'Touch'),
          PointerStyle.classic => tr('pointer.classic', 'Arrow'),
          PointerStyle.inverted => tr('pointer.inverted', 'Light arrow'),
          PointerStyle.minimal => tr('pointer.minimal', 'Minimal'),
        };
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TapSwitchRow(
        title: tr('pointer.show', 'Show pointer'),
        subtitle: tr('pointer.showHint', 'A cursor that glides between your taps'),
        value: s.showPointer,
        onChanged: (v) => set(s.copyWith(showPointer: v)),
      ),
      if (s.showPointer) ...[
        const SizedBox(height: 6),
        Row(children: [
          for (final p in PointerStyle.values)
            Expanded(
              child: GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  set(s.copyWith(pointerStyle: p));
                },
                child: Column(children: [
                  AnimatedContainer(
                    duration: Motion.fast,
                    height: 60,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFF8F9BB3),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: s.pointerStyle == p ? t.accent : Colors.transparent, width: 2.5),
                    ),
                    child: Center(
                      child: SizedBox.square(dimension: 30, child: CustomPaint(painter: _PointerThumbPainter(p))),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(label(p), style: Theme.of(context).textTheme.labelSmall),
                ]),
              ),
            ),
        ]),
        const SizedBox(height: 10),
        TapSlider(
          label: tr('pointer.size', 'Pointer size'),
          value: s.pointerSize,
          min: 0.5,
          max: 10,
          format: (v) => '${v.toStringAsFixed(2)}×',
          onChangeStart: c.beginGesture,
          onChanged: (v) => set(s.copyWith(pointerSize: (v * 20).round() / 20), record: false),
        ),
        TapSwitchRow(
          title: tr('pointer.bounce', 'Scale on tap'),
          value: s.clickBounce > 0,
          onChanged: (v) => set(s.copyWith(clickBounce: v ? 2.5 : 0)),
        ),
        if (s.clickBounce > 0)
          TapSlider(
            label: tr('pointer.bounceStrength', 'Scale strength'),
            value: s.clickBounce,
            min: 0,
            max: 5,
            format: (v) => '${v.toStringAsFixed(2)}×',
            onChangeStart: c.beginGesture,
            onChanged: (v) => set(s.copyWith(clickBounce: v), record: false),
          ),
        TapSwitchRow(
          title: tr('pointer.idle', 'Hide when idle'),
          value: s.hideWhenIdle,
          onChanged: (v) => set(s.copyWith(hideWhenIdle: v)),
        ),
      ],
    ]);
  }
}

class _PointerThumbPainter extends CustomPainter {
  _PointerThumbPainter(this.style);
  final PointerStyle style;

  @override
  void paint(Canvas canvas, Size size) => paintPointerSprite(canvas, style, Offset.zero, size.height);

  @override
  bool shouldRepaint(_PointerThumbPainter old) => false;
}

// ------------------------------------------------------------------- webcam

class _WebcamTab extends StatelessWidget {
  const _WebcamTab(this.c);
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final w = c.editor.webcam;
    final t = context.tap;
    void set(WebcamSettings n, {bool record = true}) => c.update((e) => e.copyWith(webcam: n), record: record);
    if (w.sourcePath == null) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Icon(LucideIcons600.video, size: 40, color: t.textMuted),
        const SizedBox(height: 8),
        Text(tr('webcam.emptyTitle', 'Add yourself to the video'),
            textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          tr('webcam.emptyBody', 'Turn on Camera before recording to film yourself with the front camera, or add a clip you already have.'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: t.textMuted),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () async {
            final picked = await ImagePicker().pickVideo(source: ImageSource.gallery);
            if (picked == null) return;
            final path = await Wallpapers.instance.importFile(picked.path);
            await c.setWebcamSource(path);
          },
          icon: const Icon(LucideIcons600.film),
          label: Text(tr('webcam.add', 'Add webcam video')),
        ),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TapSwitchRow(
        title: tr('webcam.show', 'Show webcam'),
        value: w.enabled,
        onChanged: (v) => set(w.copyWith(enabled: v)),
      ),
      TapSection(title: tr('webcam.shape', 'Shape'), children: [
        TapSegmented<WebcamShape>(
          values: WebcamShape.values,
          selected: w.shape,
          label: (s) => switch (s) {
            WebcamShape.circle => tr('webcam.circle', 'Circle'),
            WebcamShape.squircle => tr('webcam.square', 'Square'),
            WebcamShape.rectangle => tr('webcam.rectangle', 'Rectangle'),
          },
          onChanged: (s) => set(w.copyWith(
            shape: s,
            roundness: 20,
            size: s == WebcamShape.rectangle ? 35 * 16 / 9 / 2 : w.size,
            height: s == WebcamShape.rectangle ? 35 / 2 : w.size,
          )),
        ),
      ]),
      TapSection(title: tr('webcam.frame', 'Frame'), children: [
        TapSegmented<WebcamFrameStyle>(
          values: WebcamFrameStyle.values,
          selected: w.frameStyle,
          label: (f) => f == WebcamFrameStyle.standard ? tr('webcam.standard', 'Standard') : tr('webcam.softBlur', 'Soft blur'),
          onChanged: (f) => set(w.copyWith(frameStyle: f)),
        ),
      ]),
      TapSwitchRow(title: tr('webcam.mirror', 'Mirror'), value: w.mirror, onChanged: (v) => set(w.copyWith(mirror: v))),
      TapSwitchRow(
        title: tr('webcam.reactToZoom', 'Shrink while zoomed'),
        value: w.reactToZoom,
        onChanged: (v) => set(w.copyWith(reactToZoom: v)),
      ),
    ]);
  }
}

class _WebcamLayoutTab extends StatelessWidget {
  const _WebcamLayoutTab(this.c);
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final w = c.editor.webcam;
    final t = context.tap;
    void set(WebcamSettings n, {bool record = true}) => c.update((e) => e.copyWith(webcam: n), record: record);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TapSection(title: tr('webcam.position', 'Position'), children: [
        Center(
          child: Container(
            width: 168,
            height: 120,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(16)),
            child: GridView.count(
              crossAxisCount: 3,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 1.45,
              children: [
                for (final key in webcamPositions.keys)
                  GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      set(w.copyWith(position: key));
                    },
                    child: Center(
                      child: AnimatedContainer(
                        duration: Motion.fast,
                        width: w.position == key ? 18 : 10,
                        height: w.position == key ? 18 : 10,
                        decoration: BoxDecoration(color: w.position == key ? t.accent : t.textMuted, shape: BoxShape.circle),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ]),
      TapSlider(
        label: tr('webcam.size', 'Size'),
        value: w.size,
        min: 10,
        max: 100,
        format: (v) => '${v.round()}%',
        onChangeStart: c.beginGesture,
        onChanged: (v) => set(w.copyWith(size: v.roundToDouble(), height: w.shape == WebcamShape.rectangle ? w.height : v.roundToDouble()), record: false),
      ),
      if (w.shape == WebcamShape.rectangle)
        TapSlider(
          label: tr('webcam.height', 'Height'),
          value: w.height,
          min: 10,
          max: 100,
          format: (v) => '${v.round()}%',
          onChangeStart: c.beginGesture,
          onChanged: (v) => set(w.copyWith(height: v.roundToDouble()), record: false),
        ),
      if (w.shape != WebcamShape.circle)
        TapSlider(
          label: tr('webcam.roundness', 'Roundness'),
          value: w.roundness,
          min: 0,
          max: 100,
          format: (v) => '${v.round()}',
          onChangeStart: c.beginGesture,
          onChanged: (v) => set(w.copyWith(roundness: v.roundToDouble()), record: false),
        ),
      TapSlider(
        label: tr('webcam.shadow', 'Shadow'),
        value: w.shadow,
        min: 0,
        max: 1,
        format: _pct,
        onChangeStart: c.beginGesture,
        onChanged: (v) => set(w.copyWith(shadow: v), record: false),
      ),
      TapSlider(
        label: tr('webcam.margin', 'Margin'),
        value: w.margin,
        min: 0,
        max: 96,
        format: (v) => '${v.round()} px',
        onChangeStart: c.beginGesture,
        onChanged: (v) => set(w.copyWith(margin: v.roundToDouble()), record: false),
      ),
    ]);
  }
}

// --------------------------------------------------------------------- clip

class _SpeedTab extends StatelessWidget {
  const _SpeedTab(this.c);
  final EditorController c;

  static const _stops = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0, 4.0];

  @override
  Widget build(BuildContext context) {
    final clip = c.selectedClip;
    if (clip == null) return Text(tr('clip.selectFirst', 'Select a clip on the timeline first.'));
    final index = _stops.indexWhere((s) => s >= clip.speed - 0.001).clamp(0, _stops.length - 1);
    return TapSlider(
      label: tr('clip.speed', 'Speed'),
      value: index.toDouble(),
      min: 0,
      max: (_stops.length - 1).toDouble(),
      divisions: _stops.length - 1,
      format: (v) => '${_stops[v.round()]}×',
      onChangeStart: c.beginGesture,
      onChanged: (v) => c.setClipSpeed(clip.id, _stops[v.round()]),
    );
  }
}

class _VolumeTab extends StatelessWidget {
  const _VolumeTab(this.c);
  final EditorController c;

  @override
  Widget build(BuildContext context) {
    final clip = c.selectedClip;
    if (clip == null) return Text(tr('clip.selectFirst', 'Select a clip on the timeline first.'));
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TapSlider(
        label: tr('clip.volume', 'Volume'),
        value: clip.volume,
        min: 0,
        max: 2,
        format: _pct,
        onChangeStart: c.beginGesture,
        onChanged: (v) => c.setClipVolume(clip.id, volume: (v * 100).round() / 100, record: false),
      ),
      TapSwitchRow(
        title: tr('clip.mute', 'Mute this clip'),
        value: clip.muted,
        onChanged: (v) => c.setClipVolume(clip.id, muted: v),
      ),
    ]);
  }
}
