import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons_600.dart';

import '../../core/model/export_settings.dart';
import '../../core/model/frame_style.dart';
import '../../data/library.dart';
import '../../l10n/strings.dart';
import '../../state/providers.dart';
import '../widgets/skeleton.dart';
import '../theme/app_theme.dart';
import '../widgets/tap_widgets.dart';
import 'editor_controller.dart';
import 'export_sheet.dart';
import 'panels.dart';
import 'preview.dart';
import 'timeline.dart';

class EditorScreen extends ConsumerStatefulWidget {
  const EditorScreen({super.key, required this.item});
  final LibraryItem item;

  @override
  ConsumerState<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends ConsumerState<EditorScreen> with SingleTickerProviderStateMixin {
  EditorController? _controller;
  late final Ticker _ticker;
  Duration _last = Duration.zero;
  ToolPanel? _panel;
  ExportSettings _exportSettings = const ExportSettings();

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((elapsed) {
      final delta = elapsed - _last;
      _last = elapsed;
      _controller?.tick(delta);
    })
      ..start();
  }

  /// Attaches to the controller once the provider has opened it.
  void _attach(EditorController c) {
    if (identical(_controller, c)) return;
    _controller?.removeListener(_rebuild);
    _controller = c;
    c.addListener(_rebuild);
  }

  void _rebuild() {
    final c = _controller;
    if (c == null || !mounted) return;
    if ((_panel == ToolPanel.speed || _panel == ToolPanel.volume) && c.selectedClip == null) _panel = null;
    setState(() {});
  }

  @override
  void dispose() {
    _ticker.dispose();
    _controller?.removeListener(_rebuild);
    super.dispose();
  }

  void _open(ToolPanel panel) => setState(() => _panel = panel);

  Future<void> _rename(EditorController c) async {
    final controller = TextEditingController(text: c.project.name);
    final t = context.tap;
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('editor.rename', 'Project name')),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            filled: true,
            fillColor: t.raised,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(Shape.md), borderSide: BorderSide.none),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('common.cancel', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(context, controller.text), child: Text(tr('common.save', 'Save'))),
        ],
      ),
    );
    if (name != null) c.rename(name);
  }

  void _quickSettings(EditorController c) {
    showGlassPopover(context, builder: (context) {
      return StatefulBuilder(builder: (context, setLocal) {
        void set(ExportSettings s) {
          setState(() => _exportSettings = s);
          setLocal(() {});
        }

        final t = context.tap;
        Widget label(String s) => Padding(
              padding: const EdgeInsets.only(bottom: 8, top: 4),
              child: Text(s, style: context.type.labelMedium?.copyWith(color: t.textMuted)),
            );
        return SizedBox(
          width: 290,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            label(tr('export.resolution', 'Resolution')),
            TapSegmented<ExportQuality>(
              values: const [ExportQuality.hd, ExportQuality.medium, ExportQuality.good, ExportQuality.high],
              selected: _exportSettings.quality,
              label: (q) => exportQualityLabels[q]!,
              dense: true,
              onChanged: (q) => set(_exportSettings.copyWith(quality: q)),
            ),
            const SizedBox(height: 14),
            label(tr('export.frameRate', 'Frame rate')),
            TapSegmented<int>(
              values: mp4FrameRates,
              selected: _exportSettings.frameRate,
              label: (f) => '$f fps',
              dense: true,
              onChanged: (f) => set(_exportSettings.copyWith(frameRate: f)),
            ),
            const SizedBox(height: 14),
            label(tr('ratio.aspect', 'Aspect ratio')),
            Row(children: [
              for (final r in const ['9:16', '4:5', '1:1', '16:9'])
                Expanded(
                  child: Pressable(
                    onTap: () {
                      c.update((e) => e.copyWith(aspectRatio: r));
                      setLocal(() {});
                    },
                    child: Column(children: [
                      AnimatedContainer(
                        duration: Motion.fast,
                        height: 50,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: c.editor.aspectRatio == r ? t.accentSoft : t.raised,
                          borderRadius: BorderRadius.circular(Shape.md),
                          border: Border.all(color: c.editor.aspectRatio == r ? t.accent : t.outline),
                        ),
                        alignment: Alignment.center,
                        child: Builder(builder: (context) {
                          final v = aspectRatioValue(r, 1);
                          return Container(
                            width: v >= 1 ? 26 : 26 * v,
                            height: v >= 1 ? 26 / v : 26,
                            decoration: BoxDecoration(
                              border: Border.all(color: c.editor.aspectRatio == r ? t.accent : t.textMuted, width: 1.6),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          );
                        }),
                      ),
                      const SizedBox(height: 4),
                      Text(r, style: context.type.labelSmall),
                    ]),
                  ),
                ),
            ]),
          ]),
        );
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    final async = ref.watch(editorProvider(widget.item));
    final c = async.value;
    if (c != null) _attach(c);
    ref.listen(exportProvider, (prev, next) {
      if (prev?.phase == next.phase || next.projectId != widget.item.id) return;
      if (next.phase == ExportPhase.failed) ExportResultSheet.show(context);
      if (next.phase == ExportPhase.done) {
        // Ask for a rating only after the user has seen a finished video.
        ExportResultSheet.show(context).then((_) {
          if (context.mounted) maybeAskForRating(context);
        });
      }
    });
    return Scaffold(
      backgroundColor: t.canvas,
      body: SafeArea(
        child: async.hasError
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('${tr('editor.openFailed', 'Could not open this recording.')}\n${async.error}', textAlign: TextAlign.center),
                ),
              )
            : c == null
                ? const _EditorSkeleton()
                : PopScope(
                    canPop: _panel == null && c.selection == Selection.none,
                    onPopInvokedWithResult: (didPop, _) {
                      if (didPop) return;
                      if (_panel != null) {
                        setState(() => _panel = null);
                      } else {
                        c.select(Selection.none, null);
                      }
                    },
                    child: Column(children: [
                      _topBar(c),
                      Expanded(
                        child: Container(
                          margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                          decoration: BoxDecoration(color: t.stage, borderRadius: BorderRadius.circular(Shape.lg)),
                          padding: const EdgeInsets.all(10),
                          child: EditorPreview(controller: c),
                        ),
                      ),
                      _Transport(controller: c),
                      EditorTimeline(controller: c),
                      AnimatedSize(
                        duration: Motion.medium,
                        curve: Motion.emphasized,
                        alignment: Alignment.bottomCenter,
                        child: AnimatedSwitcher(
                          duration: Motion.medium,
                          switchInCurve: Motion.emphasized,
                          switchOutCurve: Motion.standard,
                          transitionBuilder: (child, a) => FadeTransition(
                            opacity: a,
                            child: SlideTransition(
                              position: Tween(begin: const Offset(0, 0.08), end: Offset.zero).animate(a),
                              child: child,
                            ),
                          ),
                          child: _bottom(c),
                        ),
                      ),
                    ]),
                  ),
      ),
    );
  }

  Widget _topBar(EditorController c) {
    final t = context.tap;
    final title = c.project.name.isEmpty ? tr('editor.untitled', 'Untitled') : c.project.name;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
      child: Row(children: [
        IconButton(onPressed: () => Navigator.maybePop(context), icon: const Icon(LucideIcons600.x)),
        Expanded(
          child: Pressable(
            onTap: () => _rename(c),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(child: Text(title, overflow: TextOverflow.ellipsis, style: context.type.titleMedium)),
              const SizedBox(width: 4),
              Icon(LucideIcons600.chevronDown, size: 16, color: t.textMuted),
            ]),
          ),
        ),
        Pressable(
          onTap: () => _quickSettings(c),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Shape.md),
              border: Border.all(color: t.outline),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(exportQualityLabels[_exportSettings.quality]!, style: context.type.labelLarge),
              const SizedBox(width: 2),
              Icon(LucideIcons600.chevronDown, size: 14, color: t.textMuted),
            ]),
          ),
        ),
        const SizedBox(width: 8),
        _ExportButton(
          onTap: () async {
            final settings = await ExportSheet.show(context, c, _exportSettings);
            if (settings == null || !mounted) return;
            setState(() => _exportSettings = settings);
            ref.read(exportProvider.notifier).start(c, settings);
          },
        ),
      ]),
    );
  }

  Widget _bottom(EditorController c) {
    if (_panel != null) {
      return SizedBox(
        key: ValueKey('panel-$_panel'),
        height: MediaQuery.sizeOf(context).height * 0.36,
        child: buildToolPanel(context, c, _panel!, () => setState(() => _panel = null)),
      );
    }
    switch (c.selection) {
      case Selection.clip:
        final clip = c.selectedClip;
        return _ToolBar(key: const ValueKey('clip-bar'), onBack: () => c.select(Selection.none, null), items: [
          ToolButton(icon: LucideIcons600.scissors, label: tr('clip.split', 'Split'), onTap: () {
            if (!c.splitAtPlayhead()) toast(context, tr('clip.splitHint', 'Move the playhead inside the clip, away from its edges.'));
          }),
          ToolButton(icon: LucideIcons600.gauge, label: tr('clip.speed', 'Speed'), onTap: () => _open(ToolPanel.speed)),
          ToolButton(
            icon: clip?.muted == true ? LucideIcons600.volumeX : LucideIcons600.volume2,
            label: tr('clip.volume', 'Volume'),
            onTap: () => _open(ToolPanel.volume),
          ),
          ToolButton(icon: LucideIcons600.copy, label: tr('clip.duplicate', 'Duplicate'), onTap: () => c.duplicateClip(clip!.id)),
          ToolButton(
            icon: LucideIcons600.trash2,
            label: tr('common.delete', 'Delete'),
            danger: true,
            enabled: c.editor.clipRegions.length > 1,
            onTap: () => c.deleteSelected(),
          ),
        ]);
      case Selection.zoom:
        return _ToolBar(key: const ValueKey('zoom-bar'), onBack: () => c.select(Selection.none, null), items: [
          ToolButton(icon: LucideIcons600.slidersHorizontal, label: tr('zoom.amountShort', 'Amount'), onTap: () => _open(ToolPanel.zoom)),
          ToolButton(icon: LucideIcons600.copy, label: tr('clip.duplicate', 'Duplicate'), onTap: c.duplicateSelectedZoom),
          ToolButton(icon: LucideIcons600.trash2, label: tr('common.delete', 'Delete'), danger: true, onTap: c.deleteSelected),
        ]);
      case Selection.frame:
        return _ToolBar(key: const ValueKey('frame-bar'), onBack: () => c.select(Selection.none, null), items: [
          ToolButton(icon: LucideIcons600.smartphone, label: tr('tool.frame', 'Frame'), onTap: () => _open(ToolPanel.frame)),
          ToolButton(icon: LucideIcons600.wallpaper, label: tr('tool.background', 'Background'), onTap: () => _open(ToolPanel.background)),
          ToolButton(
            icon: LucideIcons600.rotateCcw,
            label: tr('frame.recenter', 'Recenter'),
            enabled: c.editor.frameScale != 1 || c.editor.frameOffsetX != 0 || c.editor.frameOffsetY != 0,
            onTap: c.resetFramePlacement,
          ),
        ]);
      case Selection.webcam:
        return _ToolBar(key: const ValueKey('webcam-bar'), onBack: () => c.select(Selection.none, null), items: [
          ToolButton(icon: LucideIcons600.circleUser, label: tr('tool.webcam', 'Webcam'), onTap: () => _open(ToolPanel.webcam)),
          ToolButton(
            icon: LucideIcons600.eyeOff,
            label: tr('webcam.hide', 'Hide'),
            onTap: () {
              c.update((e) => e.copyWith(webcam: e.webcam.copyWith(enabled: false)));
              c.select(Selection.none, null);
            },
          ),
        ]);
      case Selection.none:
        return _ToolBar(key: const ValueKey('main-bar'), items: [
          ToolButton(icon: LucideIcons600.zoomIn, label: tr('tool.zoom', 'Zoom'), onTap: () => _open(ToolPanel.zoom)),
          ToolButton(icon: LucideIcons600.smartphone, label: tr('tool.frame', 'Frame'), onTap: () => _open(ToolPanel.frame)),
          ToolButton(icon: LucideIcons600.wallpaper, label: tr('tool.background', 'Background'), onTap: () => _open(ToolPanel.background)),
          ToolButton(icon: LucideIcons600.mousePointerClick, label: tr('tool.touches', 'Touches'), onTap: () => _open(ToolPanel.touch)),
          ToolButton(icon: LucideIcons600.circleUser, label: tr('tool.webcam', 'Webcam'), onTap: () => _open(ToolPanel.webcam)),
          ToolButton(icon: LucideIcons600.crop, label: tr('tool.ratio', 'Ratio'), onTap: () => _open(ToolPanel.ratio)),
          ToolButton(icon: LucideIcons600.scissors, label: tr('clip.split', 'Split'), onTap: () {
            if (!c.splitAtPlayhead()) toast(context, tr('clip.splitHint', 'Move the playhead inside the clip, away from its edges.'));
          }),
        ]);
    }
  }
}

class _ToolBar extends StatelessWidget {
  const _ToolBar({super.key, required this.items, this.onBack});
  final List<Widget> items;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return Container(
      height: 78,
      decoration: BoxDecoration(border: Border(top: BorderSide(color: t.outline))),
      child: Row(children: [
        if (onBack != null) ...[
          IconButton(
            onPressed: () {
              Haptics.tap();
              onBack!();
            },
            icon: const Icon(LucideIcons600.chevronLeft, size: 24),
          ),
          Container(width: 1, height: 34, color: t.outline),
        ],
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            children: items,
          ),
        ),
      ]),
    );
  }
}

class _Transport extends StatelessWidget {
  const _Transport({required this.controller});
  final EditorController controller;

  String _fmt(double ms) {
    final s = ms ~/ 1000;
    return '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final t = context.tap;
    return SizedBox(
      height: 52,
      child: Stack(alignment: Alignment.center, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: 10),
            child: Pressable(
              onTap: c.togglePlay,
              scale: 0.9,
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(color: t.pill, shape: BoxShape.circle),
                child: AnimatedSwitcher(
                  duration: Motion.fast,
                  transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                  child: Icon(c.playing ? LucideIcons600.pause : LucideIcons600.play,
                      key: ValueKey(c.playing), size: 18, color: t.onPill),
                ),
              ),
            ),
          ),
        ),
        ValueListenableBuilder<double>(
          valueListenable: c.timelineMs,
          builder: (_, ms, _) => Text.rich(
            TextSpan(children: [
              TextSpan(text: _fmt(ms), style: context.type.labelLarge),
              TextSpan(text: '  /  ${_fmt(c.durationMs.toDouble())}', style: context.type.labelMedium?.copyWith(color: t.textMuted)),
            ]),
            style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(onPressed: c.canUndo ? c.undo : null, icon: const Icon(LucideIcons600.undo2, size: 20)),
            IconButton(onPressed: c.canRedo ? c.redo : null, icon: const Icon(LucideIcons600.redo2, size: 20)),
            const SizedBox(width: 4),
          ]),
        ),
      ]),
    );
  }
}


/// Export button that turns into live progress while an export runs in the background.
class _ExportButton extends ConsumerWidget {
  const _ExportButton({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(exportProvider);
    final t = context.tap;
    return AnimatedSwitcher(
      duration: Motion.medium,
      child: status.running
          ? Pressable(
              key: const ValueKey('progress'),
              onTap: () => ref.read(exportProvider.notifier).cancel(),
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(Shape.md)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox.square(
                    dimension: 18,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: status.progress),
                      duration: Motion.medium,
                      builder: (_, v, _) => CircularProgressIndicator(
                        value: v <= 0 ? null : v,
                        strokeWidth: 2.4,
                        color: t.accent,
                        backgroundColor: t.accent.withValues(alpha: 0.18),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('${(status.progress * 100).round()}%',
                      style: context.type.labelLarge?.copyWith(color: t.accent, fontFeatures: const [FontFeature.tabularFigures()])),
                ]),
              ),
            )
          : AccentButton(
              key: const ValueKey('export'),
              height: 40,
              label: tr('editor.export', 'Export'),
              icon: LucideIcons600.arrowUpFromLine,
              onTap: onTap,
            ),
    );
  }
}

/// Layout-shaped placeholder shown while the recording opens, so nothing jumps.
class _EditorSkeleton extends StatelessWidget {
  const _EditorSkeleton();

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 12, 4),
        child: Row(children: [
          IconButton(onPressed: () => Navigator.maybePop(context), icon: const Icon(LucideIcons600.x)),
          const Skeleton(width: 120, height: 18, radius: 6),
          const Spacer(),
          const Skeleton(width: 70, height: 38),
          const SizedBox(width: 8),
          const Skeleton(width: 96, height: 40),
        ]),
      ),
      Expanded(
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          decoration: BoxDecoration(color: t.stage, borderRadius: BorderRadius.circular(Shape.lg)),
          alignment: Alignment.center,
          padding: const EdgeInsets.all(28),
          child: const AspectRatio(aspectRatio: 9 / 16, child: Skeleton(radius: Shape.lg)),
        ),
      ),
      const SizedBox(height: 52),
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Column(children: [
          Skeleton(height: 56),
          SizedBox(height: 8),
          Skeleton(height: 34),
        ]),
      ),
      Container(
        height: 78,
        decoration: BoxDecoration(border: Border(top: BorderSide(color: t.outline))),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: const Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Skeleton(width: 44, height: 44),
          Skeleton(width: 44, height: 44),
          Skeleton(width: 44, height: 44),
          Skeleton(width: 44, height: 44),
          Skeleton(width: 44, height: 44),
        ]),
      ),
    ]);
  }
}
