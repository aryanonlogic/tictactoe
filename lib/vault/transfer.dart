import 'models.dart';
import 'vault_controller.dart';

/// Dart side of the vault export / import: manifest model, import planning (folders, name clashes, hash skipping),
/// passphrase strength and user-facing messages. The heavy streaming is native (Transfer.kt).
class BFolder {
  const BFolder(this.id, this.name, this.created);
  final String id;
  final String name;
  final int created;
}

class BItem {
  const BItem({
    required this.id,
    required this.folder,
    required this.name,
    required this.mime,
    required this.size,
    required this.added,
    required this.dur,
    required this.video,
    required this.hash,
  });
  final String id;
  final String folder;
  final String name;
  final String mime;
  final int size;
  final int added;
  final int dur;
  final bool video;
  final String hash;
}

class BackupManifest {
  const BackupManifest(
      this.folders, this.items, this.total, this.available, this.parts);
  final List<BFolder> folders;
  final List<BItem> items;
  final int total;
  final int available;
  final int parts;

  int get itemBytes => items.fold<int>(0, (a, e) => a + e.size);

  factory BackupManifest.fromMap(Map<String, dynamic> m) => BackupManifest(
        ((m['folders'] as List?) ?? const <Object?>[])
            .map((e) => e as Map)
            .map((e) => BFolder(e['id'] as String, e['name'] as String,
                (e['created'] as num).toInt()))
            .toList(),
        ((m['items'] as List?) ?? const <Object?>[])
            .map((e) => e as Map)
            .map((e) => BItem(
                  id: e['id'] as String,
                  folder: e['folder'] as String,
                  name: e['name'] as String,
                  mime: e['mime'] as String,
                  size: (e['size'] as num).toInt(),
                  added: (e['added'] as num).toInt(),
                  dur: (e['dur'] as num).toInt(),
                  video: e['video'] == true,
                  hash: e['hash'] as String,
                ))
            .toList(),
        (m['total'] as num?)?.toInt() ?? 0,
        (m['available'] as num?)?.toInt() ?? 0,
        (m['parts'] as num?)?.toInt() ?? 0,
      );

  /// Free space needed to restore [bytes] (copy + verification slack), mirrors the native check.
  static int needed(int bytes) => bytes + bytes ~/ 32 + 64 * 1024 * 1024;
}

class ImportPlan {
  final Set<String> ids = <String>{};
  final Map<String, String> names = <String, String>{};
  final Map<String, String> folderOf = <String, String>{};
  final Map<String, String> replaces =
      <String, String>{}; // backup item id -> vault item id to replace
  final Map<String, String> newFolders =
      <String, String>{}; // vault folder id -> name to create
  int skippedExisting = 0;
  int skippedClash = 0;
  int bytes = 0;
}

Future<ImportPlan> buildImportPlan(
  VaultController v,
  BackupManifest m, {
  required bool skipExisting,
  ClashResolver? onClash,
}) async {
  final plan = ImportPlan();
  final folderFor = <String, String>{};
  final taken = <String, Set<String>>{};
  final known = v.items.map((e) => e.hash).toSet();
  Set<String> namesIn(String f) => taken.putIfAbsent(
      f,
      () => v.items
          .where((e) => e.folder == f)
          .map((e) => e.name.toLowerCase())
          .toSet());

  String resolveFolder(String bid) {
    return folderFor.putIfAbsent(bid, () {
      if (isBuiltinFolder(bid)) return bid;
      final name =
          m.folders.where((f) => f.id == bid).map((f) => f.name).firstOrNull ??
              bid;
      for (final f in v.folders) {
        if (f.name.toLowerCase() == name.toLowerCase()) return f.id;
      }
      var id = bid;
      if (v.folderById(id) != null || plan.newFolders.containsKey(id)) {
        id =
            'f${DateTime.now().microsecondsSinceEpoch}${plan.newFolders.length}';
      }
      plan.newFolders[id] = name;
      return id;
    });
  }

  for (final it in m.items) {
    if (skipExisting && it.hash.length == 64 && known.contains(it.hash)) {
      plan.skippedExisting++;
      continue;
    }
    final folder = resolveFolder(it.folder);
    var name = it.name;
    final used = namesIn(folder);
    if (used.contains(name.toLowerCase())) {
      final existing = v.items
          .where((e) =>
              e.folder == folder && e.name.toLowerCase() == name.toLowerCase())
          .firstOrNull;
      final choice =
          onClash == null ? ClashChoice.keepBoth : await onClash(name);
      if (choice == ClashChoice.skip) {
        plan.skippedClash++;
        continue;
      }
      if (choice == ClashChoice.replace &&
          existing != null &&
          !plan.replaces.containsValue(existing.id)) {
        plan.replaces[it.id] = existing.id;
      } else {
        name = uniqueName(name, used);
      }
    }
    used.add(name.toLowerCase());
    plan.ids.add(it.id);
    plan.names[it.id] = name;
    plan.folderOf[it.id] = folder;
    plan.bytes += it.size;
  }
  return plan;
}

/// 0..4, identical to Tx.passStrength in Kotlin.
int passStrength(String p) {
  var s = 0;
  if (p.length >= 8) s++;
  if (p.length >= 12) s++;
  if (RegExp(r'\d').hasMatch(p) && RegExp(r'[A-Za-zÀ-￿]').hasMatch(p)) s++;
  if (RegExp(r'[^A-Za-z0-9À-￿]').hasMatch(p) ||
      (RegExp(r'[A-Z]').hasMatch(p) && RegExp(r'[a-z]').hasMatch(p))) {
    s++;
  }
  return s;
}

String strengthLabel(int s) => switch (s) {
      0 => 'Too short',
      1 => 'Weak',
      2 => 'Fair',
      3 => 'Good',
      _ => 'Strong'
    };

String fmtEta(int sec) {
  if (sec <= 0) return '—';
  if (sec < 60) return '${sec}s';
  if (sec < 3600) return '${sec ~/ 60}m ${sec % 60}s';
  return '${sec ~/ 3600}h ${(sec % 3600) ~/ 60}m';
}

/// Clear messages that never leak details (wrong passphrase and tampering read the same on purpose).
String transferMessage(String code) => switch (code) {
      'AUTH' =>
        'Wrong passphrase, or the backup is damaged or has been changed.',
      'FORMAT' => 'These files are not a vault backup.',
      'MISSING' => 'A part of the backup is missing.',
      'FOREIGN' => 'A part belongs to a different backup.',
      'ORDER' => 'The parts are out of order.',
      'SPACE' => 'Not enough free space on this phone for the backup.',
      'DEST_FULL' => 'The destination is full. Free some space, then resume.',
      'WRITE' => 'Couldn’t write to the destination. Check it, then resume.',
      'SOURCE' =>
        'A file in the vault failed its integrity check, so the export stopped.',
      'CANCELLED' => 'Cancelled. Nothing was changed.',
      _ => 'Something went wrong. Nothing in your vault was changed.',
    };
