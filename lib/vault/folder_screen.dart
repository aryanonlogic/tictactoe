import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../design.dart';
import '../ui.dart';
import 'actions.dart';
import 'busy_overlay.dart';
import 'models.dart';
import 'vault_flow.dart';
import 'vault_screen.dart';
import 'viewer.dart';
import 'widgets.dart';

/// Inside a folder: thumbnail grid, selection mode, file actions.
class FolderScreen extends StatefulWidget {
  const FolderScreen({super.key, required this.folderId});
  final String folderId;

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  final Set<String> _sel = <String>{};
  bool _selecting = false;

  VaultFolder? get _folder => session.vault.folderById(widget.folderId);

  void _toggle(String id) {
    HapticFeedback.selectionClick();
    setState(() {
      if (!_sel.remove(id)) _sel.add(id);
      if (_sel.isEmpty) _selecting = false;
    });
  }

  void _startSelect(String id) {
    setState(() {
      _selecting = true;
      _sel.add(id);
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
    final ids = _sel.toList();
    final ok = await f(ids);
    if (ok && mounted) _exitSelect();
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

  @override
  Widget build(BuildContext context) {
    final vault = session.vault;
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting) _exitSelect();
      },
      child: Scaffold(
        body: Stack(
          children: [
            SafeArea(
              bottom: false,
              child: ListenableBuilder(
                listenable: vault,
                builder: (context, _) {
                  final f = _folder;
                  final list = vault.itemsIn(widget.folderId);
                  _sel.removeWhere((id) => vault.byId(id) == null);
                  return Column(
                    children: [
                      VTopBar(
                        title: _selecting
                            ? '${_sel.length} selected'
                            : (f?.name ?? 'Folder'),
                        subtitle: _selecting
                            ? null
                            : '${list.length} ${list.length == 1 ? 'file' : 'files'}',
                        onBack: _selecting
                            ? _exitSelect
                            : () => Navigator.of(context).pop(),
                        actions: [
                          if (_selecting) ...[
                            TextButton(
                              onPressed: () => setState(() {
                                if (_sel.length == list.length) {
                                  _exitSelect();
                                } else {
                                  _sel.addAll(list.map((e) => e.id));
                                }
                              }),
                              child: Text(
                                  _sel.length == list.length ? 'None' : 'All'),
                            ),
                          ] else ...[
                            if (list.isNotEmpty)
                              TextButton(
                                  onPressed: () =>
                                      setState(() => _selecting = true),
                                  child: const Text('Select')),
                            if (f != null && !isBuiltinFolder(f.id))
                              IconButton(
                                  onPressed: _folderMenu,
                                  tooltip: 'Folder options',
                                  icon: const Icon(Icons.more_horiz)),
                          ],
                        ],
                      ),
                      Expanded(child: list.isEmpty ? _empty() : _grid(list)),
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
                children: [
                  const RestoreBanner(),
                  if (_selecting) _selectionBar() else _addBar(),
                ],
              ),
            ),
            const BusyOverlay(),
          ],
        ),
      ),
    );
  }

  Widget _empty() => EmptyState(
        icon: Icons.photo_library_outlined,
        title: 'Nothing here yet',
        message:
            'Add photos, videos or any file. They’re encrypted the moment they arrive.',
        actionLabel: 'Add Files',
        onAction: () => addFlow(context, folderId: widget.folderId),
      );

  Widget _grid(List<VaultItem> list) {
    return LayoutBuilder(
      builder: (context, c) {
        final cols = gridColumns(c.maxWidth);
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: GridView.builder(
              padding: EdgeInsets.fromLTRB(Sp.x12, Sp.x4, Sp.x12,
                  120 + MediaQuery.paddingOf(context).bottom),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                mainAxisSpacing: Sp.x8,
                crossAxisSpacing: Sp.x8,
              ),
              addAutomaticKeepAlives: false,
              addRepaintBoundaries: false,
              itemCount: list.length,
              itemBuilder: (context, i) {
                final it = list[i];
                return ThumbTile(
                  key: ValueKey(it.id),
                  item: it,
                  selecting: _selecting,
                  selected: _sel.contains(it.id),
                  onTap: () => _selecting ? _toggle(it.id) : _open(list, i),
                  onLongPress: () => _selecting
                      ? _toggle(it.id)
                      : showItemMenu(context, it,
                          onOpen: () => _open(list, i),
                          onSelect: () => _startSelect(it.id)),
                );
              },
            ),
          ),
        );
      },
    );
  }

  Widget _addBar() {
    return Padding(
      padding: EdgeInsets.fromLTRB(Sp.gutter, 0, Sp.gutter,
          Sp.x16 + MediaQuery.paddingOf(context).bottom),
      child: Align(
        alignment: Alignment.centerRight,
        child: PillButton(
            label: 'Add Files',
            width: 150,
            onPressed: () => addFlow(context, folderId: widget.folderId)),
      ),
    );
  }

  Widget _selectionBar() {
    final has = _sel.isNotEmpty;
    Widget b(IconData i, String t, VoidCallback? f) => Expanded(
          child: InkWell(
            onTap: has ? f : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Sp.x8),
              child: Opacity(
                opacity: has ? 1 : 0.35,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(i, size: 24, color: kInk),
                    const SizedBox(height: Sp.x2),
                    Text(t,
                        style: Ty.caption.copyWith(color: kInk),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ],
                ),
              ),
            ),
          ),
        );
    return GlassBar(
      child: Row(
        children: [
          b(
              Icons.ios_share,
              'Share',
              () => _run((ids) async {
                    await shareItemsFlow(context, ids);
                    return false;
                  })),
          b(
              Icons.drive_file_move_outline,
              'Move',
              () => _run(
                  (ids) => moveItemsFlow(context, ids, from: widget.folderId))),
          b(Icons.unarchive_outlined, 'Restore',
              () => _run((ids) => restoreItemsFlow(context, ids))),
          b(Icons.delete_outline, 'Delete',
              () => _run((ids) => deleteItemsFlow(context, ids))),
        ],
      ),
    );
  }
}
