import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tictactoe/native.dart';
import 'package:tictactoe/vault/models.dart';
import 'package:tictactoe/vault/vault_controller.dart';

const MethodChannel _ch = MethodChannel('com.lucenq.tictactoe/native');

Map<String, Object?> _item(String c,
        {String name = '',
        String mime = 'image/jpeg',
        String? folder,
        int size = 10,
        String? hash,
        int added = 1}) =>
    <String, Object?>{
      'id': c * 32,
      'name': name.isEmpty ? '$c.jpg' : name,
      'mime': mime,
      'video': mime.startsWith('video/'),
      'size': size,
      'hash': hash ?? 'h$c' * 8,
      'added': added,
      'folder': folder,
      'dur': 0,
    };

Map<String, Object?> _imp(String c,
        {String name = '',
        String mime = 'image/jpeg',
        String type = 'photo',
        int size = 10}) =>
    <String, Object?>{
      'ok': true,
      'uri': 'u-$c',
      'name': name.isEmpty ? '$c.jpg' : name,
      'id': c * 32,
      'mime': mime,
      'type': type,
      'size': size,
      'hash': 'h$c' * 8,
      'dur': 0,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String? index;
  final calls = <String>[];
  var importResults = <List<Object?>>[];
  var restoreFail = <String>{};
  var legacyIndex = '';
  var migrateOk = <String>{};
  var finished = 0;
  var deleted = <String>[];
  var backupResult = <String, Object?>{};
  var importBatches = <List<Object?>>[];

  setUp(() {
    index = null;
    calls.clear();
    importResults = <List<Object?>>[];
    restoreFail = <String>{};
    legacyIndex = '';
    migrateOk = <String>{};
    finished = 0;
    deleted = <String>[];
    importBatches = <List<Object?>>[];
    backupResult = <String, Object?>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_ch, (call) async {
      calls.add(call.method);
      final a = call.arguments is Map
          ? call.arguments as Map<Object?, Object?>
          : <Object?, Object?>{};
      switch (call.method) {
        case 'loadIndex':
          return index;
        case 'saveIndex':
          index = a['json'] as String;
          return true;
        case 'importUris':
          importBatches.add(a['uris'] as List<Object?>);
          return importResults.isEmpty
              ? <Object?>[]
              : importResults.removeAt(0);
        case 'restore':
          return (a['items'] as List<Object?>)
              .map((e) => (e as Map<Object?, Object?>)['id'] as String)
              .where((id) => !restoreFail.contains(id))
              .toList();
        case 'deleteBlobs':
          deleted.addAll((a['ids'] as List<Object?>).cast<String>());
          return true;
        case 'legacyIndex':
          return legacyIndex.isEmpty ? null : legacyIndex;
        case 'migrateBlob':
          return migrateOk.contains((a['id'] as String)[0]);
        case 'finishMigration':
          finished++;
          return true;
        case 'wipeAll':
          index = null;
          return true;
        case 'hashBlob':
          return 'x' * 64;
        case 'backupImport':
          return backupResult;
        case 'getThumb':
          return Uint8List.fromList(List<int>.filled(100, 1));
      }
      return null;
    });
  });

  Map<String, Object?> doc(List<Map<String, Object?>> items,
          [List<Map<String, Object?>> folders = const []]) =>
      <String, Object?>{
        'v': 2,
        'folders': [
          {'id': 'pictures', 'name': 'Pictures', 'created': 0},
          {'id': 'videos', 'name': 'Videos', 'created': 0},
          ...folders,
        ],
        'items': items,
      };

  Future<VaultController> open(List<Map<String, Object?>> items,
      [List<Map<String, Object?>> folders = const []]) async {
    index = jsonEncode(doc(items, folders));
    final v = VaultController();
    await v.unlock();
    return v;
  }

  group('migration of the previous storage format', () {
    test(
        'every file is copied+verified natively, then merged; old data removed only when ALL succeeded',
        () async {
      final v = await open(<Map<String, Object?>>[]);
      legacyIndex = jsonEncode(doc([
        _item('a', folder: 'pictures'),
        _item('b', folder: 'videos', mime: 'video/mp4'),
        _item('c', folder: 'pictures')
      ]));
      migrateOk = {'a', 'b', 'c'};
      final r = await v.migrateLegacy();
      expect(r.migrated, 3);
      expect(r.failed, 0);
      expect(v.items.map((e) => e.id).toSet(), {'a' * 32, 'b' * 32, 'c' * 32});
      expect(finished, 1);
      final saved = jsonDecode(index!) as Map<String, dynamic>;
      expect((saved['items'] as List).length, 3, reason: 'new index written');
      expect(saved['v'], 2);
      // the order matters: index saved BEFORE the old files are removed
      expect(calls.indexOf('saveIndex') < calls.indexOf('finishMigration'),
          isTrue);
    });

    test(
        'a file that fails verification stays in old storage; nothing is removed; re-running resumes',
        () async {
      final v = await open(<Map<String, Object?>>[]);
      legacyIndex = jsonEncode(doc(
          [_item('a', folder: 'pictures'), _item('b', folder: 'pictures')]));
      migrateOk = {'a'};
      var r = await v.migrateLegacy();
      expect((r.migrated, r.failed), (1, 1));
      expect(finished, 0,
          reason:
              'old format must not be removed while a file is still unmigrated');
      expect(v.items.map((e) => e.id), ['a' * 32]);
      migrateOk = {
        'a',
        'b'
      }; // second run after "restart": a is a no-op, b now succeeds
      r = await v.migrateLegacy();
      expect((r.migrated, r.failed), (2, 0));
      expect(finished, 1);
      expect(v.items.length, 2, reason: 'no duplicates after resuming');
    });

    test('items keep name, size, hash, folder through migration (no data loss)',
        () async {
      final v = await open(<Map<String, Object?>>[]);
      legacyIndex = jsonEncode(doc([
        _item('a',
            name: 'Beach 2019.jpg', size: 4242, hash: 'f' * 64, folder: 'f9')
      ], [
        {'id': 'f9', 'name': 'Trips', 'created': 5}
      ]));
      migrateOk = {'a'};
      await v.migrateLegacy();
      final it = v.byId('a' * 32)!;
      expect((it.name, it.size, it.hash, it.folder),
          ('Beach 2019.jpg', 4242, 'f' * 64, 'f9'));
      expect(v.folderById('f9')!.name, 'Trips');
    });
  });

  group('name clashes', () {
    test(
        'import: Replace removes the old file, Keep both renames, Skip deletes the new blob',
        () async {
      final v = await open([_item('a', name: 'x.jpg', folder: 'pictures')]);
      importResults = [
        [_imp('b', name: 'x.jpg')]
      ];
      var rep =
          await v.importUris(['u'], onClash: (_) async => ClashChoice.replace);
      expect(rep.imported, 1);
      expect(v.items.map((e) => e.id), ['b' * 32]);
      expect(deleted, ['a' * 32]);

      importResults = [
        [_imp('c', name: 'x.jpg')]
      ];
      rep =
          await v.importUris(['u'], onClash: (_) async => ClashChoice.keepBoth);
      expect(v.items.map((e) => e.name).toSet(), {'x.jpg', 'x (2).jpg'});

      importResults = [
        [_imp('d', name: 'x.jpg')]
      ];
      deleted.clear();
      rep = await v.importUris(['u'], onClash: (_) async => ClashChoice.skip);
      expect(v.items.length, 2);
      expect(deleted, ['d' * 32]);
    });

    test(
        'move: Replace / Keep both / Skip; moving is index-only (no native file calls)',
        () async {
      final v = await open([
        _item('a', name: 'x.jpg', folder: 'pictures'),
        _item('b', name: 'x.jpg', folder: 'videos'),
        _item('c', name: 'y.jpg', folder: 'pictures'),
        _item('d', name: 'x.jpg', folder: 'pictures'),
      ]);
      calls.clear();
      final n = await v.moveItems(['c' * 32, 'a' * 32], 'videos',
          onClash: (_) async => ClashChoice.keepBoth);
      expect(n, 2);
      expect(v.byId('a' * 32)!.name, 'x (2).jpg');
      expect(
          calls.where(
              (c) => c == 'restore' || c == 'importUris' || c == 'getPhoto'),
          isEmpty);
      final r = await v.moveItems(['d' * 32], 'videos',
          onClash: (_) async => ClashChoice.skip);
      expect(r, 0);
      expect(v.byId('d' * 32)!.folder, 'pictures');
      final rep = await v.moveItems(['d' * 32], 'videos',
          onClash: (_) async => ClashChoice.replace);
      expect(rep, 1);
      expect(v.byId('b' * 32), isNull, reason: 'replaced');
      expect(deleted, ['b' * 32]);
    });

    test('uniqueName picks the first free number and keeps the extension', () {
      expect(uniqueName('a.pdf', {'a.pdf', 'a (2).pdf'}), 'a (3).pdf');
      expect(uniqueName('a.pdf', {'A.PDF'}), 'a (2).pdf');
      expect(uniqueName('README', {'readme'}), 'README (2)');
    });
  });

  group('import', () {
    test('runs in small batches so progress is live and nothing hangs',
        () async {
      final v = await open(<Map<String, Object?>>[]);
      importResults = [
        [for (final c in 'abcd'.split('')) _imp(c)],
        [for (final c in 'efgh'.split('')) _imp(c)],
        [_imp('i')],
      ];
      final rep = await v.importUris([for (var i = 0; i < 9; i++) 'u$i']);
      expect(importBatches.map((b) => b.length), [4, 4, 1]);
      expect(rep.imported, 9);
    });

    test(
        'documents land in a Files folder; photos in Pictures; videos in Videos',
        () async {
      final v = await open(<Map<String, Object?>>[]);
      importResults = [
        [
          _imp('a', name: 'doc.pdf', mime: 'application/pdf', type: 'file'),
          _imp('b'),
          _imp('c', name: 'v.mp4', mime: 'video/mp4', type: 'video'),
        ]
      ];
      await v.importUris(['1', '2', '3']);
      expect(v.byId('a' * 32)!.folder, kFilesFolder);
      expect(v.byId('b' * 32)!.folder, kPicturesFolder);
      expect(v.byId('c' * 32)!.folder, kVideosFolder);
      expect(v.byId('a' * 32)!.kind, FileKind.pdf);
      expect(v.visibleFolders.map((f) => f.id),
          [kPicturesFolder, kVideosFolder, kFilesFolder]);
    });

    test('the Files folder is always there, even when empty', () async {
      final v = await open(<Map<String, Object?>>[]);
      expect(v.visibleFolders.map((f) => f.id),
          [kPicturesFolder, kVideosFolder, kFilesFolder]);
    });
  });

  group('restore to gallery', () {
    test(
        'chunks of at most 8 files, index saved per chunk, failures stay, progress reported',
        () async {
      final ids = [for (var i = 0; i < 20; i++) String.fromCharCode(97 + i)];
      final v = await open([for (final c in ids) _item(c, folder: 'pictures')]);
      restoreFail = {('c' * 32), ('t' * 32)};
      final seen = <int>[];
      v.restore.addListener(() => seen.add(v.restore.value?.done ?? 0));
      calls.clear();
      final r = await v.restoreAll();
      expect((r.restored, r.failed), (18, 2));
      expect(calls.where((c) => c == 'restore').length, 3, reason: '8 + 8 + 4');
      expect(
          calls.where((c) => c == 'saveIndex').length, greaterThanOrEqualTo(3));
      expect(v.items.map((e) => e.id).toSet(), {'c' * 32, 't' * 32},
          reason: 'only unverified files remain');
      expect(v.restore.value!.finished, isTrue);
      expect(seen.last, 18);
    });

    test(
        'a file leaves the vault only after the native side verified its copy (deleteBlobs after restore ok)',
        () async {
      final v = await open([_item('a', folder: 'pictures')]);
      calls.clear();
      await v.restoreItems(['a' * 32]);
      expect(calls.indexOf('restore') < calls.indexOf('deleteBlobs'), isTrue);
    });

    test('byte-heavy files split into more chunks', () async {
      final v = await open([
        for (var i = 0; i < 4; i++)
          _item(String.fromCharCode(97 + i),
              folder: 'pictures', size: 40 * 1024 * 1024)
      ]);
      calls.clear();
      await v.restoreAll();
      expect(calls.where((c) => c == 'restore').length, 2,
          reason: '~48 MB per chunk');
    });

    test('stop keeps everything that was not copied', () async {
      final v = await open([
        for (var i = 0; i < 20; i++)
          _item(String.fromCharCode(97 + i), folder: 'pictures')
      ]);
      final f = v.restoreAll();
      await Future<void>.delayed(Duration.zero);
      v.cancelRestore();
      final r = await f;
      expect(r.restored + v.items.length, 20, reason: 'nothing lost');
      expect(r.restored, lessThan(20));
    });
  });

  group('duplicates', () {
    test(
        'groups by size then SHA-256; same size different hash is not a duplicate; nothing deleted automatically',
        () async {
      final v = await open([
        _item('a', size: 100, hash: 'A' * 64, added: 1),
        _item('b', size: 100, hash: 'A' * 64, added: 2),
        _item('c', size: 100, hash: 'B' * 64, added: 3),
        _item('d', size: 55, hash: 'A' * 64, added: 4),
        _item('e', size: 7, hash: 'C' * 64, added: 5),
        _item('f', size: 7, hash: 'C' * 64, added: 6),
        _item('g', size: 7, hash: 'C' * 64, added: 7),
      ]);
      final g = await v.findDuplicates();
      expect(g.length, 2);
      final sets = g.map((e) => e.items.map((i) => i.id[0]).toList()).toList();
      expect(
          sets,
          containsAll([
            ['a', 'b'],
            ['e', 'f', 'g']
          ]));
      expect(v.items.length, 7,
          reason: 'the user confirms deletion; finding never deletes');
    });

    test('a file with no stored hash gets one computed natively', () async {
      final v = await open(
          [_item('a', size: 9, hash: ''), _item('b', size: 9, hash: '')]);
      final g = await v.findDuplicates();
      expect(g.length, 1);
      expect(calls.where((c) => c == 'hashBlob').length, 2);
    });
  });

  group('encrypted backup import', () {
    test(
        'imports are verified against the hash recorded in the backup index; mismatches are discarded',
        () async {
      final v = await open(<Map<String, Object?>>[]);
      backupResult = {
        'index': jsonEncode(doc([
          _item('a', folder: 'pictures', hash: 'H' * 64),
          _item('b', folder: 'pictures', hash: 'G' * 64)
        ])),
        'hashes': {'a' * 32: 'H' * 64, 'b' * 32: 'tampered'},
        'skipped': <Object?>[],
      };
      final r = await v.importBackup('content://x', 'pass');
      expect((r.imported, r.failed), (1, 1));
      expect(v.byId('a' * 32), isNotNull);
      expect(v.byId('b' * 32), isNull);
      expect(deleted, ['b' * 32],
          reason: 'the unverified blob is removed again');
    });
  });

  group('caches live in RAM only and are wiped', () {
    test('thumbnail cache is bounded by bytes (LRU) and cleared on lock',
        () async {
      ThumbCache.clear();
      final v = await open([
        for (var i = 0; i < 5; i++)
          _item(String.fromCharCode(97 + i), folder: 'pictures')
      ]);
      for (final it in v.items) {
        await ThumbCache.load(it.id, it.mime);
      }
      expect(ThumbCache.cachedCount, 5);
      expect(ThumbCache.cachedBytes, 500);
      expect(ThumbCache.maxBytes, lessThanOrEqualTo(32 * 1024 * 1024));
      v.lock();
      expect(ThumbCache.cachedCount, 0);
      expect(ThumbCache.cachedBytes, 0);
      expect(v.items, isEmpty);
    });

    test(
        'a thumbnail request queued before lock never repopulates the cache afterwards',
        () async {
      ThumbCache.clear();
      final v = await open([_item('a', folder: 'pictures')]);
      final f = ThumbCache.load('a' * 32, 'image/jpeg');
      v.lock();
      await f;
      expect(ThumbCache.has('a' * 32), isFalse);
    });
  });

  group('decoy profile', () {
    test(
        'unlock(profile: decoy) marks the controller; a locked controller forgets everything',
        () async {
      index = jsonEncode(doc([_item('a', folder: 'pictures')]));
      final v = VaultController();
      await v.unlock(profile: 'decoy');
      expect(v.isDecoy, isTrue);
      v.lock();
      expect(v.unlocked, isFalse);
      expect(v.items, isEmpty);
    });
  });

  test('wipe leaves the default folders so the vault is usable again',
      () async {
    final v = await open([_item('a', folder: 'pictures')]);
    await v.wipe();
    expect(v.items, isEmpty);
    expect(v.folders.map((f) => f.id),
        containsAll([kPicturesFolder, kVideosFolder]));
  });
}
