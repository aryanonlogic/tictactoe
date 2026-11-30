import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../design.dart';
import '../native.dart';
import '../ui.dart';
import 'actions.dart';
import 'busy_overlay.dart';
import 'folder_screen.dart';
import 'models.dart';
import 'settings_screen.dart';
import 'vault_flow.dart';
import 'widgets.dart';

/// Vault home: folders by name and count only (no thumbnails here).
class VaultScreen extends StatefulWidget {
  const VaultScreen(
      {super.key, this.pendingImport = const <String>[], this.migrate = false});

  final List<String> pendingImport;
  final bool migrate;

  @override
  State<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends State<VaultScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (widget.migrate) await _migrate();
      if (!mounted) return;
      if (widget.pendingImport.isNotEmpty) {
        final done = await importFlow(context, widget.pendingImport);
        if (done) await Native.clearShared();
      }
    });
  }

  Future<void> _migrate() async {
    try {
      final r = await session.vault.migrateLegacy();
      if (!mounted) return;
      if (r.failed > 0) {
        snack(context,
            '${r.failed} file${r.failed == 1 ? '' : 's'} couldn’t be upgraded yet. They’re safe and will be retried next time.');
      }
    } catch (e) {
      if (mounted) {
        snack(context,
            'Storage upgrade paused. Your files are untouched and it will resume next time.');
      }
    }
  }

  Future<void> _folderMenu(VaultFolder f) async {
    if (isBuiltinFolder(f.id)) return;
    final a = await showGlassSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: Sp.x12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetTitle(f.name,
                  subtitle: '${session.vault.countIn(f.id)} files'),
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
    } else {
      await deleteFolderFlow(context, f);
    }
  }

  @override
  Widget build(BuildContext context) {
    final vault = session.vault;
    return Scaffold(
      body: Stack(
        children: [
          SafeArea(
            bottom: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListenableBuilder(
                  listenable: vault,
                  builder: (context, _) {
                    final folders = vault.visibleFolders;
                    final total = vault.items.length;
                    return Column(
                      children: [
                        _Header(
                          subtitle: total == 0
                              ? 'Empty'
                              : '$total ${total == 1 ? 'file' : 'files'} · ${folders.length} ${folders.length == 1 ? 'folder' : 'folders'}',
                        ),
                        Expanded(
                          child: ListView.separated(
                            padding: EdgeInsets.fromLTRB(
                                Sp.gutter,
                                Sp.x8,
                                Sp.gutter,
                                150 + MediaQuery.paddingOf(context).bottom),
                            itemCount: folders.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(height: Sp.x12),
                            itemBuilder: (context, i) {
                              final f = folders[i];
                              return _FolderCard(
                                folder: f,
                                count: vault.countIn(f.id),
                                onTap: () => Navigator.of(context).push(
                                    fadeRoute<void>(
                                        FolderScreen(folderId: f.id))),
                                onLongPress: () => _folderMenu(f),
                              );
                            },
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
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
                GlassBar(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                        Sp.gutter, Sp.x12, Sp.gutter, Sp.x12),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Flexible(
                            child: PillButton(
                                label: 'New Folder',
                                outlined: true,
                                width: 160,
                                onPressed: () async {
                                  final id = await newFolderFlow(context);
                                  if (id != null && context.mounted) {
                                    HapticFeedback.lightImpact();
                                  }
                                })),
                        const SizedBox(width: Sp.x12),
                        Flexible(
                            child: PillButton(
                                label: 'Add Files',
                                width: 160,
                                onPressed: () => addFlow(context))),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const BusyOverlay(),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.subtitle});
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding:
          const EdgeInsets.fromLTRB(Sp.gutter + Sp.x4, Sp.x16, Sp.x8, Sp.x12),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Vault', style: Ty.largeTitle),
                const SizedBox(height: Sp.x2),
                Text(subtitle, style: Ty.subhead),
              ],
            ),
          ),
          GlassIconButton(
            icon: Icons.settings_outlined,
            tooltip: 'Settings',
            onPressed: () => Navigator.of(context)
                .push(fadeRoute<void>(const SettingsScreen())),
          ),
          const SizedBox(width: Sp.x8),
          GlassIconButton(
            icon: Icons.lock_outline,
            tooltip: 'Lock',
            onPressed: () {
              HapticFeedback.mediumImpact();
              session.lock();
            },
          ),
        ],
      ),
    );
  }
}

class _FolderCard extends StatelessWidget {
  const _FolderCard(
      {required this.folder,
      required this.count,
      required this.onTap,
      required this.onLongPress});

  final VaultFolder folder;
  final int count;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final icon = switch (folder.id) {
      kPicturesFolder => Icons.photo_outlined,
      kVideosFolder => Icons.movie_outlined,
      kFilesFolder => Icons.description_outlined,
      _ => Icons.folder_outlined,
    };
    return Semantics(
      button: true,
      label: '${folder.name}, $count files',
      child: GlassPanel(
        radius: Rad.lg,
        child: InkWell(
          onTap: onTap,
          onLongPress: () {
            HapticFeedback.mediumImpact();
            onLongPress();
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: Sp.x16, vertical: Sp.x12),
              child: Row(
                children: [
                  Icon(icon, size: 26, color: kInk),
                  const SizedBox(width: Sp.x16),
                  Expanded(
                    child: Text(folder.name,
                        style: Ty.headline,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                  ),
                  const SizedBox(width: Sp.x8),
                  Text('$count', style: Ty.subhead),
                  const SizedBox(width: Sp.x4),
                  const Icon(Icons.chevron_right, color: kSub),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> renameFolderFlow(BuildContext context, VaultFolder f) async {
  final name = await promptText(context,
      title: 'Rename folder', initial: f.name, confirm: 'Save');
  if (name == null || !context.mounted) return;
  final err = session.vault.validateFolderName(name, exceptId: f.id);
  if (err != null) {
    snack(context, err);
    return;
  }
  await session.vault.renameFolder(f.id, name);
}

/// Returns true when the folder was deleted.
Future<bool> deleteFolderFlow(BuildContext context, VaultFolder f) async {
  final n = session.vault.countIn(f.id);
  var deleteFiles = false;
  if (n > 0) {
    final choice = await showGlassSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(bottom: Sp.x12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SheetTitle('Delete “${f.name}”?',
                  subtitle: '$n ${n == 1 ? 'file' : 'files'} inside'),
              SheetRow(
                  icon: Icons.folder_off_outlined,
                  label: 'Delete folder, keep files',
                  onTap: () => Navigator.pop(ctx, 'keep')),
              SheetRow(
                  icon: Icons.delete_forever_outlined,
                  label: 'Delete folder and files',
                  destructive: true,
                  onTap: () => Navigator.pop(ctx, 'all')),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !context.mounted) return false;
    deleteFiles = choice == 'all';
    if (deleteFiles) {
      final ok = await confirmDialog(context,
          title: 'Delete $n ${n == 1 ? 'file' : 'files'} forever?',
          body: 'This can’t be undone.',
          confirm: 'Delete');
      if (!ok || !context.mounted) return false;
    }
  } else {
    final ok = await confirmDialog(context,
        title: 'Delete “${f.name}”?', confirm: 'Delete');
    if (!ok || !context.mounted) return false;
  }
  await session.vault.deleteFolder(f.id, deleteFiles: deleteFiles);
  return true;
}
