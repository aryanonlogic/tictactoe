import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../native.dart';
import 'models.dart';
import 'transfer.dart';

/// Progress of the background restore-to-gallery job.
class RestoreProgress {
  const RestoreProgress(
      {required this.done,
      required this.failed,
      required this.total,
      this.finished = false});
  final int done;
  final int failed;
  final int total;
  final bool finished;
  double get fraction => total == 0 ? 1 : (done + failed) / total;
}

typedef ClashResolver = Future<ClashChoice> Function(String name);

class VaultController extends ChangeNotifier {
  List<VaultItem> items = <VaultItem>[];
  List<VaultFolder> folders = <VaultFolder>[];
  bool unlocked = false;
  bool _loaded = false;

  /// 'real' or 'decoy': which vault the PIN opened. Everything below operates on that vault only.
  String profile = 'real';

  /// Non-null while a short blocking operation runs; the UI shows a scrim.
  String? busy;
  double? busyProgress;
  String _baseBusy = '';

  /// Background restore job (non-blocking). Null when idle.
  final ValueNotifier<RestoreProgress?> restore =
      ValueNotifier<RestoreProgress?>(null);
  bool _cancelRestore = false;
  int _restoreRun = 0;

  /// Bumped whenever caches must be dropped (lock, background).
  int cacheEpoch = 0;

  bool get isDecoy => profile == 'decoy';

  /// Test hook: puts the controller in an unlocked, loaded state with the given data.
  @visibleForTesting
  void debugSeed(List<VaultItem> its, List<VaultFolder> fs) {
    items = its;
    folders = fs;
    _loaded = true;
    unlocked = true;
  }

  // ---------- lifecycle ----------
  Future<void> unlock({String profile = 'real'}) async {
    this.profile = profile;
    await _load();
    unlocked = true;
    notifyListeners();
  }

  void lock() {
    if (!unlocked && !_loaded) return;
    unlocked = false;
    _cancelRestore = true;
    _scrub();
    notifyListeners();
  }

  void _scrub() {
    _loaded = false;
    items = <VaultItem>[];
    folders = <VaultFolder>[];
    busy = null;
    busyProgress = null;
    cacheEpoch++;
    ThumbCache.clear();
    PhotoCache.clear();
  }

  Future<void> _load() async {
    final raw = await Native.loadIndex();
    var fs = <VaultFolder>[];
    var its = <VaultItem>[];
    if (raw != null && raw.isNotEmpty) {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      fs = ((m['folders'] as List?) ?? <dynamic>[])
          .map((e) => VaultFolder.fromJson(e as Map<String, dynamic>))
          .toList();
      its = ((m['items'] as List?) ?? <dynamic>[])
          .map((e) => VaultItem.fromJson(e as Map<String, dynamic>))
          .toList();
    }
    var changed = false;
    if (!fs.any((f) => f.id == kPicturesFolder)) {
      fs.add(VaultFolder(id: kPicturesFolder, name: 'Pictures', created: 0));
      changed = true;
    }
    if (!fs.any((f) => f.id == kVideosFolder)) {
      fs.add(VaultFolder(id: kVideosFolder, name: 'Videos', created: 0));
      changed = true;
    }
    // The Files folder always exists (added next to existing data; nothing is moved or rewritten).
    if (!fs.any((f) => f.id == kFilesFolder)) {
      _ensureFilesFolder(fs);
      changed = true;
    }
    for (final it in its) {
      if (it.folder == null || !fs.any((f) => f.id == it.folder)) {
        if (it.kind != FileKind.image && it.kind != FileKind.video) {
          _ensureFilesFolder(fs);
        }
        it.folder = defaultFolderFor(it);
        changed = true;
      }
    }
    folders = fs;
    items = its;
    _loaded = true;
    if (changed) await _save();
    // Only ever clean up after an index was read successfully, so a read error can never wipe files.
    if (raw != null) {
      await Native.cleanupOrphans(items.map((e) => e.id).toList());
    }
  }

  void _ensureFilesFolder(List<VaultFolder> fs) {
    if (!fs.any((f) => f.id == kFilesFolder)) {
      fs.add(VaultFolder(id: kFilesFolder, name: 'Files', created: 0));
    }
  }

  Future<void> _ensureLoaded() async {
    if (!_loaded) await _load();
  }

  Future<void> _save() => Native.saveIndex(jsonEncode(<String, dynamic>{
        'v': 2,
        'folders': folders.map((e) => e.toJson()).toList(),
        'items': items.map((e) => e.toJson()).toList(),
      }));

  void _scrubIfLocked() {
    if (!unlocked) _scrub();
  }

  Future<T> _withBusy<T>(String label, Future<T> Function() f) async {
    busy = label;
    _baseBusy = label;
    busyProgress = null;
    notifyListeners();
    try {
      return await f();
    } finally {
      busy = null;
      busyProgress = null;
      notifyListeners();
    }
  }

  /// Progress pushed from the native side (backup export / import).
  void progressTick(int done, int total) {
    if (busy == null) return;
    busyProgress = total > 0 ? done / total : null;
    busy = total > 0 ? '$_baseBusy $done of $total' : '$_baseBusy $done';
    notifyListeners();
  }

  void _progress(String label, double? p) {
    busy = label;
    busyProgress = p;
    notifyListeners();
  }

  // ---------- migration from the previous storage format ----------
  /// Copies every file of the old format into the new one, verifying each copy by hash before the old file is removed.
  /// Resumable: running it again after an interruption continues where it stopped. Returns (migrated, failed).
  Future<({int migrated, int failed})> migrateLegacy() async {
    final raw = await Native.legacyIndex();
    if (raw == null || raw.isEmpty) {
      await Native.finishMigration();
      return (migrated: 0, failed: 0);
    }
    await _ensureLoaded();
    final m = jsonDecode(raw) as Map<String, dynamic>;
    final legacyItems = ((m['items'] as List?) ?? <dynamic>[])
        .map((e) => VaultItem.fromJson(e as Map<String, dynamic>))
        .toList();
    final legacyFolders = ((m['folders'] as List?) ?? <dynamic>[])
        .map((e) => VaultFolder.fromJson(e as Map<String, dynamic>))
        .toList();
    var ok = 0;
    var bad = 0;
    for (var i = 0; i < legacyItems.length; i++) {
      final it = legacyItems[i];
      _progress('Upgrading storage ${i + 1} of ${legacyItems.length}…',
          legacyItems.isEmpty ? null : i / legacyItems.length);
      var good = false;
      try {
        good = await Native.migrateBlob(it.id, it.hash);
      } catch (_) {
        good = false;
      }
      if (good) {
        ok++;
        if (byId(it.id) == null) items.add(it);
      } else {
        bad++;
      }
    }
    for (final f in legacyFolders) {
      if (folderById(f.id) == null) folders.add(f);
    }
    for (final it in items) {
      if (it.folder == null || folderById(it.folder) == null) {
        if (it.kind != FileKind.image && it.kind != FileKind.video) {
          _ensureFilesFolder(folders);
        }
        it.folder = defaultFolderFor(it);
      }
    }
    await _save();
    if (bad == 0) await Native.finishMigration();
    busy = null;
    busyProgress = null;
    notifyListeners();
    return (migrated: ok, failed: bad);
  }

  // ---------- queries ----------
  List<VaultItem> itemsIn(String? folderId) {
    final l = folderId == null
        ? List<VaultItem>.of(items)
        : items.where((e) => e.folder == folderId).toList();
    l.sort((a, b) => b.added.compareTo(a.added));
    return l;
  }

  int countIn(String folderId) =>
      items.where((e) => e.folder == folderId).length;

  /// Folders for display: built-ins first, then by name. The empty "Files" folder stays hidden until used.
  List<VaultFolder> get visibleFolders {
    final l = folders.where((f) => true).toList();
    int rank(VaultFolder f) => switch (f.id) {
          kPicturesFolder => 0,
          kVideosFolder => 1,
          kFilesFolder => 2,
          _ => 3
        };
    l.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return l;
  }

  /// Every non-media file (PDF, documents, anything else), wherever it was filed.
  List<VaultItem> get documents => items
      .where((e) => e.kind == FileKind.pdf || e.kind == FileKind.other)
      .toList();

  int get vaultBytes => items.fold<int>(0, (a, e) => a + e.size);

  /// Custom folders (the built-in Photos / Videos / Files are shown as hero tiles).
  List<VaultFolder> get customFolders =>
      visibleFolders.where((f) => !isBuiltinFolder(f.id)).toList();

  VaultItem? byId(String id) {
    for (final e in items) {
      if (e.id == id) return e;
    }
    return null;
  }

  VaultFolder? folderById(String? id) {
    if (id == null) return null;
    for (final e in folders) {
      if (e.id == id) return e;
    }
    return null;
  }

  VaultItem? _clash(String folder, String name, {String? exceptId}) {
    final n = name.toLowerCase();
    for (final e in items) {
      if (e.folder == folder && e.id != exceptId && e.name.toLowerCase() == n) {
        return e;
      }
    }
    return null;
  }

  Set<String> _names(String folder) =>
      items.where((e) => e.folder == folder).map((e) => e.name).toSet();

  // ---------- import ----------
  /// Imports [uris] in small batches (so progress is live and nothing hangs). A name clash in the target folder is
  /// resolved through [onClash] (Replace / Keep both / Skip); without it both are kept.
  Future<ImportReport> importUris(List<String> uris,
      {String? folderId, ClashResolver? onClash}) {
    return _withBusy(
        'Importing ${uris.length} file${uris.length == 1 ? '' : 's'}…',
        () async {
      await _ensureLoaded();
      final report = ImportReport();
      const batch = 4;
      final results = <Map<dynamic, dynamic>>[];
      final known = items.map((e) => e.hash).toList();
      for (var i = 0; i < uris.length; i += batch) {
        final part =
            uris.sublist(i, i + batch > uris.length ? uris.length : i + batch);
        _progress('Importing ${i + 1}–${i + part.length} of ${uris.length}…',
            i / uris.length);
        final res = await Native.importUris(part, known);
        for (final m in res) {
          if (m['ok'] == true) known.add(m['hash'] as String);
        }
        results.addAll(res);
        if (!unlocked) break;
      }
      // The vault may have been locked while Kotlin worked; reload the on-disk index before merging.
      await _ensureLoaded();
      final now = DateTime.now().millisecondsSinceEpoch;
      var n = 0;
      final dropped = <String>[];
      var all = ClashChoice.keepBoth;
      var haveAll = false;
      for (final m in results) {
        if (m['ok'] == true) {
          final item = VaultItem(
            id: m['id'] as String,
            name: (m['name'] as String?) ?? 'file',
            mime: m['mime'] as String,
            isVideo: m['type'] == 'video',
            size: (m['size'] as num).toInt(),
            hash: m['hash'] as String,
            added: now + n++,
            durMs: (m['dur'] as num?)?.toInt() ?? 0,
          );
          if (folderId == null &&
              item.kind != FileKind.image &&
              item.kind != FileKind.video) {
            _ensureFilesFolder(folders);
          }
          item.folder = folderId ?? defaultFolderFor(item);
          final existing = _clash(item.folder!, item.name);
          if (existing != null) {
            var choice = all;
            if (!haveAll) {
              choice = onClash == null
                  ? ClashChoice.keepBoth
                  : await onClash(item.name);
            }
            switch (choice) {
              case ClashChoice.skip:
                dropped.add(item.id);
                report.duplicates++;
                continue;
              case ClashChoice.replace:
                items.remove(existing);
                dropped.add(existing.id);
              case ClashChoice.keepBoth:
                item.name = uniqueName(item.name, _names(item.folder!));
            }
          }
          items.add(item);
          report.imported++;
          report.verifiedSources.add(m['uri'] as String);
        } else if (m['dup'] == true) {
          report.duplicates++;
        } else {
          report.errors
              .add('${m['name'] ?? 'file'}: ${m['error'] ?? 'unknown error'}');
        }
      }
      if (report.imported > 0 || dropped.isNotEmpty) await _save();
      if (dropped.isNotEmpty) await Native.deleteBlobs(dropped);
      _scrubIfLocked();
      return report;
    });
  }

  // ---------- folders ----------
  String? validateFolderName(String name, {String? exceptId}) {
    final t = name.trim();
    if (t.isEmpty) return 'Name can’t be empty';
    final clash = folders.any(
        (f) => f.id != exceptId && f.name.toLowerCase() == t.toLowerCase());
    return clash ? 'A folder with that name already exists' : null;
  }

  Future<VaultFolder> createFolder(String name) async {
    await _ensureLoaded();
    final f = VaultFolder(
      id: 'f${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim(),
      created: DateTime.now().millisecondsSinceEpoch,
    );
    folders.add(f);
    await _save();
    notifyListeners();
    return f;
  }

  Future<void> renameFolder(String id, String name) async {
    await _ensureLoaded();
    final f = folderById(id);
    if (f == null || isBuiltinFolder(id)) return;
    f.name = name.trim();
    await _save();
    notifyListeners();
  }

  /// Removes the folder. With [deleteFiles] its files are deleted too, otherwise they move back to the library.
  Future<void> deleteFolder(String id, {required bool deleteFiles}) {
    return _withBusy('Deleting folder…', () async {
      if (isBuiltinFolder(id)) return;
      await _ensureLoaded();
      final inside = items.where((e) => e.folder == id).toList();
      if (deleteFiles) {
        items.removeWhere((e) => e.folder == id);
      } else {
        for (final e in inside) {
          if (e.kind != FileKind.image && e.kind != FileKind.video) {
            _ensureFilesFolder(folders);
          }
          e.folder = defaultFolderFor(e);
        }
      }
      folders.removeWhere((f) => f.id == id);
      await _save();
      if (deleteFiles && inside.isNotEmpty) {
        await Native.deleteBlobs(inside.map((e) => e.id).toList());
      }
      _scrubIfLocked();
    });
  }

  // ---------- items ----------
  /// Index-only move (instant). Name clashes in the target folder go through [onClash].
  /// Returns how many files actually moved.
  Future<int> moveItems(List<String> ids, String folderId,
      {ClashResolver? onClash}) async {
    await _ensureLoaded();
    var moved = 0;
    final toDelete = <String>[];
    var all = ClashChoice.keepBoth;
    for (final id in ids) {
      final it = byId(id);
      if (it == null || it.folder == folderId) continue;
      final existing = _clash(folderId, it.name);
      if (existing != null) {
        final choice = onClash == null ? all : await onClash(it.name);
        if (choice == ClashChoice.skip) continue;
        if (choice == ClashChoice.replace) {
          items.remove(existing);
          toDelete.add(existing.id);
        } else {
          it.name = uniqueName(it.name, _names(folderId));
        }
      }
      it.folder = folderId;
      moved++;
    }
    await _save();
    if (toDelete.isNotEmpty) await Native.deleteBlobs(toDelete);
    notifyListeners();
    return moved;
  }

  Future<void> renameItem(String id, String name) async {
    await _ensureLoaded();
    final it = byId(id);
    if (it == null) return;
    it.name = name.trim();
    await _save();
    notifyListeners();
  }

  Future<void> deleteItems(List<String> ids) {
    return _withBusy('Deleting…', () async {
      await _ensureLoaded();
      final set = ids.toSet();
      items.removeWhere((e) => set.contains(e.id));
      await _save(); // index first: a crash afterwards only leaves orphan blobs, which are cleaned up
      await Native.deleteBlobs(ids);
      _scrubIfLocked();
    });
  }

  // ---------- restore to the gallery (background, chunked, verified) ----------
  bool get restoring => restore.value != null && !(restore.value!.finished);

  void cancelRestore() => _cancelRestore = true;

  /// Copies files to the public gallery in chunks (at most 8 files or ~48 MB each), off the UI. Each file is
  /// removed from the vault only after the native side verified the copy by SHA-256; the index is saved after
  /// every chunk, so stopping at any point loses nothing. The UI stays usable: watch [restore] for progress.
  Future<({int restored, int failed})> restoreItems(List<String> ids) async {
    if (restoring) return (restored: 0, failed: 0);
    await _ensureLoaded();
    final run = ++_restoreRun;
    _cancelRestore = false;
    final all = ids.where((id) => byId(id) != null).toList();
    var done = 0;
    var failed = 0;
    restore.value = RestoreProgress(done: 0, failed: 0, total: all.length);
    var i = 0;
    while (i < all.length && !_cancelRestore && unlocked) {
      final chunk = <String>[];
      var bytes = 0;
      while (i < all.length &&
          chunk.length < 8 &&
          (chunk.isEmpty || bytes < 48 * 1024 * 1024)) {
        final it = byId(all[i]);
        if (it != null) {
          chunk.add(it.id);
          bytes += it.size;
        }
        i++;
      }
      final payload = <Map<String, String>>[
        for (final id in chunk)
          {
            'id': id,
            'name': byId(id)!.name,
            'mime': byId(id)!.mime,
            'hash': byId(id)!.hash
          },
      ];
      List<String> ok;
      try {
        ok = await Native.restore(payload);
      } catch (_) {
        ok = <String>[];
      }
      if (!unlocked) break;
      if (ok.isNotEmpty) {
        final set = ok.toSet();
        items.removeWhere((e) => set.contains(e.id));
        await _save();
        await Native.deleteBlobs(ok);
      }
      done += ok.length;
      failed += chunk.length - ok.length;
      if (run == _restoreRun) {
        restore.value =
            RestoreProgress(done: done, failed: failed, total: all.length);
      }
      notifyListeners();
      await Future<void>.delayed(
          Duration.zero); // let the UI breathe between chunks
    }
    if (run == _restoreRun) {
      restore.value = RestoreProgress(
          done: done, failed: failed, total: all.length, finished: true);
    }
    _scrubIfLocked();
    return (restored: done, failed: failed);
  }

  Future<({int restored, int failed})> restoreAll() =>
      restoreItems(items.map((e) => e.id).toList());

  void dismissRestore() => restore.value = null;

  // ---------- duplicates ----------
  /// Groups by size first (cheap), then confirms with the SHA-256 stored in the encrypted index
  /// (computed natively for any file that has none). Nothing is deleted here: the user confirms.
  Future<List<DupGroup>> findDuplicates() async {
    await _ensureLoaded();
    final bySize = <int, List<VaultItem>>{};
    for (final it in items) {
      bySize.putIfAbsent(it.size, () => <VaultItem>[]).add(it);
    }
    final groups = <DupGroup>[];
    for (final e in bySize.entries) {
      if (e.value.length < 2) continue;
      final byHash = <String, List<VaultItem>>{};
      for (final it in e.value) {
        var h = it.hash;
        if (h.length != 64) {
          try {
            h = (await Native.hashBlob(it.id)) ?? h;
          } catch (_) {}
        }
        byHash.putIfAbsent(h, () => <VaultItem>[]).add(it);
      }
      for (final g in byHash.entries) {
        if (g.value.length > 1) {
          g.value.sort((a, b) => a.added.compareTo(b.added));
          groups.add(DupGroup(g.key, e.key, g.value));
        }
      }
    }
    groups.sort(
        (a, b) => (b.size * b.items.length).compareTo(a.size * a.items.length));
    return groups;
  }

  // ---------- sharing out ----------
  Future<void> shareItems(List<String> ids, {bool compat = false}) async {
    final payload = <Map<String, String>>[];
    for (final id in ids) {
      final it = byId(id);
      if (it != null) {
        payload.add({'id': it.id, 'name': it.name, 'mime': it.mime});
      }
    }
    if (payload.isNotEmpty) await Native.share(payload, compat: compat);
  }

  // ---------- backup ----------
  /// Merges a backup into this vault. Every imported file is re-verified against the hash recorded in the backup index.
  Future<({int imported, int skipped, int failed})> importBackup(
      String uri, String pass) {
    return _withBusy('Restoring backup…', () async {
      await _ensureLoaded();
      final r = await Native.backupImport(uri, pass);
      await _ensureLoaded();
      final m = jsonDecode(r.indexJson) as Map<String, dynamic>;
      final bFolders = ((m['folders'] as List?) ?? <dynamic>[])
          .map((e) => VaultFolder.fromJson(e as Map<String, dynamic>))
          .toList();
      final bItems = ((m['items'] as List?) ?? <dynamic>[])
          .map((e) => VaultItem.fromJson(e as Map<String, dynamic>))
          .toList();
      var imported = 0;
      var failed = 0;
      final bad = <String>[];
      for (final it in bItems) {
        final got = r.hashes[it.id];
        if (got == null) {
          continue; // already present (skipped) or not in the file
        }
        if (got != it.hash || byId(it.id) != null) {
          bad.add(it.id);
          failed++;
          continue;
        }
        if (folderById(it.folder) == null) {
          final f = bFolders.where((x) => x.id == it.folder).firstOrNull;
          if (f != null) {
            folders.add(f);
          } else {
            if (it.kind != FileKind.image && it.kind != FileKind.video) {
              _ensureFilesFolder(folders);
            }
            it.folder = defaultFolderFor(it);
            if (folderById(it.folder) == null) {
              folders.add(
                  VaultFolder(id: it.folder!, name: it.folder!, created: 0));
            }
          }
        }
        items.add(it);
        imported++;
      }
      // blobs that arrived without a matching index entry or failed verification must not stay behind
      final stray = r.hashes.keys.where((id) => byId(id) == null).toList();
      await _save();
      if (stray.isNotEmpty) await Native.deleteBlobs(stray);
      _scrubIfLocked();
      return (imported: imported, skipped: r.skipped.length, failed: failed);
    });
  }

  /// Adds the files a finished native import wrote (vault ids in [results]) to the index, with the planned names and
  /// folders; replaced files are removed. Original timestamps are kept. Returns (imported, replaced).
  Future<({int imported, int replaced})> applyTransferImport(BackupManifest m,
      ImportPlan plan, List<Map<dynamic, dynamic>> results) async {
    await _ensureLoaded();
    for (final e in plan.newFolders.entries) {
      if (folderById(e.key) == null) {
        folders.add(VaultFolder(
            id: e.key,
            name: e.value,
            created: DateTime.now().millisecondsSinceEpoch));
      }
    }
    var imported = 0;
    final toDelete = <String>[];
    final byId = {for (final b in m.items) b.id: b};
    for (final r in results) {
      final b = byId[r['mid']];
      final vid = r['id'] as String;
      if (b == null ||
          byId[r['mid']] == null ||
          !plan.ids.contains(b.id) ||
          this.byId(vid) != null) {
        continue;
      }
      final folder = plan.folderOf[b.id]!;
      if (folderById(folder) == null) {
        if (isBuiltinFolder(folder)) {
          folders.add(VaultFolder(
              id: folder,
              name: folder == kFilesFolder
                  ? 'Files'
                  : (folder == kVideosFolder ? 'Videos' : 'Pictures'),
              created: 0));
        } else {
          folders.add(VaultFolder(id: folder, name: folder, created: 0));
        }
      }
      final old = plan.replaces[b.id];
      if (old != null) {
        items.removeWhere((e) => e.id == old);
        toDelete.add(old);
      }
      items.add(VaultItem(
        id: vid,
        name: plan.names[b.id] ?? b.name,
        mime: b.mime,
        isVideo: b.video,
        size: (r['size'] as num).toInt(),
        hash: (r['hash'] as String?) ?? b.hash,
        added: b.added,
        folder: folder,
        durMs: b.dur,
      ));
      imported++;
    }
    await _save();
    if (toDelete.isNotEmpty) await Native.deleteBlobs(toDelete);
    notifyListeners();
    return (imported: imported, replaced: toDelete.length);
  }

  Future<void> wipe() {
    return _withBusy('Clearing vault…', () async {
      await Native.wipeAll();
      ThumbCache.clear();
      PhotoCache.clear();
      _loaded = false;
      await _load();
    });
  }
}
