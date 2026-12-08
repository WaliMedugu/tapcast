import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons_600.dart';

import '../data/library.dart';
import '../l10n/strings.dart';
import '../state/providers.dart';
import 'home_screen.dart';
import 'theme/app_theme.dart';

/// Recently deleted projects, kept for 30 days. Select to restore or delete for good.
class TrashScreen extends ConsumerStatefulWidget {
  const TrashScreen({super.key});

  @override
  ConsumerState<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends ConsumerState<TrashScreen> {
  final _selected = <String>{};

  Future<void> _deleteForever(List<LibraryItem> items) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('trash.deleteTitle', 'Delete {n} for good?', {'n': items.length})),
        content: Text(tr('trash.deleteBody', "These recordings and their edits can't be recovered. Videos saved to your gallery stay.")),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('common.cancel', 'Cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.tap.danger, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('common.delete', 'Delete')),
          ),
        ],
      ),
    );
    if (ok != true) return;
    Haptics.heavy();
    setState(_selected.clear);
    await ref.read(trashProvider.notifier).deleteForever(items);
  }

  Future<void> _restore(List<LibraryItem> items) async {
    Haptics.confirm();
    setState(_selected.clear);
    await ref.read(trashProvider.notifier).restore(items);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(tr('trash.restored', 'Restored {n} to Projects', {'n': items.length}))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tap;
    final trash = ref.watch(trashProvider);
    final items = trash.value ?? const <LibraryItem>[];
    final selecting = _selected.isNotEmpty;
    final chosen = items.where((i) => _selected.contains(i.id)).toList();

    return PopScope(
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(_selected.clear);
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            onPressed: () => selecting ? setState(_selected.clear) : Navigator.pop(context),
            icon: Icon(selecting ? LucideIcons600.x : LucideIcons600.arrowLeft),
          ),
          title: Text(selecting ? tr('home.selected', '{n} selected', {'n': _selected.length}) : tr('trash.title', 'Trash')),
          actions: [
            if (!selecting && items.isNotEmpty)
              TextButton(
                onPressed: () => setState(() => _selected.addAll(items.map((i) => i.id))),
                child: Text(tr('trash.select', 'Select all')),
              ),
            const SizedBox(width: 8),
          ],
        ),
        bottomNavigationBar: AnimatedSize(
          duration: Motion.medium,
          curve: Motion.emphasized,
          child: selecting
              ? SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Row(children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _restore(chosen),
                          icon: const Icon(LucideIcons600.undo2, size: 18),
                          label: Text(tr('trash.restore', 'Restore')),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(backgroundColor: t.danger, foregroundColor: Colors.white),
                          onPressed: () => _deleteForever(chosen),
                          icon: const Icon(LucideIcons600.trash2, size: 18),
                          label: Text(tr('trash.deleteForever', 'Delete')),
                        ),
                      ),
                    ]),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        body: CustomScrollView(slivers: [
          SliverToBoxAdapter(
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: t.raised, borderRadius: BorderRadius.circular(Shape.lg)),
              child: Row(children: [
                Icon(LucideIcons600.info, size: 18, color: t.textMuted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    tr('trash.info', 'Projects stay here for {n} days, then they are deleted for good.', {'n': Library.trashDays}),
                    style: context.type.bodySmall,
                  ),
                ),
              ]),
            ),
          ),
          if (trash.isLoading && !trash.hasValue)
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverGrid(gridDelegate: projectGrid, delegate: SliverChildBuilderDelegate((_, _) => const TileSkeleton(), childCount: 6)),
            )
          else if (items.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.all(40),
                child: Column(children: [
                  Icon(LucideIcons600.trash2, size: 30, color: t.faint),
                  const SizedBox(height: 10),
                  Text(tr('trash.empty', 'Nothing in the trash.'), style: context.type.bodyMedium?.copyWith(color: t.textMuted)),
                ]),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 40),
              sliver: SliverGrid(
                gridDelegate: projectGrid,
                delegate: SliverChildBuilderDelegate(
                  (context, i) {
                    final item = items[i];
                    return ProjectTile(
                      key: ValueKey(item.id),
                      item: item,
                      selected: _selected.contains(item.id),
                      caption: tr('trash.daysLeft', '{n} days left', {'n': item.daysLeft}),
                      onTap: () {
                        Haptics.tap();
                        setState(() => _selected.contains(item.id) ? _selected.remove(item.id) : _selected.add(item.id));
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
    );
  }
}
