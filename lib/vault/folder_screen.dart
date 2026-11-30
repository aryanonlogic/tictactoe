import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../design.dart';
import '../format.dart';
import '../ui.dart';
import 'actions.dart';
import 'busy_overlay.dart';
import 'models.dart';
import 'vault_flow.dart';
import 'vault_screen.dart';
import 'viewer.dart';
import 'widgets.dart';

/// Display title of a folder (the built-in "Pictures" folder is the "Photos" tile).
String folderTitle(VaultFolder? f) =>
    f == null ? 'Folder' : (f.id == kPicturesFolder ? 'Photos' : f.name);

class DaySection {
  DaySection(this.label, this.items);
  final String label;
  final List<VaultItem> items;
}

/// Groups newest-first items into Today / Yesterday / dated sections.
List<DaySection> groupByDay(List<VaultItem> items, {DateTime? now}) {
  final out = <DaySection>[];
  String? key;
  for (final it in items) {
    final d = DateTime.fromMillisecondsSinceEpoch(it.added);
    final k = '${d.year}-${d.month}-${d.day}';
    if (k != key) {
      key = k;
      out.add(DaySection(dayLabel(it.added, now: now), <VaultItem>[]));
    }
    out.last.items.add(it);
  }
  return out;
}

/// Gallery: large title, All / Photos / Videos, edge-to-edge grid with day headers, selection with drag-to-select.
class FolderScreen extends StatefulWidget {
  const FolderScreen({super.key, required this.folderId});
  final String folderId;

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  final Set<String> _sel = <String>{};
  bool _selecting = false;
  int _seg = 0;
  bool _dragValue = true;

  VaultFolder? get _folder => session.vault.folderById(widget.folderId);

  void _toggle(String id) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_sel.remove(id)) _sel.add(id);
    });
  }

  void _exitSelect() => setState(() {
        _selecting = false;
        _sel.clear();
      });

  void _open(List<VaultItem> list, int i) {
    Navigator.of(context).push(fadeRoute<void>(
        ViewerScreen(items: List<VaultItem>.of(list), index: i)));
  }

  Future<void> _run(Future<bool> Function(List<String> ids) f) async {
    final ok = await f(_sel.toList());
    if (ok && mounted) _exitSelect();
  }

  void _beginDrag(VaultItem it) {
    setState(() {
      if (_sel.contains(it.id)) {
        _dragValue = false;
        _sel.remove(it.id);
      } else {
        _dragValue = true;
        _sel.add(it.id);
      }
    });
  }

  void _drag(Offset global) {
    final r = HitTestResult();
    WidgetsBinding.instance.hitTestInView(r, global, View.of(context).viewId);
    for (final e in r.path) {
      final t = e.target;
      if (t is RenderMetaData &&
          t.metaData is String &&
          (t.metaData as String).startsWith('tile:')) {
        final id = (t.metaData as String).substring(5);
        final has = _sel.contains(id);
        if (has != _dragValue) {
          HapticFeedback.selectionClick();
          setState(() => _dragValue ? _sel.add(id) : _sel.remove(id));
        }
        return;
      }
    }
  }

  Future<void> _folderMenu() async {
    final f = _folder;
    if (f == null || isBuiltinFolder(f.id)) return;
    final a = await showGlassSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: Sp.x12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetTitle(f.name),
              SheetRow(
                  icon: Icons.edit_outlined,
                  label: 'Rename',
                  onTap: () => Navigator.pop(ctx, 'rename')),
              SheetRow(
                  icon: Icons.delete_outline,
                  label: 'Delete folder',
                  destructive: true,
                  onTap: () => Navigator.pop(ctx, 'delete')),
            ],
          ),
        ),
      ),
    );
    if (a == null || !mounted) return;
    if (a == 'rename') {
      await renameFolderFlow(context, f);
    } else if (await deleteFolderFlow(context, f) && mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _more() async {
    final a = await showGlassSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: Sp.x12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetTitle('${_sel.length} selected'),
              SheetRow(
                  icon: Icons.unarchive_outlined,
                  label: 'Restore to gallery',
                  onTap: () => Navigator.pop(ctx, 'restore')),
              SheetRow(
                  icon: Icons.delete_outline,
                  label: 'Delete',
                  destructive: true,
                  onTap: () => Navigator.pop(ctx, 'delete')),
            ],
          ),
        ),
      ),
    );
    if (a == null || !mounted) return;
    await _run((ids) => a == 'restore'
        ? restoreItemsFlow(context, ids)
        : deleteItemsFlow(context, ids));
  }

  List<VaultItem> _filtered() {
    final all = session.vault.itemsIn(widget.folderId);
    return switch (_seg) {
      1 => all.where((e) => e.kind == FileKind.image).toList(),
      2 => all.where((e) => e.kind == FileKind.video).toList(),
      _ => all,
    };
  }

  @override
  Widget build(BuildContext context) {
    final vault = session.vault;
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting) _exitSelect();
      },
      child: Scaffold(
        backgroundColor: kPaper,
        body: Stack(
          children: [
            SafeArea(
              bottom: false,
              child: ListenableBuilder(
                listenable: vault,
                builder: (context, _) {
                  final f = _folder;
                  final total = vault.itemsIn(widget.folderId);
                  final list = _filtered();
                  _sel.removeWhere((id) => vault.byId(id) == null);
                  return Column(
                    children: [
                      _topBar(f, total.length, list),
                      Expanded(child: _body(f, total.length, list)),
                    ],
                  );
                },
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [const RestoreBanner(), _bar()],
              ),
            ),
            const BusyOverlay(),
          ],
        ),
      ),
    );
  }

  Widget _topBar(VaultFolder? f, int count, List<VaultItem> list) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.gutter, Sp.x8, Sp.gutter, Sp.x4),
      child: Row(
        children: [
          if (_selecting)
            GlassIconButton(
                icon: Icons.close,
                tooltip: 'Cancel selection',
                onPressed: _exitSelect)
          else
            RoundBack(onTap: () => Navigator.of(context).pop()),
          Expanded(
            child: _selecting
                ? Center(
                    child: Text('${_sel.length} selected',
                        style: Ty.headline.copyWith(fontFeatures: const [
                          FontFeature.tabularFigures()
                        ])))
                : const SizedBox.shrink(),
          ),
          if (_selecting)
            TextButton(
              onPressed: () => setState(() {
                if (_sel.length == list.length) {
                  _sel.clear();
                } else {
                  _sel.addAll(list.map((e) => e.id));
                }
              }),
              child: Text(_sel.length == list.length ? 'None' : 'All'),
            )
          else ...[
            if (f != null && !isBuiltinFolder(f.id))
              IconButton(
                  onPressed: _folderMenu,
                  tooltip: 'Folder options',
                  icon: const Icon(Icons.more_horiz)),
            if (count > 0)
              TextButton(
                  onPressed: () => setState(() => _selecting = true),
                  child: const Text('Select')),
          ],
        ],
      ),
    );
  }

  Widget _body(VaultFolder? f, int count, List<VaultItem> list) {
    final title = folderTitle(f);
    final sections = groupByDay(list);
    return LayoutBuilder(
      builder: (context, c) {
        final cols = gridColumns(c.maxWidth, target: 124);
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                    child: LargeTitle(
                        title: title,
                        subtitle:
                            '$count ${count == 1 ? 'item' : 'items'} · newest first')),
                if (count > 0)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                          Sp.gutter, Sp.x4, Sp.gutter, Sp.x8),
                      child: PaperSegmented(
                          labels: const ['All', 'Photos', 'Videos'],
                          index: _seg,
                          onChanged: (v) => setState(() => _seg = v)),
                    ),
                  ),
                if (count == 0)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: Icons.photo_library_outlined,
                      title: 'Nothing here yet',
                      message:
                          'Add photos, videos or any file. They’re encrypted the moment they arrive.',
                      actionLabel: 'Add Files',
                      onAction: () =>
                          addFlow(context, folderId: widget.folderId),
                    ),
                  )
                else if (list.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyState(
                      icon: _seg == 2
                          ? Icons.movie_outlined
                          : Icons.image_outlined,
                      title: _seg == 2 ? 'No videos here' : 'No photos here',
                      message: 'Try another filter.',
                    ),
                  )
                else
                  for (final s in sections) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(
                            Sp.gutter, Sp.x16, Sp.gutter, Sp.x8),
                        child: Row(
                          children: [
                            Expanded(
                                child: Text(s.label,
                                    style: Ty.callout
                                        .copyWith(fontWeight: FontWeight.w600),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis)),
                            Text('${s.items.length}',
                                style: Ty.footnote.copyWith(
                                    fontFeatures: const [
                                      FontFeature.tabularFigures()
                                    ])),
                          ],
                        ),
                      ),
                    ),
                    SliverGrid(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          mainAxisSpacing: 2,
                          crossAxisSpacing: 2),
                      delegate: SliverChildBuilderDelegate(
                        (context, i) {
                          final it = s.items[i];
                          return ThumbTile(
                            key: ValueKey(it.id),
                            item: it,
                            radius: 0,
                            heroTag: it.hasThumb ? 'item-${it.id}' : null,
                            selecting: _selecting,
                            selected: _sel.contains(it.id),
                            onTap: () => _selecting
                                ? _toggle(it.id)
                                : _open(list, list.indexOf(it)),
                            onLongPress: () => _selecting
                                ? _beginDrag(it)
                                : showItemMenu(context, it,
                                    onOpen: () => _open(list, list.indexOf(it)),
                                    onSelect: () {
                                      setState(() {
                                        _selecting = true;
                                        _sel.add(it.id);
                                      });
                                    }),
                            onDragMove: _selecting ? _drag : null,
                          );
                        },
                        childCount: s.items.length,
                        addAutomaticKeepAlives: false,
                        addRepaintBoundaries: false,
                      ),
                    ),
                  ],
                SliverToBoxAdapter(
                    child: SizedBox(
                        height: 120 + MediaQuery.paddingOf(context).bottom)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _bar() {
    if (_selecting) {
      final has = _sel.isNotEmpty;
      return FloatingGlassBar(
        children: [
          BarAction(
              label: 'Share',
              icon: Icons.ios_share,
              onTap: has
                  ? () => _run((ids) async {
                        await shareItemsFlow(context, ids);
                        return false;
                      })
                  : null),
          BarAction(
              label: 'Move',
              icon: Icons.drive_file_move_outline,
              onTap: has
                  ? () => _run((ids) =>
                      moveItemsFlow(context, ids, from: widget.folderId))
                  : null),
          BarAction(
              label: 'More', icon: Icons.more_horiz, onTap: has ? _more : null),
          BarPrimary(
              label: 'Add',
              onTap: () => addFlow(context, folderId: widget.folderId)),
        ],
      );
    }
    return FloatingGlassBar(
      children: [
        BarAction(
            label: 'Select',
            icon: Icons.check_circle_outline,
            onTap: session.vault.countIn(widget.folderId) == 0
                ? null
                : () => setState(() => _selecting = true)),
        BarPrimary(
            label: 'Add',
            onTap: () => addFlow(context, folderId: widget.folderId)),
      ],
    );
  }
}
