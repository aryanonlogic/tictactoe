import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../design.dart';
import '../format.dart';
import '../native.dart';
import '../ui.dart';
import 'actions.dart';
import 'busy_overlay.dart';
import 'models.dart';
import 'vault_flow.dart';
import 'viewer.dart';
import 'widgets.dart';

const Set<String> kDocExts = <String>{
  'doc',
  'docx',
  'xls',
  'xlsx',
  'ppt',
  'pptx',
  'txt',
  'rtf',
  'odt',
  'ods',
  'odp',
  'csv',
  'md',
  'pages',
  'numbers',
  'key',
};

enum FileFilter { all, pdf, docs, other }

bool matchesFilter(VaultItem it, FileFilter f) {
  final isPdf = it.kind == FileKind.pdf;
  final isDoc = !isPdf && kDocExts.contains(it.ext.toLowerCase());
  return switch (f) {
    FileFilter.all => true,
    FileFilter.pdf => isPdf,
    FileFilter.docs => isDoc,
    FileFilter.other => !isPdf && !isDoc,
  };
}

/// Every non-media file in the vault, wherever it was filed: search, filter chips, inset list, overflow menu.
class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key});

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  final TextEditingController _q = TextEditingController();
  FileFilter _filter = FileFilter.all;
  bool _selecting = false;
  final Set<String> _sel = <String>{};

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  List<VaultItem> _list() {
    final q = _q.text.trim().toLowerCase();
    final l = session.vault.documents
        .where((e) =>
            matchesFilter(e, _filter) &&
            (q.isEmpty || e.name.toLowerCase().contains(q)))
        .toList();
    l.sort((a, b) => b.added.compareTo(a.added));
    return l;
  }

  void _exit() => setState(() {
        _selecting = false;
        _sel.clear();
      });

  Future<void> _addDocs() async {
    try {
      final uris = await session.external(() => Native.pick('files'));
      if (uris.isEmpty || !mounted) return;
      await importFlow(context, uris, folderId: kFilesFolder);
    } catch (_) {
      if (mounted) snack(context, 'Couldn’t add files');
    }
  }

  Future<void> _run(Future<bool> Function(List<String>) f) async {
    final ok = await f(_sel.toList());
    if (ok && mounted) _exit();
  }

  Future<void> _rowMenu(VaultItem it) async {
    final a = await showGlassSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: Sp.x12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetTitle(it.name, subtitle: fmtSize(it.size)),
              SheetRow(
                  icon: Icons.ios_share,
                  label: 'Share',
                  onTap: () => Navigator.pop(ctx, 'share')),
              SheetRow(
                  icon: Icons.drive_file_move_outline,
                  label: 'Move',
                  onTap: () => Navigator.pop(ctx, 'move')),
              SheetRow(
                  icon: Icons.edit_outlined,
                  label: 'Rename',
                  onTap: () => Navigator.pop(ctx, 'rename')),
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
    switch (a) {
      case 'share':
        await shareItemsFlow(context, <String>[it.id]);
      case 'move':
        await moveItemsFlow(context, <String>[it.id], from: it.folder);
      case 'rename':
        await renameItemFlow(context, it);
      case 'delete':
        await deleteItemsFlow(context, <String>[it.id]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = session.vault;
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting) _exit();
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
                  final all = vault.documents;
                  final list = _list();
                  _sel.removeWhere((id) => vault.byId(id) == null);
                  final bytes = all.fold<int>(0, (a, e) => a + e.size);
                  return Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: CustomScrollView(
                        slivers: [
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                  Sp.gutter, Sp.x8, Sp.gutter, Sp.x4),
                              child: Row(
                                children: [
                                  if (_selecting)
                                    GlassIconButton(
                                        icon: Icons.close,
                                        tooltip: 'Cancel selection',
                                        onPressed: _exit)
                                  else
                                    const RoundBack(),
                                  Expanded(
                                      child: _selecting
                                          ? Center(
                                              child: Text(
                                                  '${_sel.length} selected',
                                                  style: Ty.headline))
                                          : const SizedBox.shrink()),
                                  if (_selecting)
                                    TextButton(
                                      onPressed: () => setState(() {
                                        if (_sel.length == list.length) {
                                          _sel.clear();
                                        } else {
                                          _sel.addAll(list.map((e) => e.id));
                                        }
                                      }),
                                      child: Text(_sel.length == list.length
                                          ? 'None'
                                          : 'All'),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          SliverToBoxAdapter(
                            child: LargeTitle(
                                title: 'Files',
                                subtitle:
                                    '${all.length} ${all.length == 1 ? 'document' : 'documents'} · ${fmtSize(bytes)}'),
                          ),
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: Sp.gutter),
                              child: _search(),
                            ),
                          ),
                          SliverToBoxAdapter(child: _chips()),
                          if (all.isEmpty)
                            SliverFillRemaining(
                              hasScrollBody: false,
                              child: EmptyState(
                                icon: Icons.description_outlined,
                                title: 'No files yet',
                                message:
                                    'PDFs, documents and any other file you add show up here.',
                                actionLabel: 'Add Files',
                                onAction: _addDocs,
                              ),
                            )
                          else if (list.isEmpty)
                            const SliverFillRemaining(
                              hasScrollBody: false,
                              child: EmptyState(
                                  icon: Icons.search_off,
                                  title: 'No matches',
                                  message: 'Try a different name or filter.'),
                            )
                          else
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: Sp.gutter),
                              sliver: SliverList.builder(
                                itemCount: list.length,
                                itemBuilder: (context, i) => _FileRow(
                                  item: list[i],
                                  first: i == 0,
                                  last: i == list.length - 1,
                                  selecting: _selecting,
                                  selected: _sel.contains(list[i].id),
                                  onTap: () {
                                    if (_selecting) {
                                      HapticFeedback.selectionClick();
                                      setState(() {
                                        if (!_sel.remove(list[i].id)) {
                                          _sel.add(list[i].id);
                                        }
                                      });
                                    } else {
                                      Navigator.of(context).push(
                                          fadeRoute<void>(ViewerScreen(
                                              items: List<VaultItem>.of(list),
                                              index: i)));
                                    }
                                  },
                                  onMenu: () => _rowMenu(list[i]),
                                ),
                              ),
                            ),
                          SliverToBoxAdapter(
                              child: SizedBox(
                                  height: 120 +
                                      MediaQuery.paddingOf(context).bottom)),
                        ],
                      ),
                    ),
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

  Widget _search() {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: Sp.x16),
      decoration: BoxDecoration(
          color: const Color(0xFFEFEFEC),
          borderRadius: BorderRadius.circular(Rad.md)),
      child: Row(
        children: [
          const Icon(Icons.search, size: 20, color: kSub),
          const SizedBox(width: Sp.x8),
          Expanded(
            child: TextField(
              controller: _q,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              style: Ty.body,
              decoration: const InputDecoration(
                hintText: 'Search files',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                isDense: true,
                filled: false,
              ),
            ),
          ),
          if (_q.text.isNotEmpty)
            IconButton(
              tooltip: 'Clear search',
              onPressed: () => setState(_q.clear),
              icon: const Icon(Icons.close, size: 18),
            ),
        ],
      ),
    );
  }

  Widget _chips() {
    const labels = {
      FileFilter.all: 'All',
      FileFilter.pdf: 'PDF',
      FileFilter.docs: 'Docs',
      FileFilter.other: 'Other'
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.gutter, Sp.x12, Sp.gutter, Sp.x16),
      child: Wrap(
        spacing: Sp.x8,
        runSpacing: Sp.x8,
        children: [
          for (final e in labels.entries) ...[
            Semantics(
              button: true,
              selected: _filter == e.key,
              child: GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  setState(() => _filter = e.key);
                },
                child: AnimatedContainer(
                  duration: Mo.base,
                  curve: Mo.out,
                  constraints:
                      const BoxConstraints(minHeight: 44, minWidth: 56),
                  padding: const EdgeInsets.symmetric(horizontal: Sp.x20),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _filter == e.key ? kInk : Colors.white,
                    borderRadius: BorderRadius.circular(Rad.pill),
                    border: Border.all(
                        color:
                            _filter == e.key ? kInk : const Color(0xFFE3E3E0),
                        width: 0.8),
                  ),
                  child: Text(e.value,
                      style: Ty.callout.copyWith(
                          color: _filter == e.key ? Colors.white : kInk)),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _bar() {
    if (_selecting) {
      final has = _sel.isNotEmpty;
      return FloatingGlassBar(children: [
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
            onTap:
                has ? () => _run((ids) => moveItemsFlow(context, ids)) : null),
        BarAction(
            label: 'Delete',
            icon: Icons.delete_outline,
            onTap: has
                ? () => _run((ids) => deleteItemsFlow(context, ids))
                : null),
        BarPrimary(label: 'Add Files', onTap: _addDocs),
      ]);
    }
    return FloatingGlassBar(children: [
      BarAction(
          label: 'Select',
          icon: Icons.check_circle_outline,
          onTap: session.vault.documents.isEmpty
              ? null
              : () => setState(() => _selecting = true)),
      BarPrimary(label: 'Add Files', onTap: _addDocs),
    ]);
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.item,
    required this.first,
    required this.last,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onMenu,
  });
  final VaultItem item;
  final bool first;
  final bool last;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final r = Radius.circular(Rad.lg);
    final br = BorderRadius.vertical(
        top: first ? r : Radius.zero, bottom: last ? r : Radius.zero);
    return Semantics(
      button: true,
      selected: selected,
      label: '${item.name}, ${fmtSize(item.size)}',
      child: DecoratedBox(
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: br,
            boxShadow: first ? Elev.low : Elev.none),
        child: ClipRRect(
          borderRadius: br,
          child: Material(
            color: Colors.transparent,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  onTap: onTap,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 72),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                          Sp.x16, Sp.x8, Sp.x4, Sp.x8),
                      child: Row(
                        children: [
                          SizedBox(
                              width: 40,
                              height: 48,
                              child: Center(
                                  child: SizedBox(
                                      width: 36,
                                      child: FileGlyph(item: item)))),
                          const SizedBox(width: Sp.x16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(item.name,
                                    style: Ty.callout
                                        .copyWith(fontWeight: FontWeight.w600),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis),
                                const SizedBox(height: Sp.x2),
                                Text(
                                    '${fmtSize(item.size)} · ${dayLabel(item.added)}',
                                    style: Ty.footnote.copyWith(
                                        fontFeatures: const [
                                          FontFeature.tabularFigures()
                                        ]),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                              ],
                            ),
                          ),
                          if (selecting)
                            Padding(
                              padding: const EdgeInsets.all(Sp.x12),
                              child: Icon(
                                  selected
                                      ? Icons.check_circle
                                      : Icons.radio_button_unchecked,
                                  color: selected ? kInk : kSub),
                            )
                          else
                            IconButton(
                                tooltip: 'More',
                                onPressed: onMenu,
                                icon:
                                    const Icon(Icons.more_horiz, color: kSub)),
                        ],
                      ),
                    ),
                  ),
                ),
                if (!last)
                  const Divider(
                      height: 1,
                      thickness: 0.5,
                      indent: 72,
                      color: Color(0xFFE6E6E3)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
