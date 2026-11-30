import 'package:flutter/material.dart';

import '../app_state.dart';
import '../design.dart';
import '../format.dart';
import '../ui.dart';
import 'actions.dart';
import 'busy_overlay.dart';
import 'models.dart';
import 'widgets.dart';

/// Finds files stored more than once (same size, same SHA-256). The user decides what to delete.
class DuplicatesScreen extends StatefulWidget {
  const DuplicatesScreen({super.key});

  @override
  State<DuplicatesScreen> createState() => _DuplicatesScreenState();
}

class _DuplicatesScreenState extends State<DuplicatesScreen> {
  List<DupGroup>? _groups;
  final Set<String> _del = <String>{};

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    final g = await session.vault.findDuplicates();
    if (!mounted) return;
    setState(() {
      _groups = g;
      _del.clear();
      // suggestion only: keep the oldest copy of each group, mark the rest
      for (final grp in g) {
        for (final it in grp.items.skip(1)) {
          _del.add(it.id);
        }
      }
    });
  }

  int get _saved => (_groups ?? const <DupGroup>[]).fold<int>(
      0,
      (a, g) =>
          a +
          g.items
              .where((e) => _del.contains(e.id))
              .fold<int>(0, (b, e) => b + e.size));

  Future<void> _delete() async {
    final ids = _del.toList();
    // never allow deleting every copy of a file
    for (final g in _groups!) {
      if (g.items.every((e) => _del.contains(e.id))) {
        snack(context, 'Keep at least one copy of each file');
        return;
      }
    }
    final ok = await deleteItemsFlow(context, ids);
    if (ok && mounted) _scan();
  }

  @override
  Widget build(BuildContext context) {
    final g = _groups;
    return Scaffold(
      backgroundColor: kPaper,
      body: Stack(
        children: [
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  children: [
                    VTopBar(
                      title: 'Duplicates',
                      subtitle: g == null
                          ? 'Scanning…'
                          : (g.isEmpty
                              ? null
                              : '${g.length} ${g.length == 1 ? 'set' : 'sets'} found'),
                      onBack: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: g == null
                          ? const Center(
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: kInk))
                          : g.isEmpty
                              ? const EmptyState(
                                  icon: Icons.done_all,
                                  title: 'No duplicates',
                                  message:
                                      'Every file in this vault is unique.',
                                )
                              : ListView.separated(
                                  padding: const EdgeInsets.fromLTRB(
                                      Sp.gutter, Sp.x4, Sp.gutter, 120),
                                  itemCount: g.length,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(height: Sp.x12),
                                  itemBuilder: (context, i) => _GroupCard(
                                    group: g[i],
                                    marked: _del,
                                    onToggle: (id) => setState(() {
                                      if (!_del.remove(id)) _del.add(id);
                                    }),
                                  ),
                                ),
                    ),
                    if (g != null && g.isNotEmpty)
                      GlassBar(
                        child: Padding(
                          padding: const EdgeInsets.all(Sp.x12),
                          child: Row(
                            children: [
                              Expanded(
                                  child: Text(
                                      _del.isEmpty
                                          ? 'Nothing marked'
                                          : '${_del.length} marked · frees ${fmtSize(_saved)}',
                                      style: Ty.callout)),
                              PillButton(
                                  label: 'Delete',
                                  width: 120,
                                  onPressed: _del.isEmpty ? null : _delete),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const BusyOverlay(),
        ],
      ),
    );
  }
}

class _GroupCard extends StatelessWidget {
  const _GroupCard(
      {required this.group, required this.marked, required this.onToggle});
  final DupGroup group;
  final Set<String> marked;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      radius: Rad.lg,
      padding: const EdgeInsets.all(Sp.x12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${group.items.length} copies · ${fmtSize(group.size)} each',
              style: Ty.callout),
          const SizedBox(height: Sp.x8),
          for (final it in group.items)
            InkWell(
              onTap: () => onToggle(it.id),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    SizedBox(
                        width: 44,
                        height: 44,
                        child: ThumbTile(
                            item: it,
                            selecting: false,
                            selected: false,
                            onTap: () => onToggle(it.id),
                            onLongPress: () {})),
                    const SizedBox(width: Sp.x12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(it.name,
                              style: Ty.callout,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                          Text(
                              '${session.vault.folderById(it.folder)?.name ?? ''} · ${fmtDate(it.added)}',
                              style: Ty.footnote,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                        ],
                      ),
                    ),
                    Icon(
                        marked.contains(it.id)
                            ? Icons.check_box
                            : Icons.check_box_outline_blank,
                        color: kInk),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
