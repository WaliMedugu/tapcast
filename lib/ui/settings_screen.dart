import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons_600.dart';

import '../core/model/device_frame.dart';
import '../core/motion/motion_presets.dart';
import '../l10n/strings.dart';
import '../platform/native_bridge.dart';
import '../settings/app_settings.dart';
import 'brand/logo.dart';
import 'home_screen.dart';
import 'theme/app_theme.dart';
import 'widgets/tap_widgets.dart';

/// Public privacy policy (also linked from the Play Store listing).
const privacyPolicyUrl = 'https://walimedugu.github.io/tapcast/privacy.html';

/// App settings.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> with WidgetsBindingObserver {
  final s = AppSettings.instance;
  bool _tapTracking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    s.addListener(_rebuild);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    s.removeListener(_rebuild);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refresh();
  }

  void _rebuild() => setState(() {});

  Future<void> _refresh() async {
    final tracking = await NativeBridge.instance.isTapTrackingEnabled();
    if (mounted) setState(() => _tapTracking = tracking);
  }

  Future<String?> _pick(String title, List<(String, String)> options, String current) {
    return FloatingSheet.show<String>(
      context,
      builder: (context) => FloatingSheet(
        title: title,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
          children: [
            for (final (value, label) in options)
              _OptionRow(label: label, selected: value == current, onTap: () => Navigator.pop(context, value)),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    Widget heading(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
          child: Text(text, style: context.type.labelMedium?.copyWith(color: t.textMuted)),
        );
    Widget row({required IconData icon, required String title, String? value, VoidCallback? onTap, Widget? trailing}) =>
        Pressable(
          scale: 1,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(children: [
              Icon(icon, size: 20, color: t.textMuted),
              const SizedBox(width: 14),
              Expanded(child: Text(title, style: context.type.bodyLarge)),
              if (value != null) Text(value, style: context.type.bodyMedium?.copyWith(color: t.textMuted)),
              if (trailing != null) trailing else if (onTap != null) ...[
                const SizedBox(width: 6),
                Icon(LucideIcons600.chevronRight, size: 18, color: t.faint),
              ],
            ]),
          ),
        );

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(LucideIcons600.arrowLeft)),
        title: Text(tr('settings.title', 'Settings')),
      ),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 40), children: [
        heading(tr('settings.general', 'General')),
        GroupCard(padding: const EdgeInsets.fromLTRB(16, 14, 16, 4), children: [
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr('settings.appearance', 'Appearance'), style: context.type.bodyLarge),
            const SizedBox(height: 10),
            TapSegmented<ThemeMode>(
              values: const [ThemeMode.light, ThemeMode.dark, ThemeMode.system],
              selected: s.themeMode,
              icon: (m) => switch (m) {
                ThemeMode.light => LucideIcons600.sun,
                ThemeMode.dark => LucideIcons600.moon,
                ThemeMode.system => LucideIcons600.smartphone,
              },
              label: (m) => switch (m) {
                ThemeMode.light => tr('settings.light', 'Light'),
                ThemeMode.dark => tr('settings.dark', 'Dark'),
                ThemeMode.system => tr('settings.system', 'System'),
              },
              onChanged: (m) => s.update((x) => x.themeMode = m),
            ),
            const SizedBox(height: 14),
          ]),
          row(
            icon: LucideIcons600.languages,
            title: tr('settings.language', 'Language'),
            value: s.localeCode == null ? tr('settings.phoneLanguage', 'Phone language') : supportedLocales[s.localeCode] ?? s.localeCode!,
            onTap: () async {
              final picked = await _pick(
                tr('settings.language', 'Language'),
                [('', tr('settings.phoneLanguage', 'Phone language')), for (final e in supportedLocales.entries) (e.key, e.value)],
                s.localeCode ?? '',
              );
              if (picked != null) await s.update((x) => x.localeCode = picked.isEmpty ? null : picked);
            },
          ),
        ]),
        heading(tr('settings.recording', 'Recording')),
        GroupCard(children: [
          row(
            icon: LucideIcons600.mousePointerClick,
            title: tr('setup.tapsShort', 'Tap tracking'),
            value: _tapTracking ? tr('common.on', 'On') : tr('common.off', 'Off'),
            onTap: () => explainTapTracking(context),
          ),
        ]),
        heading(tr('settings.motion', 'Motion')),
        GroupCard(children: [
          TapSwitchRow(
            icon: LucideIcons600.sparkles,
            title: tr('settings.autoZooms', 'Automatically add zooms'),
            subtitle: tr('settings.autoZoomsHint', 'Place zooms on your taps when a new recording opens'),
            value: s.autoAddZooms,
            onChanged: (v) => s.update((x) => x.autoAddZooms = v),
          ),
          TapSwitchRow(
            icon: LucideIcons600.waypoints,
            title: tr('motion.connect', 'Connect zooms'),
            subtitle: tr('motion.connectHint', 'Pan straight to the next zoom instead of zooming out between them'),
            value: s.connectZooms,
            onChanged: (v) => s.update((x) => x.connectZooms = v),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(tr('motion.preset', 'Motion preset'), style: context.type.bodyLarge),
              const SizedBox(height: 10),
              TapSegmented<MotionPresetId>(
                values: MotionPresetId.values,
                selected: s.motionPreset,
                label: (p) => p == MotionPresetId.focused ? tr('motion.focused', 'Focused') : tr('motion.cinematic', 'Cinematic'),
                onChanged: (p) => s.update((x) => x.motionPreset = p),
              ),
            ]),
          ),
        ]),
        heading(tr('settings.newProjects', 'New projects')),
        GroupCard(children: [
          row(
            icon: LucideIcons600.smartphone,
            title: tr('settings.defaultFrame', 'Default phone frame'),
            value: deviceFrameById(s.defaultDeviceFrame)?.name ?? tr('frame.none', 'None'),
            onTap: () async {
              final picked = await _pick(
                tr('settings.defaultFrame', 'Default phone frame'),
                [('', tr('frame.none', 'None')), for (final d in deviceFrames) (d.id, d.name)],
                s.defaultDeviceFrame ?? '',
              );
              if (picked != null) await s.update((x) => x.defaultDeviceFrame = picked.isEmpty ? null : picked);
            },
          ),
        ]),
        const SizedBox(height: 36),
        Center(
          child: Column(children: [
            const TapcastLogo(size: 44),
            const SizedBox(height: 10),
            Text('Tapcast', style: context.type.titleLarge),
            const SizedBox(height: 2),
            Text(tr('settings.version', 'Version {v}', {'v': '1.0.1'}), style: context.type.bodySmall),
            const SizedBox(height: 6),
            TextButton(
              onPressed: () => showLicensePage(context: context, applicationName: 'Tapcast'),
              child: Text(tr('settings.licenses', 'Licences'), style: TextStyle(color: t.textMuted)),
            ),
            TextButton(
              onPressed: () => NativeBridge.instance.openUrl(privacyPolicyUrl),
              child: Text(tr('settings.privacy', 'Privacy policy'), style: TextStyle(color: t.textMuted)),
            ),
          ]),
        ),
      ]),
    );
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return Pressable(
      scale: 0.99,
      onTap: onTap,
      child: AnimatedContainer(
        duration: Motion.fast,
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: selected ? t.raised : Colors.transparent,
          borderRadius: BorderRadius.circular(Shape.md),
        ),
        child: Row(children: [
          Expanded(child: Text(label, style: context.type.bodyLarge)),
          if (selected) Icon(LucideIcons600.check, color: t.accent, size: 18),
        ]),
      ),
    );
  }
}
