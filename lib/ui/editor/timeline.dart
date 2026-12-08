import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_600.dart';
import 'package:flutter/services.dart';

import '../../core/model/clip_region.dart';
import '../../core/model/zoom_region.dart';
import '../../l10n/strings.dart';
import '../../platform/native_bridge.dart';
import '../theme/app_theme.dart';
import 'editor_controller.dart';

/// Edits-style timeline: fixed centre playhead with the tracks scrolling under
/// it, a film strip for clips and a zoom lane. Drag to scrub, pinch to scale,
/// tap to select; drag a selected zoom to move it, drag the yellow handles to trim.
class EditorTimeline extends StatefulWidget {
  const EditorTimeline({super.key, required this.controller});
  final EditorController controller;

  @override
  State<EditorTimeline> createState() => _EditorTimelineState();
}

class _EditorTimelineState extends State<EditorTimeline> {
  final _scroll = ScrollController();
  double _pxPerMs = 0.06;
  bool _userScrolling = false;
  final Map<int, Offset> _pointers = {};
  List<String> _strip = const [];

  EditorController get c => widget.controller;

  static const double _ruler = 20;
  static const double _clipTrack = 56;
  static const double _zoomTrack = 34;
  static const double _gap = 8;

  @override
  void initState() {
    super.initState();
    c.timelineMs.addListener(_followPlayhead);
    c.addListener(_onChange);
    _loadStrip();
  }

  @override
  void dispose() {
    c.timelineMs.removeListener(_followPlayhead);
    c.removeListener(_onChange);
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadStrip() async {
    final frames = await NativeBridge.instance.filmstrip(c.item.videoPath, '${c.item.directory.path}/strip', 24);
    if (mounted) setState(() => _strip = frames);
  }

  void _onChange() => setState(() {});

  double _span() {
    final p = _pointers.values.toList();
    return p.length < 2 ? 0 : (p[0].dx - p[1].dx).abs();
  }

  void _followPlayhead() {
    if (_userScrolling || !_scroll.hasClients) return;
    final target = c.timelineMs.value * _pxPerMs;
    if ((target - _scroll.offset).abs() > 0.5) _scroll.jumpTo(target.clamp(0, _scroll.position.maxScrollExtent));
  }

  bool _onScroll(ScrollNotification n) {
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _userScrolling = true;
      if (c.playing) c.pause();
    } else if (n is ScrollUpdateNotification && _userScrolling) {
      c.seek(_scroll.offset / _pxPerMs);
    } else if (n is ScrollEndNotification && _userScrolling) {
      _userScrolling = false;
      c.seek(_scroll.offset / _pxPerMs);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return LayoutBuilder(builder: (context, box) {
      final half = box.maxWidth / 2;
      final contentWidth = math.max(1.0, c.durationMs * _pxPerMs);
      const height = _ruler + _clipTrack + _zoomTrack + _gap * 2 + 6;
      return Listener(
        onPointerDown: (e) => _pointers[e.pointer] = e.position,
        onPointerMove: (e) {
          if (!_pointers.containsKey(e.pointer)) return;
          if (_pointers.length == 2) {
            final before = _span();
            _pointers[e.pointer] = e.position;
            final after = _span();
            if (before > 20 && after > 20) {
              setState(() => _pxPerMs = (_pxPerMs * after / before).clamp(0.008, 1.2));
              _followPlayhead();
            }
          } else {
            _pointers[e.pointer] = e.position;
          }
        },
        onPointerUp: (e) => _pointers.remove(e.pointer),
        onPointerCancel: (e) => _pointers.remove(e.pointer),
        child: SizedBox(
          height: height,
          child: Stack(children: [
            NotificationListener<ScrollNotification>(
              onNotification: _onScroll,
              child: SingleChildScrollView(
                controller: _scroll,
                scrollDirection: Axis.horizontal,
                physics: const ClampingScrollPhysics(),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: half),
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: () => c.select(Selection.none, null),
                    child: SizedBox(
                      width: contentWidth,
                      height: height,
                      child: Stack(clipBehavior: Clip.none, children: [
                        Positioned(
                          left: 0,
                          top: 0,
                          width: contentWidth,
                          height: _ruler,
                          child: CustomPaint(painter: _RulerPainter(_pxPerMs, t.textMuted)),
                        ),
                        for (final clip in c.editor.clipRegions) _clipBlock(clip),
                        Positioned(
                          left: 0,
                          top: _ruler + _gap + _clipTrack + _gap,
                          width: contentWidth,
                          height: _zoomTrack,
                          child: DecoratedBox(
                            decoration: BoxDecoration(color: t.track.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(8)),
                          ),
                        ),
                        for (final zoom in c.editor.zoomRegions) _zoomBlock(zoom),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: half - 1,
              top: 0,
              bottom: 0,
              width: 2,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(color: t.text, borderRadius: BorderRadius.circular(1)),
                ),
              ),
            ),
          ]),
        ),
      );
    });
  }

  Widget _clipBlock(ClipRegion clip) {
    final selected = c.selection == Selection.clip && c.selectedId == clip.id;
    return Positioned(
      left: clip.startMs * _pxPerMs,
      top: _ruler + _gap,
      width: math.max(6.0, (clip.endMs - clip.startMs) * _pxPerMs),
      height: _clipTrack,
      child: _TimelineBlock(
        selected: selected,
        badge: selected ? _formatMs(clip.endMs - clip.startMs) : null,
        icon: clip.muted ? LucideIcons600.volumeX : null,
        speedLabel: clip.speed != 1 ? '${clip.speed}x' : null,
        onTap: () => c.select(Selection.clip, clip.id),
        onGestureBegin: c.beginGesture,
        onResizeStart: selected ? (dx) => c.trimClip(clip.id, startDelta: (dx / _pxPerMs).round(), record: false) : null,
        onResizeEnd: selected ? (dx) => c.trimClip(clip.id, endDelta: (dx / _pxPerMs).round(), record: false) : null,
        child: _FilmStrip(
          frames: _strip,
          fallback: c.item.hasThumbnail ? c.item.thumbnailPath : null,
          sourceStartMs: clip.sourceStart,
          sourceEndMs: clip.sourceEnd,
          sourceDurationMs: c.info.durationMs,
        ),
      ),
    );
  }

  Widget _zoomBlock(ZoomRegion zoom) {
    final t = context.tap;
    final selected = c.selection == Selection.zoom && c.selectedId == zoom.id;
    return Positioned(
      left: zoom.startMs * _pxPerMs,
      top: _ruler + _gap + _clipTrack + _gap,
      width: math.max(8.0, (zoom.endMs - zoom.startMs) * _pxPerMs),
      height: _zoomTrack,
      child: _TimelineBlock(
        selected: selected,
        onTap: () {
          c.select(Selection.zoom, zoom.id);
          final now = c.timelineMs.value;
          if (now < zoom.startMs || now > zoom.endMs) c.seek(zoom.startMs + (zoom.endMs - zoom.startMs) * 0.4);
        },
        onGestureBegin: c.beginGesture,
        onDrag: selected
            ? (dx) {
                final z = c.selectedZoom!;
                final d = (dx / _pxPerMs).round();
                c.setZoomSpan(z.id, z.startMs + d, z.endMs + d);
              }
            : null,
        onResizeStart: selected
            ? (dx) {
                final z = c.selectedZoom!;
                c.setZoomSpan(z.id, z.startMs + (dx / _pxPerMs).round(), z.endMs);
              }
            : null,
        onResizeEnd: selected
            ? (dx) {
                final z = c.selectedZoom!;
                c.setZoomSpan(z.id, z.startMs, z.endMs + (dx / _pxPerMs).round());
              }
            : null,
        child: Container(
          color: t.zoomTrack,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.centerLeft,
          child: Row(children: [
            const Icon(LucideIcons600.zoomIn, size: 14, color: Colors.white),
            const SizedBox(width: 4),
            Flexible(
              child: Text('${zoom.scale}x',
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white)),
            ),
          ]),
        ),
      ),
    );
  }
}

String _formatMs(int ms) {
  final s = ms / 1000;
  if (s < 60) return '${s.toStringAsFixed(1)}s';
  return '${s ~/ 60}m ${(s % 60).round()}s';
}

/// A rounded timeline item; when selected it gets the yellow frame and grab handles.
class _TimelineBlock extends StatelessWidget {
  const _TimelineBlock({
    required this.selected,
    required this.child,
    required this.onTap,
    required this.onGestureBegin,
    this.onDrag,
    this.onResizeStart,
    this.onResizeEnd,
    this.badge,
    this.icon,
    this.speedLabel,
  });

  final bool selected;
  final Widget child;
  final VoidCallback onTap;
  final VoidCallback onGestureBegin;
  final void Function(double dx)? onDrag;
  final void Function(double dx)? onResizeStart;
  final void Function(double dx)? onResizeEnd;
  final String? badge;
  final IconData? icon;
  final String? speedLabel;

  static const double _handle = 16;

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return Stack(clipBehavior: Clip.none, children: [
      Positioned.fill(
        child: GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          onHorizontalDragStart: onDrag == null ? null : (_) => onGestureBegin(),
          onHorizontalDragUpdate: onDrag == null ? null : (d) => onDrag!(d.delta.dx),
          dragStartBehavior: DragStartBehavior.down,
          child: AnimatedContainer(
            duration: Motion.fast,
            margin: const EdgeInsets.symmetric(horizontal: 1),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: selected ? t.accent : Colors.transparent, width: 2.5),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Stack(fit: StackFit.expand, children: [
                child,
                if (badge != null || icon != null || speedLabel != null)
                  Positioned(
                    left: 4,
                    top: 4,
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (badge != null) _chip(badge!),
                      if (speedLabel != null) _chip(speedLabel!),
                      if (icon != null) _chip(null, icon: icon),
                    ]),
                  ),
              ]),
            ),
          ),
        ),
      ),
      if (selected && onResizeStart != null) _handleAt(context, left: true, onUpdate: onResizeStart!),
      if (selected && onResizeEnd != null) _handleAt(context, left: false, onUpdate: onResizeEnd!),
    ]);
  }

  Widget _chip(String? text, {IconData? icon}) => Container(
        margin: const EdgeInsets.only(right: 4),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(5)),
        child: icon != null
            ? Icon(icon, size: 11, color: Colors.white)
            : Text(text!, style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w600)),
      );

  Widget _handleAt(BuildContext context, {required bool left, required void Function(double) onUpdate}) {
    final t = context.tap;
    return Positioned(
      left: left ? -_handle + 3 : null,
      right: left ? null : -_handle + 3,
      top: 0,
      bottom: 0,
      width: _handle,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (_) {
          HapticFeedback.selectionClick();
          onGestureBegin();
        },
        onHorizontalDragUpdate: (d) => onUpdate(d.delta.dx),
        child: Container(
          decoration: BoxDecoration(
            color: t.accent,
            borderRadius: BorderRadius.horizontal(
              left: left ? const Radius.circular(8) : Radius.zero,
              right: left ? Radius.zero : const Radius.circular(8),
            ),
          ),
          alignment: Alignment.center,
          child: Container(width: 3, height: 16, decoration: BoxDecoration(color: t.onAccent, borderRadius: BorderRadius.circular(2))),
        ),
      ),
    );
  }
}

/// Thumbnails across a clip, picked by source time.
class _FilmStrip extends StatelessWidget {
  const _FilmStrip({
    required this.frames,
    required this.fallback,
    required this.sourceStartMs,
    required this.sourceEndMs,
    required this.sourceDurationMs,
  });

  final List<String> frames;
  final String? fallback;
  final int sourceStartMs;
  final int sourceEndMs;
  final int sourceDurationMs;

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return LayoutBuilder(builder: (context, box) {
      final tileW = box.maxHeight * 0.6;
      final count = math.max(1, (box.maxWidth / tileW).ceil());
      return Container(
        color: t.raised,
        child: Row(children: [
          for (var i = 0; i < count; i++)
            SizedBox(
              width: tileW,
              height: box.maxHeight,
              child: _tile((sourceStartMs + (sourceEndMs - sourceStartMs) * (i + 0.5) / count)),
            ),
        ]),
      );
    });
  }

  Widget _tile(double sourceMs) {
    String? path = fallback;
    if (frames.isNotEmpty && sourceDurationMs > 0) {
      final index = (sourceMs / sourceDurationMs * frames.length).floor().clamp(0, frames.length - 1);
      path = frames[index];
    }
    if (path == null) return const SizedBox.shrink();
    return Image.file(File(path), fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: 120);
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter(this.pxPerMs, this.color);
  final double pxPerMs;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const steps = [100, 250, 500, 1000, 2000, 5000, 10000, 15000, 30000, 60000, 120000, 300000];
    final step = steps.firstWhere((s) => s * pxPerMs >= 64, orElse: () => steps.last);
    final dot = Paint()..color = color.withValues(alpha: 0.5);
    final style = TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w500);
    final total = size.width / pxPerMs;
    for (var t = 0; t <= total; t += step) {
      final x = t * pxPerMs;
      final tp = TextPainter(text: TextSpan(text: _label(t), style: style), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(x - tp.width / 2, 0));
      // Edits-style dots between labels.
      final mid = x + step * pxPerMs / 2;
      canvas.drawCircle(Offset(mid, size.height / 2 - 1), 1.3, dot);
    }
  }

  String _label(int ms) {
    final s = ms ~/ 1000;
    if (ms % 1000 != 0) return '${(ms / 1000).toStringAsFixed(1)}s';
    return s < 60 ? '${s}s' : '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  bool shouldRepaint(_RulerPainter old) => old.pxPerMs != pxPerMs || old.color != color;
}

/// Used by tool bars to show an empty-state hint above the timeline.
String timelineHint() => tr('editor.timelineHint', 'Pinch to zoom the timeline');
