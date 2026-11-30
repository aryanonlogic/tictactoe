import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tictactoe/vault/models.dart';
import 'package:tictactoe/vault/transfer.dart';
import 'package:tictactoe/vault/vault_controller.dart';

const MethodChannel _ch = MethodChannel('com.lucenq.tictactoe/native');

Map<String, Object?> _item(String c, String name, String folder,
        {String? hash, int added = 1}) =>
    <String, Object?>{
      'id': c * 32,
      'name': name,
      'mime': 'image/jpeg',
      'video': false,
      'size': 10,
      'hash': hash ?? c * 64,
      'added': added,
      'folder': folder,
      'dur': 0,
    };

BItem _b(String id, String name, String folder,
        {String? hash, int added = 100, int size = 5}) =>
    BItem(
        id: id,
        folder: folder,
        name: name,
        mime: 'image/jpeg',
        size: size,
        added: added,
        dur: 0,
        video: false,
        hash: hash ?? id.padRight(64, 'z'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  String? index;
  var deleted = <String>[];

  setUp(() {
    deleted = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_ch, (call) async {
      final a = call.arguments is Map
          ? call.arguments as Map<Object?, Object?>
          : <Object?, Object?>{};
      switch (call.method) {
        case 'loadIndex':
          return index;
        case 'saveIndex':
          index = a['json'] as String;
          return true;
        case 'deleteBlobs':
          deleted.addAll((a['ids'] as List<Object?>).cast<String>());
          return true;
      }
      return null;
    });
  });

  Future<VaultController> vault(List<Map<String, Object?>> items,
      [List<Map<String, Object?>> folders = const []]) async {
    index = jsonEncode({
      'v': 2,
      'folders': [
        {'id': 'pictures', 'name': 'Pictures', 'created': 0},
        {'id': 'videos', 'name': 'Videos', 'created': 0},
        ...folders,
      ],
      'items': items,
    });
    final v = VaultController();
    await v.unlock();
    return v;
  }

  BackupManifest manifest(List<BItem> items, List<BFolder> folders) =>
      BackupManifest(folders, items, 1000, 1 << 40, 3);

  test('passphrase strength matches the native implementation', () {
    expect(
        [
          'a',
          'abc',
          'abcdefgh',
          'abcdefgh1234',
          'Abcdefgh1234',
          'Abcdefgh1234!'
        ].map(passStrength).toList(),
        [0, 0, 1, 3, 4, 4]);
    expect(strengthLabel(0), 'Too short');
    expect(strengthLabel(4), 'Strong');
  });

  test('wrong passphrase and tampering read the same, with no internal detail',
      () {
    expect(transferMessage('AUTH'),
        contains('Wrong passphrase, or the backup is damaged'));
    for (final c in [
      'AUTH',
      'FORMAT',
      'MISSING',
      'FOREIGN',
      'ORDER',
      'SPACE',
      'DEST_FULL',
      'WRITE',
      'SOURCE',
      'CANCELLED',
      'whatever'
    ]) {
      expect(transferMessage(c), isNot(contains('chunk')));
      expect(transferMessage(c), isNot(contains('byte')));
      expect(transferMessage(c).isNotEmpty, isTrue);
    }
    expect(fmtEta(0), '—');
    expect(fmtEta(75), '1m 15s');
    expect(fmtEta(3700), '1h 1m');
  });

  test(
      'plan: folders map by id (built-in) or name, new folders are created, tree is the same',
      () async {
    final v = await vault([], [
      {'id': 'f1', 'name': 'Trips', 'created': 5}
    ]);
    final m = manifest([
      _b('a', 'x.jpg', 'pictures'),
      _b('b', 'y.jpg', 'trips-on-old-phone'),
      _b('c', 'z.jpg', 'newf'),
      _b('d', 'w.jpg', 'newf'),
    ], const [
      BFolder('pictures', 'Pictures', 0),
      BFolder('trips-on-old-phone', 'trips', 1),
      BFolder('newf', 'Zürich 日本語', 2)
    ]);
    final plan = await buildImportPlan(v, m, skipExisting: false);
    expect(plan.folderOf['a'], 'pictures');
    expect(plan.folderOf['b'], 'f1',
        reason: 'same name (case-insensitive) reuses the existing folder');
    expect(plan.newFolders.values, ['Zürich 日本語']);
    expect(plan.folderOf['c'], plan.folderOf['d']);
    final res = [
      for (final it in m.items)
        {
          'mid': it.id,
          'id': it.id.padRight(32, '0'),
          'size': 5,
          'hash': it.hash
        }
    ];
    final r = await v.applyTransferImport(m, plan, res);
    expect(r.imported, 4);
    final f = v.folderById(plan.folderOf['c']);
    expect(f!.name, 'Zürich 日本語');
    expect(v.items.where((e) => e.folder == f.id).map((e) => e.name).toSet(),
        {'z.jpg', 'w.jpg'});
    expect(v.byId('a'.padRight(32, '0'))!.added, 100,
        reason: 'timestamps preserved');
  });

  test('plan: name clashes honour Replace / Keep both / Skip, and apply-to-all',
      () async {
    final v = await vault([
      _item('a', 'x.jpg', 'pictures'),
      _item('b', 'y.jpg', 'pictures'),
      _item('c', 'z.jpg', 'pictures')
    ]);
    final m = manifest([
      _b('n1', 'x.jpg', 'pictures'),
      _b('n2', 'y.jpg', 'pictures'),
      _b('n3', 'z.jpg', 'pictures'),
      _b('n4', 'fresh.jpg', 'pictures')
    ], const [
      BFolder('pictures', 'Pictures', 0)
    ]);
    final asked = <String>[];
    final choices = {
      'x.jpg': ClashChoice.replace,
      'y.jpg': ClashChoice.keepBoth,
      'z.jpg': ClashChoice.skip
    };
    final plan =
        await buildImportPlan(v, m, skipExisting: false, onClash: (n) async {
      asked.add(n);
      return choices[n]!;
    });
    expect(asked, ['x.jpg', 'y.jpg', 'z.jpg']);
    expect(plan.replaces, {'n1': 'a' * 32});
    expect(plan.names['n2'], 'y (2).jpg');
    expect(plan.ids, {'n1', 'n2', 'n4'});
    expect(plan.skippedClash, 1);
    final res = [
      for (final id in plan.ids)
        {'mid': id, 'id': id.padRight(32, '1'), 'size': 5, 'hash': 'h'}
    ];
    final r = await v.applyTransferImport(m, plan, res);
    expect((r.imported, r.replaced), (3, 1));
    expect(v.byId('a' * 32), isNull);
    expect(deleted, ['a' * 32]);
    expect(v.items.map((e) => e.name).toSet(),
        containsAll(['x.jpg', 'y.jpg', 'y (2).jpg', 'z.jpg', 'fresh.jpg']));
  });

  test('plan: files whose SHA-256 is already in the vault can be skipped',
      () async {
    final v = await vault([_item('a', 'old.jpg', 'pictures', hash: 'H' * 64)]);
    final m = manifest([
      _b('n1', 'same.jpg', 'pictures', hash: 'H' * 64),
      _b('n2', 'other.jpg', 'pictures', hash: 'G' * 64)
    ], const [
      BFolder('pictures', 'Pictures', 0)
    ]);
    var plan = await buildImportPlan(v, m, skipExisting: true);
    expect(plan.ids, {'n2'});
    expect(plan.skippedExisting, 1);
    plan = await buildImportPlan(v, m, skipExisting: false);
    expect(plan.ids, {'n1', 'n2'});
  });

  test('plan: two files with one name in the backup both survive', () async {
    final v = await vault([]);
    final m = manifest(
        [_b('n1', 'a.jpg', 'pictures'), _b('n2', 'a.jpg', 'pictures')],
        const [BFolder('pictures', 'Pictures', 0)]);
    final plan = await buildImportPlan(v, m, skipExisting: false);
    expect(plan.names.values.toSet().length, 2);
  });

  test(
      'applying results twice (resume) never duplicates a file; failed items are not added',
      () async {
    final v = await vault([]);
    final m = manifest(
        [_b('n1', 'a.jpg', 'pictures'), _b('n2', 'b.jpg', 'pictures')],
        const [BFolder('pictures', 'Pictures', 0)]);
    final plan = await buildImportPlan(v, m, skipExisting: false);
    final res = [
      {'mid': 'n1', 'id': '1' * 32, 'size': 5, 'hash': 'h'}
    ];
    await v.applyTransferImport(m, plan, res);
    await v.applyTransferImport(m, plan, res);
    expect(v.items.length, 1);
  });

  test('manifest model parses what the native side returns', () {
    final m = BackupManifest.fromMap({
      'folders': [
        {'id': 'f', 'name': 'F', 'created': 3}
      ],
      'items': [
        {
          'id': 'a',
          'folder': 'f',
          'name': 'n',
          'mime': 'x/y',
          'size': 7,
          'added': 9,
          'dur': 0,
          'video': false,
          'hash': 'h'
        }
      ],
      'total': 100,
      'available': 5,
      'parts': 2,
    });
    expect(m.items.single.size, 7);
    expect(m.itemBytes, 7);
    expect(BackupManifest.needed(1 << 30), greaterThan(1 << 30));
  });
}
