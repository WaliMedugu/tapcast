import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Gentle press feedback: scales to 98% and gives a light tick.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.onTap, this.onLongPress, this.haptic = true, this.scale = 0.98});
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool haptic;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => setState(() => _down = true) : null,
      onTapCancel: enabled ? () => setState(() => _down = false) : null,
      onTapUp: enabled ? (_) => setState(() => _down = false) : null,
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.haptic) Haptics.tap();
              widget.onTap!();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              Haptics.heavy();
              widget.onLongPress!();
            },
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: Motion.fast,
        curve: Motion.standard,
        child: widget.child,
      ),
    );
  }
}

/// Segmented control: a quiet track with a raised, bordered thumb that slides.
class TapSegmented<T> extends StatelessWidget {
  const TapSegmented({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onChanged,
    this.dense = false,
    this.icon,
  });

  final List<T> values;
  final T? selected;
  final String Function(T) label;
  final IconData? Function(T)? icon;
  final ValueChanged<T> onChanged;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final c = context.tap;
    final index = selected == null ? -1 : values.indexOf(selected as T);
    final height = dense ? 36.0 : 42.0;
    return Container(
      height: height,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.raised,
        borderRadius: BorderRadius.circular(Shape.md),
        border: Border.all(color: c.outline.withValues(alpha: 0.6)),
      ),
      child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth / values.length;
        return Stack(children: [
          if (index >= 0)
            AnimatedPositioned(
              duration: Motion.medium,
              curve: Motion.emphasized,
              left: w * index,
              top: 0,
              bottom: 0,
              width: w,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.surface,
                  borderRadius: BorderRadius.circular(Shape.md - 3),
                  border: Border.all(color: c.outline),
                  boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 4, offset: Offset(0, 1))],
                ),
              ),
            ),
          Row(children: [
            for (var i = 0; i < values.length; i++)
              Expanded(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (i == index) return;
                    Haptics.tap();
                    onChanged(values[i]);
                  },
                  child: Center(
                    child: AnimatedDefaultTextStyle(
                      duration: Motion.fast,
                      style: context.type.labelLarge!.copyWith(
                        color: i == index ? c.text : c.textMuted,
                        fontSize: dense ? 12.5 : 13.5,
                      ),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        if (icon?.call(values[i]) != null) ...[
                          Icon(icon!(values[i]), size: 15, color: i == index ? c.text : c.textMuted),
                          const SizedBox(width: 6),
                        ],
                        Flexible(child: Text(label(values[i]), maxLines: 1, overflow: TextOverflow.ellipsis)),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ]);
      }),
    );
  }
}

/// Icon over a small label, for the editor's tool bar.
class ToolButton extends StatelessWidget {
  const ToolButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.enabled = true,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;
  final bool enabled;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = context.tap;
    final color = !enabled
        ? c.faint.withValues(alpha: 0.5)
        : danger
            ? c.danger
            : active
                ? c.accent
                : c.text;
    return Pressable(
      onTap: enabled ? onTap : null,
      scale: 0.92,
      child: SizedBox(
        width: 68,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          AnimatedContainer(
            duration: Motion.fast,
            width: 40,
            height: 32,
            decoration: BoxDecoration(
              color: active ? c.accentSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(Shape.md),
            ),
            child: Icon(icon, color: color, size: 21),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.type.labelSmall?.copyWith(color: active ? c.accent : c.textMuted),
          ),
        ]),
      ),
    );
  }
}

/// Label and value on one line, slider underneath.
class TapSlider extends StatelessWidget {
  const TapSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.format,
    required this.onChanged,
    this.onChangeStart,
    this.onChangeEnd,
    this.divisions,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String Function(double) format;
  final ValueChanged<double> onChanged;
  final VoidCallback? onChangeStart;
  final VoidCallback? onChangeEnd;
  final int? divisions;

  @override
  Widget build(BuildContext context) {
    final c = context.tap;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(label, style: context.type.bodyMedium)),
          Text(format(value),
              style: context.type.labelMedium?.copyWith(color: c.textMuted, fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(overlayShape: const RoundSliderOverlayShape(overlayRadius: 18)),
          child: Slider(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChangeStart: (_) => onChangeStart?.call(),
            onChangeEnd: (_) => onChangeEnd?.call(),
            onChanged: (v) {
              if (divisions != null) Haptics.tap();
              onChanged(v);
            },
          ),
        ),
      ]),
    );
  }
}

/// A switch row with title and optional description.
class TapSwitchRow extends StatelessWidget {
  const TapSwitchRow({super.key, required this.title, this.subtitle, required this.value, required this.onChanged, this.icon});
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final c = context.tap;
    return Pressable(
      scale: 1,
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(children: [
          if (icon != null) ...[Icon(icon, size: 20, color: c.textMuted), const SizedBox(width: 14)],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: context.type.bodyLarge),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(subtitle!, style: context.type.bodySmall),
              ],
            ]),
          ),
          const SizedBox(width: 12),
          Switch(
            value: value,
            onChanged: (v) {
              Haptics.tap();
              onChanged(v);
            },
          ),
        ]),
      ),
    );
  }
}

/// Section heading inside panels and sheets.
class TapSection extends StatelessWidget {
  const TapSection({super.key, required this.title, required this.children, this.trailing});
  final String title;
  final List<Widget> children;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.tap;
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(title, style: context.type.labelMedium?.copyWith(color: c.textMuted))),
          ?trailing,
        ]),
        const SizedBox(height: 10),
        ...children,
      ]),
    );
  }
}

/// Bordered group of rows separated by hairlines (settings style).
class GroupCard extends StatelessWidget {
  const GroupCard({super.key, required this.children, this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 4)});
  final List<Widget> children;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final c = context.tap;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(Shape.lg),
        border: Border.all(color: c.outline),
      ),
      padding: padding,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) Divider(color: c.outline, height: 1),
          children[i],
        ],
      ]),
    );
  }
}

/// Full-width bottom sheet with a grab handle, serif title and optional ✓.
class FloatingSheet extends StatelessWidget {
  const FloatingSheet({super.key, required this.child, this.title, this.onDone});
  final Widget child;
  final String? title;
  final VoidCallback? onDone;

  static Future<T?> show<T>(BuildContext context, {required WidgetBuilder builder, bool dismissible = true}) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      isDismissible: dismissible,
      enableDrag: dismissible,
      useSafeArea: true,
      barrierColor: const Color(0x52000000),
      sheetAnimationStyle: const AnimationStyle(duration: Motion.slow, reverseDuration: Motion.medium),
      builder: builder,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.tap;
    return Container(
      decoration: BoxDecoration(
        color: c.sheet,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(Shape.sheet)),
        border: Border(top: BorderSide(color: c.outline)),
      ),
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(
          child: Container(
            margin: const EdgeInsets.only(top: 10, bottom: 6),
            width: 36,
            height: 4,
            decoration: BoxDecoration(color: c.outline, borderRadius: BorderRadius.circular(2)),
          ),
        ),
        if (title != null || onDone != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 6, 10, 4),
            child: Row(children: [
              if (title != null) Expanded(child: Text(title!, style: context.type.titleLarge)) else const Spacer(),
              if (onDone != null)
                IconButton(
                  onPressed: () {
                    Haptics.confirm();
                    onDone!();
                  },
                  icon: Icon(Icons.check_rounded, color: c.accent),
                ),
            ]),
          ),
        Flexible(child: child),
      ]),
    );
  }
}

/// Solid popover card with a hairline border and a soft shadow.
class GlassCard extends StatelessWidget {
  const GlassCard({super.key, required this.child, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final c = context.tap;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: c.sheet,
        borderRadius: BorderRadius.circular(Shape.lg),
        border: Border.all(color: c.outline),
        boxShadow: const [BoxShadow(color: Color(0x1F000000), blurRadius: 24, offset: Offset(0, 8))],
      ),
      child: child,
    );
  }
}

/// Shows a [GlassCard] under the top-right corner with a soft scale-in.
Future<void> showGlassPopover(BuildContext context, {required WidgetBuilder builder, double top = 56}) {
  return showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: const Color(0x1F000000),
    transitionDuration: Motion.medium,
    pageBuilder: (context, _, _) => SafeArea(
      child: Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: EdgeInsets.only(top: top, right: 12, left: 48),
          child: Material(type: MaterialType.transparency, child: GlassCard(child: builder(context))),
        ),
      ),
    ),
    transitionBuilder: (context, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: Motion.emphasized);
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(scale: Tween(begin: 0.95, end: 1.0).animate(curved), alignment: Alignment.topRight, child: child),
      );
    },
  );
}

/// Swatch / tile with an accent ring when selected.
class SwatchTile extends StatelessWidget {
  const SwatchTile({super.key, required this.selected, required this.onTap, required this.child, this.size = 56});
  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.tap;
    return Pressable(
      onTap: onTap,
      scale: 0.94,
      child: AnimatedContainer(
        duration: Motion.fast,
        width: size,
        height: size,
        padding: EdgeInsets.all(selected ? 3 : 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(Shape.md + 2),
          border: Border.all(color: selected ? c.accent : c.outline, width: selected ? 2 : 1),
        ),
        child: ClipRRect(borderRadius: BorderRadius.circular(selected ? Shape.md - 2 : Shape.md + 1), child: child),
      ),
    );
  }
}

/// Bordered chip with an icon, for quick options.
class TapChip extends StatelessWidget {
  const TapChip({super.key, required this.icon, required this.label, required this.onTap, this.active = true});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.tap;
    return Pressable(
      onTap: onTap,
      scale: 0.95,
      child: AnimatedContainer(
        duration: Motion.fast,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: active ? c.surface : c.raised,
          borderRadius: BorderRadius.circular(Shape.md),
          border: Border.all(color: c.outline),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 16, color: active ? c.text : c.faint),
          const SizedBox(width: 7),
          Text(label, style: context.type.labelMedium?.copyWith(color: active ? c.text : c.faint)),
        ]),
      ),
    );
  }
}

/// The one clay-coloured call to action on a screen.
class AccentButton extends StatelessWidget {
  const AccentButton({super.key, required this.label, required this.onTap, this.icon, this.height = 48, this.expand = false});
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final double height;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final c = context.tap;
    final enabled = onTap != null;
    return Pressable(
      onTap: onTap == null
          ? null
          : () {
              Haptics.confirm();
              onTap!();
            },
      haptic: false,
      child: AnimatedContainer(
        duration: Motion.fast,
        height: height,
        width: expand ? double.infinity : null,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        decoration: BoxDecoration(
          color: enabled ? c.accent : c.raised,
          borderRadius: BorderRadius.circular(Shape.md),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
          if (icon != null) ...[Icon(icon, size: 18, color: enabled ? c.onAccent : c.faint), const SizedBox(width: 8)],
          Text(label, style: context.type.labelLarge?.copyWith(color: enabled ? c.onAccent : c.faint)),
        ]),
      ),
    );
  }
}
