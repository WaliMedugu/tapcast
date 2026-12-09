import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons_600.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/model/export_settings.dart';
import '../../l10n/strings.dart';
import '../../platform/native_bridge.dart';
import '../../render/export_job.dart';
import '../../settings/app_settings.dart';
import '../../state/providers.dart';
import '../theme/app_theme.dart';
import '../widgets/skeleton.dart';
import '../widgets/tap_widgets.dart';
import 'editor_controller.dart';

/// Export options. Returns the
/// chosen settings; the export itself then runs in the background.
class ExportSheet extends StatefulWidget {
  const ExportSheet({super.key, required this.controller, required this.initial});
  final EditorController controller;
  final ExportSettings initial;

  static Future<ExportSettings?> show(BuildContext context, EditorController controller, ExportSettings initial) =>
      FloatingSheet.show<ExportSettings>(context, builder: (_) => ExportSheet(controller: controller, initial: initial));

  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  late ExportSettings _settings = widget.initial;
  ExportPlan? _plan;

  @override
  void initState() {
    super.initState();
    _replan();
  }

  Future<void> _replan() async {
    final plan = await planExport(widget.controller.project, _settings);
    if (mounted) setState(() => _plan = plan);
  }

  void _set(ExportSettings s) {
    setState(() {
      _settings = s;
      _plan = null;
    });
    _replan();
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    final t = context.tap;
    Widget label(String s) => Padding(
          padding: const EdgeInsets.only(bottom: 8, top: 16),
          child: Text(s, style: context.type.labelMedium?.copyWith(color: t.textMuted)),
        );
    return FloatingSheet(
      title: tr('export.title', 'Export'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          label(tr('export.resolution', 'Resolution')),
          TapSegmented<ExportQuality>(
            values: const [ExportQuality.hd, ExportQuality.medium, ExportQuality.good, ExportQuality.high, ExportQuality.source],
            selected: _settings.quality,
            label: (q) => q == ExportQuality.source ? tr('export.original', 'Original') : exportQualityLabels[q]!,
            dense: true,
            onChanged: (q) => _set(_settings.copyWith(quality: q)),
          ),
          label(tr('export.frameRate', 'Frame rate')),
          TapSegmented<int>(
            values: mp4FrameRates,
            selected: _settings.frameRate,
            label: (f) => '$f fps',
            dense: true,
            onChanged: (f) => _set(_settings.copyWith(frameRate: f)),
          ),
          label(tr('export.quality', 'Quality')),
          TapSegmented<EncodingMode>(
            values: EncodingMode.values,
            selected: _settings.encodingMode,
            label: (m) => switch (m) {
              EncodingMode.fast => tr('export.smaller', 'Smaller'),
              EncodingMode.balanced => tr('export.balanced', 'Balanced'),
              EncodingMode.quality => tr('export.best', 'Best'),
            },
            dense: true,
            onChanged: (m) => _set(_settings.copyWith(encodingMode: m)),
          ),
          const SizedBox(height: 16),
          AnimatedSwitcher(
            duration: Motion.fast,
            child: plan == null
                ? const Align(alignment: Alignment.centerLeft, child: Skeleton(key: ValueKey('plan'), width: 180, height: 14, radius: 4))
                : Text(
                    plan.supported
                        ? '${plan.width} × ${plan.height}  ·  ${(mp4Bitrate(plan.width, plan.height, _settings) / 1e6).toStringAsFixed(1)} Mbps'
                        : tr('export.unsupported', '{w} × {h} at {fps} fps is more than this phone can encode. Pick a lower resolution or frame rate.',
                            {'w': plan.width, 'h': plan.height, 'fps': _settings.frameRate}),
                    key: ValueKey('${plan.width}x${plan.height}${plan.supported}'),
                    style: context.type.bodySmall?.copyWith(color: plan.supported ? t.textMuted : t.danger),
                  ),
          ),
          const SizedBox(height: 6),
          Text(tr('export.background', 'Exports keep going in the background. Progress shows in your notifications.'),
              style: context.type.bodySmall?.copyWith(color: t.faint)),
          const SizedBox(height: 18),
          AccentButton(
            expand: true,
            icon: LucideIcons600.arrowUpFromLine,
            label: tr('export.go', 'Export'),
            onTap: plan != null && plan.supported ? () => Navigator.pop(context, _settings) : null,
          ),
        ]),
      ),
    );
  }
}

/// Shown when a background export finishes: Open, Share, Done (or the error).
class ExportResultSheet extends ConsumerWidget {
  const ExportResultSheet({super.key});

  static Future<void> show(BuildContext context) =>
      FloatingSheet.show(context, builder: (_) => const ExportResultSheet());

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(exportProvider);
    final t = context.tap;
    final failed = status.phase == ExportPhase.failed;
    return FloatingSheet(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 8, 22, 22),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.6, end: 1),
            duration: Motion.slow,
            curve: Motion.spring,
            builder: (_, s, child) => Transform.scale(scale: s, child: child),
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(color: failed ? t.raised : t.accent, shape: BoxShape.circle),
              child: Icon(failed ? LucideIcons600.circleAlert : LucideIcons600.check, size: 30, color: failed ? t.danger : t.onAccent),
            ),
          ),
          const SizedBox(height: 14),
          Text(failed ? tr('export.failed', 'Export failed') : tr('export.saved', 'Saved to your gallery'),
              style: context.type.titleLarge, textAlign: TextAlign.center),
          const SizedBox(height: 4),
          Text(
            failed ? (status.error ?? '') : tr('export.savedWhere', 'Movies › Tapcast'),
            style: context.type.bodySmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          if (!failed)
            Row(children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => NativeBridge.instance.openVideo(status.uri?.isNotEmpty == true ? status.uri! : status.path!),
                  icon: const Icon(LucideIcons600.circlePlay, size: 18),
                  label: Text(tr('export.open', 'Open')),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: status.path == null ? null : () => SharePlus.instance.share(ShareParams(files: [XFile(status.path!)])),
                  icon: const Icon(LucideIcons600.share2, size: 18),
                  label: Text(tr('export.share', 'Share')),
                ),
              ),
            ]),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () {
                ref.read(exportProvider.notifier).dismiss();
                Navigator.pop(context);
              },
              child: Text(failed ? tr('common.close', 'Close') : tr('common.done', 'Done')),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Asks for a Play rating at a good moment: after the 2nd successful export,
/// at most twice, three weeks apart, and only for copies installed from Play.
/// The question is neutral (no "do you like it?" gate) per Play's guidance.
Future<void> maybeAskForRating(BuildContext context) async {
  final s = AppSettings.instance;
  const gap = Duration(days: 21);
  final since = DateTime.now().millisecondsSinceEpoch - s.lastRatePromptMs;
  if (s.exportsDone < 2 || s.ratePrompts >= 2 || since < gap.inMilliseconds) return;
  if (!await NativeBridge.instance.installedFromPlay() || !context.mounted) return;
  await s.update((s) {
    s.ratePrompts += 1;
    s.lastRatePromptMs = DateTime.now().millisecondsSinceEpoch;
  });
  if (!context.mounted) return;
  final rate = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(LucideIcons600.star, color: context.tap.accent),
      title: Text(tr('rate.title', 'Rate Tapcast')),
      content: Text(tr('rate.body',
          'Tapcast is free, with no ads. A rating on Google Play is the best way to help other people find it.')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('common.notNow', 'Not now'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('rate.action', 'Rate on Google Play'))),
      ],
    ),
  );
  if (rate == true) {
    await s.update((s) => s.ratePrompts = 99); // never ask again
    await NativeBridge.instance.openStoreListing();
  }
}
