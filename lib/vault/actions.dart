import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../design.dart';
import '../format.dart';
import '../native.dart';
import '../ui.dart';
import 'models.dart';
import 'vault_controller.dart';
import 'widgets.dart';

String _files(int n) => n == 1 ? '1 file' : '$n files';

String _clean(Object e) => e
    .toString()
    .replaceFirst('PlatformException', '')
    .replaceAll(RegExp(r'^\(|\)$'), '');

// ---------------------------------------------------------------- add / import

Future<void> addFlow(BuildContext context, {String? folderId}) async {
  final choice = await showGlassSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: Sp.x12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SheetTitle('Add to Vault'),
            SheetRow(
                icon: Icons.image_outlined,
                label: 'Photos',
                onTap: () => Navigator.pop(ctx, 'photos')),
            SheetRow(
                icon: Icons.video_library_outlined,
                label: 'Videos',
                onTap: () => Navigator.pop(ctx, 'videos')),
            SheetRow(
                icon: Icons.folder_open_outlined,
                label: 'Files (PDF, documents, anything)',
                onTap: () => Navigator.pop(ctx, 'files')),
            SheetRow(
                icon: Icons.photo_camera_outlined,
                label: 'Take Photo',
                onTap: () => Navigator.pop(ctx, 'camera_photo')),
            SheetRow(
                icon: Icons.videocam_outlined,
                label: 'Record Video',
                onTap: () => Navigator.pop(ctx, 'camera_video')),
          ],
        ),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  try {
    if (choice.startsWith('camera')) {
      final uri = await session.external(
          () => Native.capture(choice == 'camera_video' ? 'video' : 'image'));
      if (uri == null || !context.mounted) return;
      await importFlow(context, <String>[uri],
          folderId: folderId, fromCamera: true);
    } else {
      final kind = switch (choice) {
        'photos' => 'image',
        'videos' => 'video',
        _ => 'files'
      };
      final uris = await session.external(() => Native.pick(kind));
      if (uris.isEmpty || !context.mounted) return;
      await importFlow(context, uris, folderId: folderId);
    }
  } catch (e) {
    if (context.mounted) snack(context, 'Couldn’t add files: ${_clean(e)}');
  }
}

/// Dialog for a name clash. [applyAll] lets the user answer once for every remaining clash.
ClashResolver clashResolver(BuildContext context) {
  ClashChoice? remembered;
  return (name) async {
    if (remembered != null) return remembered!;
    if (!context.mounted) return ClashChoice.keepBoth;
    var all = false;
    final r = await showGlassDialog<ClashChoice>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          scrollable: true,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Rad.lg)),
          title: const Text('File already exists', style: Ty.headline),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('“$name” is already in this folder.', style: Ty.subhead),
              const SizedBox(height: Sp.x8),
              InkWell(
                onTap: () => set(() => all = !all),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: Sp.x8),
                  child: Row(
                    children: [
                      Icon(
                          all ? Icons.check_box : Icons.check_box_outline_blank,
                          size: 22),
                      const SizedBox(width: Sp.x8),
                      const Expanded(
                          child: Text('Do this for all remaining',
                              style: Ty.subhead)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, ClashChoice.skip),
                child: const Text('Skip')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, ClashChoice.keepBoth),
                child: const Text('Keep both')),
            TextButton(
              onPressed: () => Navigator.pop(ctx, ClashChoice.replace),
              child: const Text('Replace',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
    final c = r ?? ClashChoice.skip;
    if (all) remembered = c;
    return c;
  };
}

/// "New folder (name it)" or "Existing folder (pick)". Returns the folder id, or null when cancelled.
Future<String?> chooseDestination(BuildContext context,
    {String title = 'Save to'}) async {
  final mode = await showGlassSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.only(bottom: Sp.x12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetTitle(title),
            SheetRow(
                icon: Icons.create_new_folder_outlined,
                label: 'New folder',
                onTap: () => Navigator.pop(ctx, 'new')),
            SheetRow(
                icon: Icons.folder_outlined,
                label: 'Existing folder',
                onTap: () => Navigator.pop(ctx, 'existing')),
          ],
        ),
      ),
    ),
  );
  if (mode == null || !context.mounted) return null;
  if (mode == 'new') return newFolderFlow(context);
  return pickFolder(context, title: title);
}

Future<String?> newFolderFlow(BuildContext context) async {
  final name = await promptText(context,
      title: 'New folder', hint: 'Folder name', confirm: 'Create');
  if (name == null || !context.mounted) return null;
  final err = session.vault.validateFolderName(name);
  if (err != null) {
    snack(context, err);
    return null;
  }
  final f = await session.vault.createFolder(name);
  return f.id;
}

Future<String?> pickFolder(BuildContext context,
    {String title = 'Choose folder', String? exclude}) {
  return showGlassSheet<String>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) {
      final folders =
          session.vault.visibleFolders.where((f) => f.id != exclude).toList();
      return SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.only(bottom: Sp.x12),
            children: [
              SheetTitle(title),
              for (final f in folders)
                SheetRow(
                  icon: Icons.folder_outlined,
                  label: f.name,
                  onTap: () => Navigator.pop(ctx, f.id),
                  trailing: Text('${session.vault.countIn(f.id)}',
                      style: Ty.footnote),
                ),
              SheetRow(
                icon: Icons.create_new_folder_outlined,
                label: 'New folder…',
                onTap: () async {
                  final id = await newFolderFlow(ctx);
                  if (id != null && ctx.mounted) Navigator.pop(ctx, id);
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Imports [uris] into [folderId] (asking where to put them when it is null), verifies the private copies, then tries
/// to remove the originals through the system delete request (silently skipped when Android does not allow it).
Future<bool> importFlow(
  BuildContext context,
  List<String> uris, {
  String? folderId,
  bool fromCamera = false,
  bool askFolder = true,
}) async {
  final vault = session.vault;
  var target = folderId;
  if (target == null && askFolder) {
    target = await chooseDestination(context,
        title: 'Save ${_files(uris.length)} to');
    if (target == null || !context.mounted) {
      return false; // cancelled: nothing imported, shared files stay pending
    }
  }
  ImportReport report;
  try {
    report = await vault.importUris(uris,
        folderId: target, onClash: clashResolver(context));
  } catch (e) {
    if (context.mounted) snack(context, 'Import failed: ${_clean(e)}');
    return false;
  }
  if (fromCamera) {
    // camera temp file lives in our cache only; it never touched the public gallery
    await Native.purgeCapture();
  }
  if (!context.mounted) return true;

  if (report.errors.isNotEmpty) {
    await showGlassDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rad.lg)),
        title: const Text('Some files failed', style: Ty.headline),
        content: SingleChildScrollView(
            child: Text(report.errors.join('\n'), style: Ty.subhead)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('OK'))
        ],
      ),
    );
    if (!context.mounted) return true;
  }
  snack(context, report.summary());
  HapticFeedback.lightImpact();

  if (fromCamera || report.verifiedSources.isEmpty) return true;
  try {
    final r = await session
        .external(() => Native.deleteOriginals(report.verifiedSources));
    if (context.mounted && r.status == 'deleted') {
      snack(context, 'Originals removed from your gallery');
    }
  } catch (_) {
    // originals stay where they are; nothing to tell the user
  }
  return true;
}

// ---------------------------------------------------------------- item actions

Future<bool> deleteItemsFlow(BuildContext context, List<String> ids) async {
  final ok = await confirmDialog(
    context,
    title: 'Delete ${_files(ids.length)}?',
    body: 'This permanently removes them from the vault. It can’t be undone.',
    confirm: 'Delete',
  );
  if (!ok || !context.mounted) return false;
  try {
    await session.vault.deleteItems(ids);
    HapticFeedback.mediumImpact();
    return true;
  } catch (e) {
    if (context.mounted) snack(context, 'Delete failed: ${_clean(e)}');
    return false;
  }
}

/// Starts the background restore; returns immediately after confirmation so the UI stays usable.
Future<bool> restoreItemsFlow(BuildContext context, List<String> ids) async {
  if (session.vault.restoring) {
    snack(context, 'A restore is already running');
    return false;
  }
  final ok = await confirmDialog(
    context,
    title: 'Restore ${_files(ids.length)} to gallery?',
    body:
        'They’re copied to your gallery in small batches and removed from the vault only after each copy is verified.',
    confirm: 'Restore',
  );
  if (!ok || !context.mounted) return false;
  session.vault.restoreItems(
      ids); // runs in the background; progress shows in the banner
  return true;
}

Future<void> shareItemsFlow(BuildContext context, List<String> ids) async {
  session.beginShare();
  try {
    await session.vault.shareItems(ids, compat: session.settings.shareCompat);
  } catch (e) {
    if (context.mounted) snack(context, 'Share failed: ${_clean(e)}');
  }
}

Future<bool> moveItemsFlow(BuildContext context, List<String> ids,
    {String? from}) async {
  final dest = await pickFolder(context, title: 'Move to', exclude: from);
  if (dest == null || !context.mounted) return false;
  try {
    final n = await session.vault
        .moveItems(ids, dest, onClash: clashResolver(context));
    if (context.mounted) {
      final name = session.vault.folderById(dest)?.name ?? 'folder';
      snack(context, n == 0 ? 'Nothing moved' : 'Moved ${_files(n)} to $name');
    }
    HapticFeedback.lightImpact();
    return n > 0;
  } catch (e) {
    if (context.mounted) snack(context, 'Move failed: ${_clean(e)}');
    return false;
  }
}

Future<void> renameItemFlow(BuildContext context, VaultItem it) async {
  final name = await promptText(context,
      title: 'Rename', initial: it.name, confirm: 'Save');
  if (name == null) return;
  await session.vault.renameItem(it.id, name);
}

enum ItemAction { open, share, move, rename, restore, delete, select }

/// Long-press menu for one file. Share is always here.
Future<void> showItemMenu(
  BuildContext context,
  VaultItem it, {
  required VoidCallback onOpen,
  required VoidCallback onSelect,
}) async {
  final a = await showGlassSheet<ItemAction>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: Sp.x12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SheetTitle(it.name, subtitle: fmtSize(it.size)),
            SheetRow(
                icon: Icons.ios_share,
                label: 'Share',
                onTap: () => Navigator.pop(ctx, ItemAction.share)),
            SheetRow(
                icon: Icons.drive_file_move_outline,
                label: 'Move to folder',
                onTap: () => Navigator.pop(ctx, ItemAction.move)),
            SheetRow(
                icon: Icons.check_circle_outline,
                label: 'Select',
                onTap: () => Navigator.pop(ctx, ItemAction.select)),
            SheetRow(
                icon: Icons.edit_outlined,
                label: 'Rename',
                onTap: () => Navigator.pop(ctx, ItemAction.rename)),
            SheetRow(
                icon: Icons.unarchive_outlined,
                label: 'Restore to gallery',
                onTap: () => Navigator.pop(ctx, ItemAction.restore)),
            SheetRow(
                icon: Icons.delete_outline,
                label: 'Delete',
                destructive: true,
                onTap: () => Navigator.pop(ctx, ItemAction.delete)),
          ],
        ),
      ),
    ),
  );
  if (a == null || !context.mounted) return;
  switch (a) {
    case ItemAction.open:
      onOpen();
    case ItemAction.share:
      await shareItemsFlow(context, <String>[it.id]);
    case ItemAction.move:
      await moveItemsFlow(context, <String>[it.id], from: it.folder);
    case ItemAction.rename:
      await renameItemFlow(context, it);
    case ItemAction.restore:
      await restoreItemsFlow(context, <String>[it.id]);
    case ItemAction.delete:
      await deleteItemsFlow(context, <String>[it.id]);
    case ItemAction.select:
      onSelect();
  }
}
