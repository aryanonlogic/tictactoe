import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tictactoe/format.dart';
import 'package:tictactoe/vault/about_screen.dart';
import 'package:tictactoe/vault/files_screen.dart';
import 'package:tictactoe/vault/folder_screen.dart';
import 'package:tictactoe/vault/models.dart';
import 'package:tictactoe/vault/vault_controller.dart';

const MethodChannel _ch = MethodChannel('com.lucenq.tictactoe/native');

VaultItem _it(String n, {String? mime, int added = 0, String? folder}) =>
    VaultItem(
        id: n.padRight(32, 'a'),
        name: n,
        mime: mime ?? 'application/octet-stream',
        isVideo: false,
        size: 1,
        hash: 'h',
        added: added,
        folder: folder);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Files built-in folder is always present and migration-safe', () {
    String? index;
    String? saved;

    setUp(() {
      saved = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_ch, (call) async {
        if (call.method == 'loadIndex') return index;
        if (call.method == 'saveIndex') {
          saved = (call.arguments as Map)['json'] as String;
          index = saved;
        }
        return null;
      });
    });

    test(
        'an existing vault saved before the Files folder existed gets it, with every item and folder untouched',
        () async {
      final before = {
        'v': 2,
        'folders': [
          {'id': 'pictures', 'name': 'Pictures', 'created': 0},
          {'id': 'videos', 'name': 'Videos', 'created': 0},
          {'id': 'f9', 'name': 'Trips', 'created': 5},
        ],
        'items': [
          {
            'id': 'a' * 32,
            'name': 'x.jpg',
            'mime': 'image/jpeg',
            'video': false,
            'size': 7,
            'hash': 'h',
            'added': 11,
            'folder': 'f9',
            'dur': 0
          },
          {
            'id': 'b' * 32,
            'name': 'doc.pdf',
            'mime': 'application/pdf',
            'video': false,
            'size': 8,
            'hash': 'g',
            'added': 12,
            'folder': 'pictures',
            'dur': 0
          },
        ],
      };
      index = jsonEncode(before);
      final v = VaultController();
      await v.unlock();
      expect(v.folders.map((f) => f.id),
          containsAll(['pictures', 'videos', 'f9', 'files']));
      expect(v.visibleFolders.map((f) => f.id), contains('files'));
      expect(
          v.items
              .map((e) => (e.id[0], e.name, e.folder, e.added, e.size))
              .toList(),
          [('a', 'x.jpg', 'f9', 11, 7), ('b', 'doc.pdf', 'pictures', 12, 8)],
          reason: 'existing data is not moved or rewritten');
      final s = jsonDecode(saved!) as Map;
      expect((s['items'] as List).length, 2);
      expect(v.folderById('files')!.name, 'Files');
      expect(v.documents.map((e) => e.name), ['doc.pdf'],
          reason: 'documents are found wherever they were filed');
      // idempotent: a second load changes nothing and does not duplicate the folder
      final v2 = VaultController();
      await v2.unlock();
      expect(v2.folders.where((f) => f.id == 'files').length, 1);
    });

    test(
        'a vault with a Files folder already keeps it as is; customFolders excludes the built-ins',
        () async {
      index = jsonEncode({
        'v': 2,
        'folders': [
          {'id': 'pictures', 'name': 'Pictures', 'created': 0},
          {'id': 'videos', 'name': 'Videos', 'created': 0},
          {'id': 'files', 'name': 'Files', 'created': 0},
          {'id': 'f1', 'name': 'Zeta', 'created': 1},
          {'id': 'f2', 'name': 'alpha', 'created': 2},
        ],
        'items': [],
      });
      final v = VaultController();
      await v.unlock();
      expect(v.folders.where((f) => f.id == 'files').length, 1);
      expect(v.customFolders.map((f) => f.name), ['alpha', 'Zeta']);
    });
  });

  group('gallery grouping and labels', () {
    final now = DateTime(2025, 11, 30, 15, 0);
    int ms(DateTime d) => d.millisecondsSinceEpoch;

    test('dayLabel: Today, Yesterday, this-year dates and other years', () {
      expect(dayLabel(ms(DateTime(2025, 11, 30, 1)), now: now), 'Today');
      expect(
          dayLabel(ms(DateTime(2025, 11, 29, 23, 59)), now: now), 'Yesterday');
      expect(dayLabel(ms(DateTime(2025, 11, 3)), now: now), '3 Nov');
      expect(dayLabel(ms(DateTime(2024, 3, 9)), now: now), '9 Mar 2024');
    });

    test('groupByDay keeps newest-first order and counts per day', () {
      final l = [
        _it('a.jpg', added: ms(DateTime(2025, 11, 30, 14))),
        _it('b.jpg', added: ms(DateTime(2025, 11, 30, 9))),
        _it('c.jpg', added: ms(DateTime(2025, 11, 29, 20))),
        _it('d.jpg', added: ms(DateTime(2025, 10, 1))),
      ];
      final g = groupByDay(l, now: now);
      expect(g.map((s) => (s.label, s.items.length)).toList(),
          [('Today', 2), ('Yesterday', 1), ('1 Oct', 1)]);
    });

    test('fmtTotalDur', () {
      expect(fmtTotalDur(0), 'no clips yet');
      expect(fmtTotalDur(45000), '45 s');
      expect(fmtTotalDur(600000), '10 min');
      expect(fmtTotalDur(11160000), '3.1 h');
    });
  });

  group('files filters', () {
    test('PDF / Docs / Other partition every non-media file exactly once', () {
      final files = [
        _it('a.pdf', mime: 'application/pdf'),
        _it('b.DOCX'),
        _it('c.xlsx'),
        _it('d.zip'),
        _it('noext'),
        _it('e.txt'),
      ];
      for (final f in files) {
        final hits = [FileFilter.pdf, FileFilter.docs, FileFilter.other]
            .where((k) => matchesFilter(f, k))
            .length;
        expect(hits, 1, reason: f.name);
        expect(matchesFilter(f, FileFilter.all), isTrue);
      }
      expect(
          files
              .where((f) => matchesFilter(f, FileFilter.docs))
              .map((f) => f.name),
          ['b.DOCX', 'c.xlsx', 'e.txt']);
      expect(
          files
              .where((f) => matchesFilter(f, FileFilter.other))
              .map((f) => f.name),
          ['d.zip', 'noext']);
    });
  });

  group('static design guarantees', () {
    test(
        'the About page reports the version from pubspec (fallback constant matches it)',
        () {
      final m = RegExp(r'^version:\s*(\d+\.\d+\.\d+)\+', multiLine: true)
          .firstMatch(File('pubspec.yaml').readAsStringSync())!;
      expect(kFallbackVersion, m.group(1));
      expect(
          File('android/app/src/main/kotlin/com/lucenq/tictactoe/MainActivity.kt')
              .readAsStringSync(),
          contains('"appVersion"'));
    });

    test(
        'every vault screen paints on the near-white paper (#FBFBF9), defined once in the tokens',
        () {
      expect(File('lib/design.dart').readAsStringSync(),
          contains('const Color kPaper = Color(0xFFFBFBF9)'));
      for (final f in [
        'vault_screen',
        'folder_screen',
        'files_screen',
        'settings_screen',
        'duplicates_screen',
        'transfer_screens'
      ]) {
        expect(File('lib/vault/$f.dart').readAsStringSync(),
            contains('backgroundColor: kPaper'),
            reason: f);
      }
    });

    test(
        'the home shows no thumbnails and the three hero tiles are built unconditionally',
        () {
      final s = File('lib/vault/vault_screen.dart').readAsStringSync();
      expect(s.contains('ThumbTile'), isFalse);
      for (final k in ['hero-photos', 'hero-videos', 'hero-files']) {
        expect(s, contains("ValueKey('$k')"));
      }
    });

    test('thumbnails stay in memory only', () {
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        expect(f.readAsStringSync().contains('dart:io'), isFalse,
            reason: f.path);
      }
    });
  });
}
