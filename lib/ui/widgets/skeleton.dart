import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Soft shimmering placeholder used while content loads in the background.
class Skeleton extends StatefulWidget {
  const Skeleton({super.key, this.width, this.height, this.radius = Shape.md, this.child});
  final double? width;
  final double? height;
  final double radius;
  final Widget? child;

  @override
  State<Skeleton> createState() => _SkeletonState();
}

class _SkeletonState extends State<Skeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return AnimatedBuilder(
      animation: _a,
      builder: (context, child) {
        final x = _a.value * 3 - 1;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            gradient: LinearGradient(
              begin: Alignment(x - 1, -0.3),
              end: Alignment(x + 1, 0.3),
              colors: [t.raised, Color.lerp(t.raised, t.surface, 0.7)!, t.raised],
              stops: const [0.25, 0.5, 0.75],
            ),
          ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

/// Fades content in once it replaces a placeholder.
class FadeInSwitcher extends StatelessWidget {
  const FadeInSwitcher({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
        duration: Motion.medium,
        switchInCurve: Motion.emphasized,
        switchOutCurve: Motion.standard,
        child: child,
      );
}
