import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../design.dart';
import '../format.dart';
import '../native.dart';
import '../ui.dart';
import 'actions.dart';
import 'busy_overlay.dart';
import 'files_screen.dart';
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
      backgroundColor: kPaper,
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
                    final total = vault.items.length;
                    final custom = vault.customFolders;
                    final photos = vault.countIn(kPicturesFolder);
                    final videos = vault.countIn(kVideosFolder);
                    final docs = vault.documents.length;
                    final newest = vault.itemsIn(kPicturesFolder);
                    final videoMs = vault.items
                        .where((e) => e.kind == FileKind.video)
                        .fold<int>(0, (a, e) => a + e.durMs);
                    return ListView(
                      padding: EdgeInsets.fromLTRB(0, Sp.x8, 0,
                          150 + MediaQuery.paddingOf(context).bottom),
                      children: [
                        FadeSlideIn(
                          child: _Header(
                            subtitle: total == 0
                                ? 'Empty · encrypted on this phone'
                                : '$total ${total == 1 ? 'item' : 'items'} · encrypted on this phone',
                          ),
                        ),
                        Padding(
                          padding:
                              const EdgeInsets.symmetric(horizontal: Sp.gutter),
                          child: FadeSlideIn(
                            delay: 1,
                            child: IntrinsicHeight(
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: HeroTile(
                                      key: const ValueKey('hero-photos'),
                                      dark: true,
                                      label: 'Photos',
                                      sub: newest.isEmpty
                                          ? 'nothing yet'
                                          : 'newest ${dayLabel(newest.first.added).toLowerCase()}',
                                      count: photos,
                                      onTap: () => Navigator.of(context).push(
                                          fadeRoute<void>(const FolderScreen(
                                              folderId: kPicturesFolder))),
                                    ),
                                  ),
                                  const SizedBox(width: Sp.x12),
                                  Expanded(
                                    child: HeroTile(
                                      key: const ValueKey('hero-videos'),
                                      label: 'Videos',
                                      sub: fmtTotalDur(videoMs),
                                      count: videos,
                                      onTap: () => Navigator.of(context).push(
                                          fadeRoute<void>(const FolderScreen(
                                              folderId: kVideosFolder))),
                                    ),
                                  ),
                                  const SizedBox(width: Sp.x12),
                                  Expanded(
                                    child: HeroTile(
                                      key: const ValueKey('hero-files'),
                                      label: 'Files',
                                      sub: 'PDF · Docs',
                                      count: docs,
                                      onTap: () => Navigator.of(context).push(
                                          fadeRoute<void>(const FilesScreen())),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        FadeSlideIn(
                            delay: 2,
                            child: _StorageLine(vaultBytes: vault.vaultBytes)),
                        FadeSlideIn(
                          delay: 3,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: Sp.gutter),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.fromLTRB(
                                      Sp.x4, Sp.x24, Sp.x4, Sp.x8),
                                  child: Text('FOLDERS', style: Ty.eyebrow),
                                ),
                                if (custom.isEmpty)
                                  InsetGroup(
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.all(Sp.x20),
                                        child: Row(
                                          children: [
                                            const Icon(
                                                Icons
                                                    .create_new_folder_outlined,
                                                color: kSub),
                                            const SizedBox(width: Sp.x16),
                                            Expanded(
                                                child: Text(
                                                    'No folders yet. Tap New Folder to organise your files.',
                                                    style: Ty.subhead)),
                                          ],
                                        ),
                                      ),
                                    ],
                                  )
                                else
                                  InsetGroup(
                                    children: [
                                      for (final f in custom)
                                        _FolderRow(
                                          folder: f,
                                          count: vault.countIn(f.id),
                                          onTap: () => Navigator.of(context)
                                              .push(fadeRoute<void>(
                                                  FolderScreen(
                                                      folderId: f.id))),
                                          onLongPress: () => _folderMenu(f),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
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
                FloatingGlassBar(
                  children: [
                    BarAction(
                      label: 'New Folder',
                      icon: Icons.create_new_folder_outlined,
                      onTap: () async {
                        final id = await newFolderFlow(context);
                        if (id != null && context.mounted) {
                          HapticFeedback.lightImpact();
                        }
                      },
                    ),
                    BarPrimary(label: 'Add', onTap: () => addFlow(context)),
                  ],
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
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: LargeTitle(title: 'Vault', subtitle: subtitle)),
        Padding(
          padding: const EdgeInsets.only(top: Sp.x8, right: Sp.gutter),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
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
        ),
      ],
    );
  }
}

/// One of the three always-visible hero tiles (Photos is the dark one).
class HeroTile extends StatefulWidget {
  const HeroTile(
      {super.key,
      required this.label,
      required this.sub,
      required this.count,
      required this.onTap,
      this.dark = false});
  final String label;
  final String sub;
  final int count;
  final VoidCallback onTap;
  final bool dark;

  @override
  State<HeroTile> createState() => _HeroTileState();
}

class _HeroTileState extends State<HeroTile> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final fg = widget.dark ? Colors.white : kInk;
    final sub = widget.dark ? const Color(0xFFB8B8B4) : kSub;
    return Semantics(
      button: true,
      label: '${widget.label}, ${widget.count} items',
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: () {
          HapticFeedback.selectionClick();
          widget.onTap();
        },
        child: AnimatedScale(
          scale: _down ? 0.965 : 1,
          duration: Mo.fast,
          curve: Mo.out,
          child: Container(
            constraints: const BoxConstraints(minHeight: 148),
            padding: const EdgeInsets.fromLTRB(Sp.x16, Sp.x16, Sp.x12, Sp.x16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Rad.lg),
              color: widget.dark ? null : Colors.white,
              gradient: widget.dark
                  ? const RadialGradient(
                      center: Alignment(0.7, -0.8),
                      radius: 1.3,
                      colors: [Color(0xFF3A3A3A), Color(0xFF0B0B0B)])
                  : null,
              border: widget.dark
                  ? null
                  : Border.all(color: const Color(0xFFEDEDEA), width: 0.5),
              boxShadow: widget.dark ? Elev.mid : Elev.low,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(widget.label,
                        style: Ty.callout
                            .copyWith(color: fg, fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: Sp.x2),
                    Text(widget.sub,
                        style: Ty.caption.copyWith(color: sub),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                  ],
                ),
                const SizedBox(height: Sp.x16),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.bottomLeft,
                  child: Text('${widget.count}',
                      style: Ty.numeral.copyWith(color: fg)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StorageLine extends StatefulWidget {
  const _StorageLine({required this.vaultBytes});
  final int vaultBytes;

  @override
  State<_StorageLine> createState() => _StorageLineState();
}

class _StorageLineState extends State<_StorageLine> {
  int? _free;

  @override
  void initState() {
    super.initState();
    Native.storageFree().then((v) {
      if (mounted) setState(() => _free = v);
    });
  }

  @override
  Widget build(BuildContext context) {
    final used = widget.vaultBytes;
    final free = _free;
    final frac = free == null ? 0.0 : (used / (used + free)).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          Sp.gutter + Sp.x4, Sp.x16, Sp.gutter + Sp.x4, 0),
      child: Row(
        children: [
          Text(fmtSize(used),
              style: Ty.footnote.copyWith(
                  color: kInk,
                  fontFeatures: const [FontFeature.tabularFigures()])),
          const SizedBox(width: Sp.x12),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                  value: free == null
                      ? 0
                      : (frac < 0.02 && used > 0 ? 0.02 : frac),
                  minHeight: 3,
                  color: kInk,
                  backgroundColor: const Color(0xFFE6E6E3)),
            ),
          ),
          const SizedBox(width: Sp.x12),
          Flexible(
              child: Text(
                  free == null ? 'in the vault' : 'of ${fmtSize(free)} free',
                  style: Ty.footnote,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis)),
        ],
      ),
    );
  }
}

class _FolderRow extends StatelessWidget {
  const _FolderRow(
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
    return Semantics(
      button: true,
      label: '${folder.name}, $count files',
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        onLongPress: () {
          HapticFeedback.mediumImpact();
          onLongPress();
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 60),
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: Sp.x16, vertical: Sp.x12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                      color: const Color(0xFFF3F3F1),
                      borderRadius: BorderRadius.circular(Rad.xs)),
                  child:
                      const Icon(Icons.folder_outlined, size: 20, color: kInk),
                ),
                const SizedBox(width: Sp.x16),
                Expanded(
                    child: Text(folder.name,
                        style:
                            Ty.headline.copyWith(fontWeight: FontWeight.w500),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis)),
                const SizedBox(width: Sp.x8),
                Text('$count',
                    style: Ty.subhead.copyWith(
                        fontFeatures: const [FontFeature.tabularFigures()])),
                const SizedBox(width: Sp.x4),
                const Icon(Icons.chevron_right, color: kSub, size: 20),
              ],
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
