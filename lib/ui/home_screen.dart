import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons_600.dart';

import '../data/library.dart';
import '../l10n/strings.dart';
import '../platform/native_bridge.dart';
import '../state/providers.dart';
import 'editor/editor_screen.dart';
import 'settings_screen.dart';
import 'theme/app_theme.dart';
import 'trash_screen.dart';
import 'widgets/skeleton.dart';
import 'widgets/tap_widgets.dart';

/// Home, laid out like Edits' Projects screen: a "Projects ▾" switcher (with
/// Trash), search and sort, a three-column grid and a round "+" button.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> with WidgetsBindingObserver {
  final _selected = <String>{};
  final _search = TextEditingController();
  bool _searching = false;
  bool _importing = false;
  StreamSubscription<String>? _messages;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _messages = ref.read(recorderProvider.notifier).messages.listen(_snack);
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _messages?.cancel();
    _search.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(libraryProvider.notifier).refresh();
      ref.read(recorderProvider.notifier).sync();
      ref.invalidate(tapTrackingProvider);
      _openFinished();
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openFinished() async {
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    final path = ref.read(recorderProvider.notifier).takeFinished();
    if (path == null) return;
    await ref.read(libraryProvider.notifier).refresh();
    final items = ref.read(libraryProvider).value ?? const [];
    final item = items.where((i) => i.videoPath == path).firstOrNull;
    if (item != null && mounted) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      _openEditor(item);
    }
  }

  Future<void> _import() async {
    final picked = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (picked == null) return;
    setState(() => _importing = true);
    try {
      final item = await ref.read(libraryProvider.notifier).import(picked.path);
      if (mounted) _openEditor(item);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _openEditor(LibraryItem item) async {
    await Navigator.of(context).push(PageRouteBuilder(
      transitionDuration: Motion.slow,
      reverseTransitionDuration: Motion.medium,
      pageBuilder: (_, _, _) => EditorScreen(item: item),
      transitionsBuilder: (_, a, _, child) {
        final curved = CurvedAnimation(parent: a, curve: Motion.emphasized);
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(position: Tween(begin: const Offset(0, 0.03), end: Offset.zero).animate(curved), child: child),
        );
      },
    ));
    ref.read(libraryProvider.notifier).refresh();
  }

  Future<void> _trashSelected(List<LibraryItem> items) async {
    final doomed = items.where((i) => _selected.contains(i.id)).toList();
    setState(_selected.clear);
    Haptics.heavy();
    await ref.read(libraryProvider.notifier).trash(doomed);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(tr('home.movedToTrash', 'Moved {n} to Trash', {'n': doomed.length})),
      action: SnackBarAction(
        label: tr('common.undo', 'Undo'),
        textColor: context.tap.accent,
        onPressed: () => ref.read(trashProvider.notifier).restore(doomed),
      ),
    ));
  }

  void _openSwitcher(BuildContext anchor) {
    final box = anchor.findRenderObject() as RenderBox;
    final origin = box.localToGlobal(Offset(0, box.size.height + 6));
    final trashCount = ref.read(trashProvider).value?.length ?? 0;
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: const Color(0x14000000),
      transitionDuration: Motion.medium,
      pageBuilder: (dialogContext, _, _) => Stack(children: [
        Positioned(
          left: origin.dx,
          top: origin.dy,
          child: Material(
            type: MaterialType.transparency,
            child: GlassCard(
              padding: const EdgeInsets.all(6),
              child: SizedBox(
                width: 220,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  _MenuRow(
                    icon: LucideIcons600.layoutGrid,
                    label: tr('home.projectsTitle', 'Projects'),
                    selected: true,
                    onTap: () => Navigator.pop(dialogContext),
                  ),
                  _MenuRow(
                    icon: LucideIcons600.trash2,
                    label: tr('trash.title', 'Trash'),
                    trailing: trashCount > 0 ? '$trashCount' : null,
                    onTap: () {
                      Navigator.pop(dialogContext);
                      Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TrashScreen()));
                    },
                  ),
                ]),
              ),
            ),
          ),
        ),
      ]),
      transitionBuilder: (context, a, _, child) {
        final curved = CurvedAnimation(parent: a, curve: Motion.emphasized);
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(curved), alignment: Alignment.topLeft, child: child),
        );
      },
    );
  }

  Future<void> _pickSort() async {
    final s = ref.read(settingsProvider);
    final picked = await FloatingSheet.show<LibrarySort>(
      context,
      builder: (context) => FloatingSheet(
        title: tr('sort.title', 'Sort by'),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
          children: [
            for (final (sort, label, icon) in [
              (LibrarySort.newest, tr('sort.newest', 'Newest first'), LucideIcons600.arrowDownWideNarrow),
              (LibrarySort.oldest, tr('sort.oldest', 'Oldest first'), LucideIcons600.arrowUpNarrowWide),
              (LibrarySort.largest, tr('sort.largest', 'Largest first'), LucideIcons600.hardDrive),
              (LibrarySort.smallest, tr('sort.smallest', 'Smallest first'), LucideIcons600.feather),
              (LibrarySort.name, tr('sort.name', 'Name'), LucideIcons600.caseSensitive),
            ])
              _MenuRow(icon: icon, label: label, selected: s.librarySort == sort, onTap: () => Navigator.pop(context, sort)),
          ],
        ),
      ),
    );
    if (picked != null) await s.update((x) => x.librarySort = picked);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    final library = ref.watch(libraryProvider);
    final settings = ref.watch(settingsProvider);
    ref.watch(trashProvider);
    ref.listen(recorderProvider, (_, next) {
      if (next.finishedPath != null) _openFinished();
    });

    final query = _search.text.trim().toLowerCase();
    var items = Library.sorted(library.value ?? const <LibraryItem>[], settings.librarySort);
    if (query.isNotEmpty) {
      items = items.where((i) => (i.name.isEmpty ? tr('editor.untitled', 'Untitled') : i.name).toLowerCase().contains(query)).toList();
    }
    final selecting = _selected.isNotEmpty;

    return PopScope(
      canPop: !selecting && !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        setState(() {
          _selected.clear();
          _searching = false;
          _search.clear();
        });
      },
      child: Scaffold(
        floatingActionButton: selecting
            ? null
            : Pressable(
                onTap: _importing ? null : _import,
                scale: 0.92,
                child: Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: t.pill,
                    shape: BoxShape.circle,
                    boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 16, offset: Offset(0, 6))],
                  ),
                  child: _importing
                      ? Padding(padding: const EdgeInsets.all(18), child: CircularProgressIndicator(strokeWidth: 2.4, color: t.onPill))
                      : Icon(LucideIcons600.plus, color: t.onPill, size: 28),
                ),
              ),
        body: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: () => ref.read(libraryProvider.notifier).refresh(),
            color: t.accent,
            backgroundColor: t.surface,
            child: CustomScrollView(slivers: [
              SliverToBoxAdapter(child: _header(items)),
              if (!selecting && !_searching) const SliverToBoxAdapter(child: _StudioCard()),
              if (!selecting && !_searching) SliverToBoxAdapter(child: _SetupBanner()),
              const SliverToBoxAdapter(child: SizedBox(height: 18)),
              if (library.isLoading && !library.hasValue)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverGrid(gridDelegate: projectGrid, delegate: SliverChildBuilderDelegate((_, _) => const TileSkeleton(), childCount: 9)),
                )
              else if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(40, 24, 40, 80),
                    child: Column(children: [
                      Icon(query.isEmpty ? LucideIcons600.clapperboard : LucideIcons600.searchX, size: 30, color: t.faint),
                      const SizedBox(height: 10),
                      Text(
                        query.isEmpty ? tr('home.empty', 'Your recordings will show up here.') : tr('home.noResults', 'No projects match.'),
                        textAlign: TextAlign.center,
                        style: context.type.bodyMedium?.copyWith(color: t.textMuted),
                      ),
                    ]),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 120),
                  sliver: SliverGrid(
                    gridDelegate: projectGrid,
                    delegate: SliverChildBuilderDelegate(
                      (context, i) {
                        final item = items[i];
                        return ProjectTile(
                          key: ValueKey(item.id),
                          item: item,
                          selected: _selected.contains(item.id),
                          onTap: () {
                            if (selecting) {
                              Haptics.tap();
                              setState(() => _selected.contains(item.id) ? _selected.remove(item.id) : _selected.add(item.id));
                            } else {
                              _openEditor(item);
                            }
                          },
                          onLongPress: () => setState(() => _selected.add(item.id)),
                        );
                      },
                      childCount: items.length,
                    ),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _header(List<LibraryItem> items) {
    final t = context.tap;
    final selecting = _selected.isNotEmpty;
    return SizedBox(
      height: 64,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
        child: AnimatedSwitcher(
          duration: Motion.medium,
          switchInCurve: Motion.emphasized,
          child: selecting
              ? Row(key: const ValueKey('select'), children: [
                  IconButton(onPressed: () => setState(_selected.clear), icon: const Icon(LucideIcons600.x)),
                  Expanded(child: Text(tr('home.selected', '{n} selected', {'n': _selected.length}), style: context.type.titleLarge)),
                  TextButton.icon(
                    onPressed: () => _trashSelected(items),
                    icon: Icon(LucideIcons600.trash2, size: 18, color: t.danger),
                    label: Text(tr('home.moveToTrash', 'Trash'), style: TextStyle(color: t.danger)),
                  ),
                ])
              : _searching
                  ? Row(key: const ValueKey('search'), children: [
                      Expanded(
                        child: TextField(
                          controller: _search,
                          autofocus: true,
                          textInputAction: TextInputAction.search,
                          decoration: InputDecoration(
                            hintText: tr('home.searchHint', 'Search projects'),
                            prefixIcon: const Icon(LucideIcons600.search, size: 20),
                            filled: true,
                            fillColor: t.raised,
                            isDense: true,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(Shape.md), borderSide: BorderSide.none),
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () => setState(() {
                          _searching = false;
                          _search.clear();
                        }),
                        child: Text(tr('common.cancel', 'Cancel')),
                      ),
                    ])
                  : Row(key: const ValueKey('title'), children: [
                      Builder(
                        builder: (anchor) => Pressable(
                          onTap: () => _openSwitcher(anchor),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Text(tr('home.projectsTitle', 'Projects'), style: context.type.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
                              const SizedBox(width: 2),
                              Icon(LucideIcons600.chevronDown, size: 20, color: t.text),
                            ]),
                          ),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: tr('home.search', 'Search'),
                        onPressed: () => setState(() => _searching = true),
                        icon: const Icon(LucideIcons600.search),
                      ),
                      IconButton(tooltip: tr('sort.title', 'Sort by'), onPressed: _pickSort, icon: const Icon(LucideIcons600.arrowDownUp)),
                      IconButton(
                        tooltip: tr('settings.title', 'Settings'),
                        onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
                        icon: const Icon(LucideIcons600.settings),
                      ),
                    ]),
        ),
      ),
    );
  }
}

const projectGrid = SliverGridDelegateWithFixedCrossAxisCount(
  crossAxisCount: 3,
  mainAxisSpacing: 16,
  crossAxisSpacing: 10,
  childAspectRatio: 0.5,
);

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label, required this.onTap, this.selected = false, this.trailing});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool selected;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return Pressable(
      onTap: onTap,
      scale: 0.98,
      child: AnimatedContainer(
        duration: Motion.fast,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(color: selected ? t.raised : Colors.transparent, borderRadius: BorderRadius.circular(Shape.md)),
        child: Row(children: [
          Icon(icon, size: 20, color: t.text),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: context.type.bodyLarge?.copyWith(fontWeight: FontWeight.w600))),
          if (trailing != null) Text(trailing!, style: context.type.labelMedium?.copyWith(color: t.textMuted)),
          if (selected) Icon(LucideIcons600.check, size: 18, color: t.accent),
        ]),
      ),
    );
  }
}

// ------------------------------------------------------------ studio card

/// The recording widget: a camera-style shutter, a one-line summary, and
/// option pills that open small menus. While recording it becomes a live
/// timer with pause and stop.
class _StudioCard extends ConsumerWidget {
  const _StudioCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tap;
    final status = ref.watch(recorderProvider);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(Shape.xl + 4),
        border: Border.all(color: t.outline),
        boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 18, offset: Offset(0, 6))],
      ),
      clipBehavior: Clip.antiAlias,
      child: AnimatedSize(
        duration: Motion.medium,
        curve: Motion.emphasized,
        alignment: Alignment.topCenter,
        child: AnimatedSwitcher(
          duration: Motion.medium,
          switchInCurve: Motion.emphasized,
          child: status.busy ? _LiveRecording(key: const ValueKey('live'), status: status) : const _ReadyToRecord(key: ValueKey('ready')),
        ),
      ),
    );
  }
}

class _ReadyToRecord extends ConsumerWidget {
  const _ReadyToRecord({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.tap;
    final s = ref.watch(settingsProvider);
    String quality(int edge) => switch (edge) { 1280 => '720p', 2560 => '1440p', _ => '1080p' };
    final summary = [
      quality(s.maxEdge),
      '${s.fps} fps',
      s.mic ? tr('record.withMic', 'Mic on') : tr('record.noMic', 'No mic'),
      if (s.webcam) tr('record.withCamera', 'Camera on'),
    ].join('  ·  ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('record.prompt', 'Screen recording'), style: context.type.titleLarge),
              const SizedBox(height: 4),
              Text(summary, style: context.type.bodySmall?.copyWith(fontWeight: FontWeight.w500)),
            ]),
          ),
          const SizedBox(width: 12),
          _Shutter(recording: false, onTap: () => ref.read(recorderProvider.notifier).start()),
        ]),
        const SizedBox(height: 16),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(children: [
            _TogglePill(
              icon: s.mic ? LucideIcons600.mic : LucideIcons600.micOff,
              label: tr('record.mic', 'Mic'),
              on: s.mic,
              onTap: () => s.update((x) => x.mic = !x.mic),
            ),
            _TogglePill(
              icon: s.webcam ? LucideIcons600.video : LucideIcons600.videoOff,
              label: tr('record.camera', 'Camera'),
              on: s.webcam,
              onTap: () => s.update((x) => x.webcam = !x.webcam),
            ),
            _MenuPill<int>(
              icon: LucideIcons600.monitorSmartphone,
              value: s.maxEdge,
              options: const [1280, 1920, 2560],
              label: quality,
              onSelected: (v) => s.update((x) => x.maxEdge = v),
            ),
            _MenuPill<int>(
              icon: LucideIcons600.gauge,
              value: s.fps,
              options: const [30, 60],
              label: (v) => '$v fps',
              onSelected: (v) => s.update((x) => x.fps = v),
            ),
            _MenuPill<int>(
              icon: LucideIcons600.timer,
              value: s.countdown,
              options: const [0, 3, 5, 10],
              label: (v) => v == 0 ? tr('record.noTimer', 'No timer') : '${v}s',
              onSelected: (v) => s.update((x) => x.countdown = v),
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            tr('record.hint', 'Tap the button, then open the app you want to show. Stop from the notification to come straight back.'),
            style: context.type.bodySmall?.copyWith(color: t.faint),
          ),
        ),
      ]),
    );
  }
}

/// Camera-style shutter: a ring around a red disc that becomes a rounded square while recording.
class _Shutter extends StatefulWidget {
  const _Shutter({required this.recording, required this.onTap});
  final bool recording;
  final VoidCallback onTap;

  @override
  State<_Shutter> createState() => _ShutterState();
}

class _ShutterState extends State<_Shutter> {
  static const double _size = 68;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    final inner = widget.recording ? _size * 0.36 : _size * 0.72;
    return Semantics(
      button: true,
      label: widget.recording ? tr('record.stop', 'Stop') : tr('record.button', 'Start recording'),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) {
          setState(() => _down = false);
          Haptics.heavy();
          widget.onTap();
        },
        child: Container(
          width: _size,
          height: _size,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: t.accent, width: 3.5)),
          alignment: Alignment.center,
          child: AnimatedContainer(
            duration: Motion.medium,
            curve: Motion.emphasized,
            width: _down ? inner * 0.88 : inner,
            height: _down ? inner * 0.88 : inner,
            decoration: BoxDecoration(
              color: t.accent,
              borderRadius: BorderRadius.circular(widget.recording ? 8 : inner),
            ),
          ),
        ),
      ),
    );
  }
}

class _TogglePill extends StatelessWidget {
  const _TogglePill({required this.icon, required this.label, required this.on, required this.onTap});
  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Pressable(
        onTap: onTap,
        scale: 0.95,
        child: AnimatedContainer(
          duration: Motion.fast,
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: on ? t.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(19),
            border: Border.all(color: on ? Colors.transparent : t.outline),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 17, color: on ? t.accent : t.textMuted),
            const SizedBox(width: 6),
            Text(label, style: context.type.labelLarge?.copyWith(color: on ? t.accent : t.textMuted)),
          ]),
        ),
      ),
    );
  }
}

/// Pill showing the current value; tapping opens a small anchored menu.
class _MenuPill<T> extends StatelessWidget {
  const _MenuPill({required this.icon, required this.value, required this.options, required this.label, required this.onSelected});
  final IconData icon;
  final T value;
  final List<T> options;
  final String Function(T) label;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: MenuAnchor(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(t.sheet),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(8),
          shape: WidgetStatePropertyAll(RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Shape.lg),
            side: BorderSide(color: t.outline),
          )),
          padding: const WidgetStatePropertyAll(EdgeInsets.all(6)),
        ),
        menuChildren: [
          for (final option in options)
            MenuItemButton(
              onPressed: () {
                Haptics.tap();
                onSelected(option);
              },
              style: ButtonStyle(
                shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(Shape.md))),
                minimumSize: const WidgetStatePropertyAll(Size(150, 44)),
              ),
              trailingIcon: option == value ? Icon(LucideIcons600.check, size: 18, color: t.accent) : null,
              child: Text(label(option), style: context.type.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
            ),
        ],
        builder: (context, controller, _) => Pressable(
          onTap: () => controller.isOpen ? controller.close() : controller.open(),
          scale: 0.95,
          child: Container(
            height: 38,
            padding: const EdgeInsets.only(left: 12, right: 8),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(19), border: Border.all(color: t.outline)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 17, color: t.text),
              const SizedBox(width: 6),
              Text(label(value), style: context.type.labelLarge),
              const SizedBox(width: 2),
              Icon(LucideIcons600.chevronDown, size: 15, color: t.textMuted),
            ]),
          ),
        ),
      ),
    );
  }
}

class _LiveRecording extends ConsumerStatefulWidget {
  const _LiveRecording({super.key, required this.status});
  final RecorderStatus status;

  @override
  ConsumerState<_LiveRecording> createState() => _LiveRecordingState();
}

class _LiveRecordingState extends ConsumerState<_LiveRecording> with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  int _shown = -1;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker((_) {
      final seconds = widget.status.elapsed.inSeconds;
      if (seconds != _shown) setState(() => _shown = seconds);
    })
      ..start();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    final status = widget.status;
    final paused = status.state == RecorderState.paused;
    final countdown = status.state == RecorderState.countdown;
    final recorder = ref.read(recorderProvider.notifier);
    final e = status.elapsed;
    final time = '${e.inMinutes.toString().padLeft(2, '0')}:${(e.inSeconds % 60).toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              _PulsingDot(color: paused ? t.faint : t.accent, pulsing: !paused && !countdown),
              const SizedBox(width: 8),
              Text(
                countdown
                    ? tr('record.starting', 'Starting…')
                    : paused
                        ? tr('record.paused', 'Paused')
                        : tr('record.recording', 'Recording'),
                style: context.type.labelLarge?.copyWith(color: paused ? t.textMuted : t.accent),
              ),
            ]),
            const SizedBox(height: 4),
            Text(countdown ? '--:--' : time,
                style: context.type.displaySmall?.copyWith(fontWeight: FontWeight.w800, fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
        ),
        if (!countdown)
          Pressable(
            onTap: paused ? recorder.resume : recorder.pause,
            scale: 0.9,
            child: Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: t.raised, shape: BoxShape.circle),
              child: Icon(paused ? LucideIcons600.play : LucideIcons600.pause, color: t.text),
            ),
          ),
        const SizedBox(width: 12),
        _Shutter(recording: true, onTap: recorder.stop),
      ]),
    );
  }
}

class _SetupBanner extends ConsumerWidget {
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(tapTrackingProvider).value ?? true;
    final t = context.tap;
    return AnimatedSize(
      duration: Motion.medium,
      curve: Motion.emphasized,
      child: on
          ? const SizedBox(width: double.infinity)
          : Pressable(
              onTap: () => explainTapTracking(context),
              child: Container(
                margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: t.accentSoft, borderRadius: BorderRadius.circular(Shape.lg)),
                child: Row(children: [
                  Icon(LucideIcons600.mousePointerClick, color: t.accent, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(tr('setup.taps', 'Turn on tap tracking'), style: context.type.titleSmall),
                      const SizedBox(height: 2),
                      Text(tr('setup.tapsBody', 'Lets auto-zoom and tap effects follow your touches.'), style: context.type.bodySmall),
                    ]),
                  ),
                  Icon(LucideIcons600.chevronRight, color: t.textMuted, size: 18),
                ]),
              ),
            ),
    );
  }
}

Future<void> explainTapTracking(BuildContext context) async {
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      icon: Icon(LucideIcons600.mousePointerClick, color: context.tap.accent),
      title: Text(tr('taps.title', 'Turn on tap tracking')),
      // Prominent disclosure shown before the user is sent to Accessibility settings.
      content: SingleChildScrollView(
        child: Text(tr(
          'taps.disclosure',
          'Tapcast uses Android\'s Accessibility service for one feature: auto-zoom.\n\nWhat it reads: where on the screen you tap, only while a Tapcast recording is running. It doesn\'t read or store any text, passwords or content from other apps.\n\nHow it\'s used: tap positions are saved next to that recording on this phone so the editor can zoom in on them. They are never sent or shared. Tapcast has no internet access.\n\nIf you agree, Android\'s Accessibility settings open. Switch on "Tapcast tap tracking" there. You can turn it off at any time.',
        )),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('common.notNow', 'Not now'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('taps.agree', 'I agree'))),
      ],
    ),
  );
  if (go == true) await NativeBridge.instance.openAccessibilitySettings();
}

class _PulsingDot extends StatefulWidget {
  const _PulsingDot({required this.color, required this.pulsing});
  final Color color;
  final bool pulsing;

  @override
  State<_PulsingDot> createState() => _PulsingDotState();
}

class _PulsingDotState extends State<_PulsingDot> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: widget.pulsing
            ? Tween(begin: 0.35, end: 1.0).animate(CurvedAnimation(parent: _a, curve: Motion.standard))
            : const AlwaysStoppedAnimation(1),
        child: Container(width: 10, height: 10, decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle)),
      );
}

class TileSkeleton extends StatelessWidget {
  const TileSkeleton({super.key});

  @override
  Widget build(BuildContext context) => const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Skeleton(radius: Shape.md)),
        SizedBox(height: 8),
        Skeleton(width: 64, height: 10, radius: 4),
      ]);
}

/// Edits-style project tile: 9:16 thumbnail, name (if any), "age · size".
class ProjectTile extends StatelessWidget {
  const ProjectTile({super.key, required this.item, required this.selected, required this.onTap, required this.onLongPress, this.caption});
  final LibraryItem item;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// Replaces "age · size" (the trash shows days left).
  final String? caption;

  static String ago(DateTime d) {
    final diff = DateTime.now().difference(d);
    if (diff.inMinutes < 1) return tr('time.now', 'Now');
    if (diff.inHours < 1) return tr('time.minutes', '{n}m', {'n': diff.inMinutes});
    if (diff.inDays < 1) return tr('time.hours', '{n}h', {'n': diff.inHours});
    if (diff.inDays < 7) return tr('time.days', '{n}d', {'n': diff.inDays});
    return tr('time.weeks', '{n}w', {'n': diff.inDays ~/ 7});
  }

  static String size(int bytes) =>
      bytes > 1 << 30 ? '${(bytes / (1 << 30)).toStringAsFixed(1)} GB' : '${(bytes / (1 << 20)).round()} MB';

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    return Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      scale: 0.96,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: AnimatedContainer(
            duration: Motion.fast,
            padding: EdgeInsets.all(selected ? 3 : 0),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Shape.md + 2),
              border: Border.all(color: selected ? t.accent : Colors.transparent, width: 2),
            ),
            child: Stack(fit: StackFit.expand, children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(selected ? Shape.sm : Shape.md),
                child: item.hasThumbnail
                    ? Image.file(
                        File(item.thumbnailPath),
                        fit: BoxFit.cover,
                        cacheWidth: 300,
                        frameBuilder: (context, child, frame, sync) => AnimatedOpacity(
                          opacity: sync || frame != null ? 1 : 0,
                          duration: Motion.medium,
                          child: child,
                        ),
                      )
                    : ColoredBox(color: t.raised, child: Icon(LucideIcons600.film, color: t.faint)),
              ),
              if (selected)
                Align(
                  alignment: Alignment.topRight,
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: CircleAvatar(radius: 11, backgroundColor: t.accent, child: Icon(LucideIcons600.check, size: 14, color: t.onAccent)),
                  ),
                ),
            ]),
          ),
        ),
        const SizedBox(height: 6),
        if (item.name.isNotEmpty) Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.type.labelLarge),
        Text(
          caption ?? '${ago(item.created)} · ${size(item.sizeBytes)}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.type.bodySmall,
        ),
      ]),
    );
  }
}
