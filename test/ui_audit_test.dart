// UI audit. Runs as part of `flutter test` (and tool/check.sh).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show Factory;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tictactoe/app_state.dart';
import 'package:tictactoe/game/game_screen.dart';
import 'package:tictactoe/native.dart';
import 'package:tictactoe/game/painters.dart';
import 'package:tictactoe/splash.dart';
import 'package:tictactoe/ui.dart';
import 'package:tictactoe/vault/about_screen.dart';
import 'package:tictactoe/vault/duplicates_screen.dart';
import 'package:tictactoe/vault/files_screen.dart';
import 'package:tictactoe/vault/folder_screen.dart';
import 'package:tictactoe/vault/models.dart';
import 'package:tictactoe/vault/pin_screen.dart';
import 'package:tictactoe/vault/settings_screen.dart';
import 'package:tictactoe/vault/transfer_screens.dart';
import 'package:tictactoe/vault/vault_screen.dart';
import 'package:tictactoe/vault/viewer.dart';
import 'package:tictactoe/vault/widgets.dart';

const MethodChannel _native = MethodChannel('com.lucenq.tictactoe/native');

final Uint8List _png = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==');
bool _resumable = false;
bool _wrongPass = false;
int _freeBytes = 100000000000;
Map<String, Object?> _scanResult = <String, Object?>{};

void _mockChannels() {
  _resumable = false;
  _wrongPass = false;
  _freeBytes = 100000000000;
  _scanResult = <String, Object?>{
    'legacy': <Object?>[],
    'found': true,
    'id': 'abcdef0123456789abcdef0123456789',
    'total': 3,
    'parts': <Object?>['u1', 'u2', 'u3'],
    'missing': <Object?>[],
    'foreign': <Object?>[],
    'duplicates': <Object?>[],
    'unreadable': <Object?>[],
  };
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  m.setMockMethodCallHandler(_native, (call) async {
    switch (call.method) {
      case 'takeShared':
      case 'pick':
      case 'restore':
        return <Object?>[];
      case 'hasPin':
        return false;
      case 'hasDecoy':
        return false;
      case 'exportInfo':
        return <String, Object?>{
          'resumable': _resumable,
          'done': 3,
          'total': 12
        };
      case 'transferStatus':
        return <String, Object?>{'phase': 'idle'};
      case 'transferPickTree':
        return 'content://tree/primary%3ABackups';
      case 'transferPickFiles':
        return <Object?>['u1'];
      case 'transferScan':
        return _scanResult;
      case 'transferOpen':
        if (_wrongPass) throw PlatformException(code: 'AUTH');
        return <String, Object?>{
          'folders': <Object?>[
            <String, Object?>{
              'id': 'pictures',
              'name': 'Pictures',
              'created': 0
            },
            <String, Object?>{
              'id': 'f1',
              'name': 'Trips/Zürich 日本語',
              'created': 5
            },
          ],
          'items': <Object?>[
            for (var i = 0; i < 3; i++)
              <String, Object?>{
                'id': 'b$i',
                'folder': i == 2 ? 'f1' : 'pictures',
                'name': 'N$i.jpg',
                'mime': 'image/jpeg',
                'size': 5000000000,
                'added': 1,
                'dur': 0,
                'video': false,
                'hash': 'h' * 64
              },
          ],
          'total': 15000000000,
          'available': _freeBytes,
          'parts': 16,
        };
      case 'intruderLog':
        return <String, Object?>{
          'count': 3,
          'times': <Object?>[1700000000000, 1700000100000, 1700000200000],
        };
      case 'getPhoto':
        return _png;
      case 'pdfOpen':
        return <String, Object?>{'handle': 1, 'pages': 2};
      case 'pdfPage':
        return _png;
      case 'pdfClose':
        return null;
      case 'pdfSize':
        return <Object?>[595.0, 842.0];
      case 'verifyPin':
        final args = call.arguments as Map<Object?, Object?>;
        if (args['dev'] == true && args['pin'] == '920000') {
          return <String, Object?>{
            'ok': true,
            'dev': true,
            'lockMs': 0,
            'left': 0
          };
        }
        return <String, Object?>{'ok': false, 'lockMs': 0, 'left': 4};
      default:
        return null;
    }
  });
  m.setMockMethodCallHandler(SystemChannels.platform, (call) async => null);
}

void _seed() {
  session = VaultSession(AppSettings());
  VaultItem mk(int i, String name, String mime,
          {bool video = false, String? folder, int size = 123456}) =>
      VaultItem(
        id: i.toRadixString(16).padLeft(32, 'a'),
        name: name,
        mime: mime,
        isVideo: video,
        size: size + i,
        hash: 'hash$i',
        added: i,
        folder: folder,
        durMs: video ? 83000 : 0,
      );
  final items = <VaultItem>[
    for (var i = 1; i < 7; i++)
      mk(i, 'IMG_$i.jpg', 'image/jpeg', folder: 'pictures'),
    mk(0, 'IMG_0.jpg', 'image/jpeg', folder: 'f1'),
    mk(20, 'Holiday clip.mp4', 'video/mp4', video: true, folder: 'videos'),
    mk(21, 'Passport scan with a really long document name.pdf',
        'application/pdf',
        folder: 'files', size: 2400000),
    mk(22, 'notes.docx',
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        folder: 'files'),
    mk(23, 'archive.zip', 'application/zip', folder: 'files', size: 98000000),
    mk(24, 'noextension', 'application/octet-stream', folder: 'files'),
    mk(26, 'Receipt in another folder.pdf', 'application/pdf',
        folder: 'f1', size: 700000),
    mk(25, 'IMG_dup.jpg', 'image/jpeg',
        folder: 'pictures', size: 123456 - 25 + 1),
  ];
  final folders = <VaultFolder>[
    VaultFolder(id: 'pictures', name: 'Pictures', created: 0),
    VaultFolder(id: 'videos', name: 'Videos', created: 0),
    VaultFolder(id: 'files', name: 'Files', created: 0),
    VaultFolder(
        id: 'f1',
        name:
            'A very long folder name that must be ellipsized properly on narrow phones',
        created: 0),
    VaultFolder(id: 'empty', name: 'Empty folder', created: 0),
  ];
  session.vault.debugSeed(items, folders);
}

Widget _app(Widget home, double textScale) {
  return MaterialApp(
    theme: buildTheme(),
    navigatorKey: navKey,
    home: home,
    builder: (context, child) => GlassBackground(
      child: MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
    ),
  );
}

void _size(WidgetTester t, Size s) {
  t.view.physicalSize = s;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.reset);
}

Rect _boardRect(WidgetTester t) => t.getRect(find
    .byWidgetPredicate((w) => w is CustomPaint && w.painter is BoardPainter));

Offset _cell(Rect r, int i) => Offset(r.left + (i % 3 + 0.5) * r.width / 3,
    r.top + (i ~/ 3 + 0.5) * r.height / 3);

Finder get _marks =>
    find.byWidgetPredicate((w) => w is CustomPaint && w.painter is MarkPainter);

int _spread(int argb) {
  final r = (argb >> 16) & 0xFF;
  final g = (argb >> 8) & 0xFF;
  final b = argb & 0xFF;
  final hi = r > g ? (r > b ? r : b) : (g > b ? g : b);
  final lo = r < g ? (r < b ? r : b) : (g < b ? g : b);
  return hi - lo;
}

void main() {
  setUp(() {
    _mockChannels();
    _seed();
  });

  group('static audit', () {
    test('palette is strictly black / white / neutral grey', () {
      final bad = <String>[];
      final hex = RegExp(r'Color\(0x([0-9A-Fa-f]{8})\)');
      final named = RegExp(r'Colors\.([A-Za-z]+[0-9]*)');
      final allowedNamed =
          RegExp(r'^(white|black)[0-9]*$|^transparent$|^grey$');
      final files = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final f in files) {
        final s = f.readAsStringSync();
        for (final m in hex.allMatches(s)) {
          final v = int.parse(m.group(1)!, radix: 16);
          if (_spread(v) > 6) {
            bad.add('${f.path}: ${m.group(0)} is not neutral');
          }
        }
        for (final m in named.allMatches(s)) {
          if (!allowedNamed.hasMatch(m.group(1)!)) {
            bad.add('${f.path}: ${m.group(0)}');
          }
        }
      }
      expect(bad, isEmpty, reason: bad.join('\n'));
    });

    test('release manifest has no internet permission', () {
      final manifest =
          File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      expect(manifest.contains('android.permission.INTERNET'), isFalse);
    });

    test('no dependencies beyond Flutter itself', () {
      final pub = File('pubspec.yaml').readAsStringSync();
      final block =
          pub.split('dev_dependencies:').first.split('dependencies:').last;
      final keys = RegExp(r'^  ([a-z_0-9]+):', multiLine: true)
          .allMatches(block)
          .map((m) => m.group(1)!)
          .toList();
      expect(keys, <String>['flutter']);
    });
  });

  final screens = <String, Widget Function()>{
    'splash': () => const SplashScreen(),
    'game': () => const GameScreen(),
    'pin-setup': () => const PinScreen(mode: PinMode.setup),
    'pin-unlock': () => const PinScreen(mode: PinMode.unlock),
    'settings': () => const SettingsScreen(),
    'vault': () => const VaultScreen(),
    'folder': () => const FolderScreen(folderId: 'pictures'),
    'folder-videos': () => const FolderScreen(folderId: 'videos'),
    'folder-files': () => const FolderScreen(folderId: 'files'),
    'files': () => const FilesScreen(),
    'about': () => const AboutScreen(),
    'folder-empty': () => const FolderScreen(folderId: 'empty'),
    'duplicates': () => const DuplicatesScreen(),
    'intruder': () => const IntruderLogScreen(),
    'export': () => const ExportScreen(),
    'import': () => const ImportScreen(),
    'viewer-photo': () =>
        ViewerScreen(items: session.vault.items.take(3).toList(), index: 0),
    'viewer-video': () {
      ViewerScreen.debugVideoBuilder = (c, id, g) => const SizedBox.expand();
      return ViewerScreen(items: <VaultItem>[
        ...session.vault.itemsIn('videos'),
        ...session.vault.items.take(2)
      ], index: 0);
    },
    'viewer-pdf': () =>
        ViewerScreen(items: session.vault.itemsIn('files'), index: 0),
    'viewer-file': () =>
        ViewerScreen(items: session.vault.itemsIn('files'), index: 2),
  };
  // phones, short phones, tablets and Chromebook-like windows (wide and short)
  const sizes = <Size>[
    Size(320, 480),
    Size(320, 568),
    Size(360, 640),
    Size(360, 740),
    Size(411, 891),
    Size(600, 960),
    Size(768, 1024),
    Size(800, 500),
    Size(1280, 720),
    // very short windows and landscape phones
    Size(480, 320),
    Size(640, 360),
    Size(900, 280),
    Size(1024, 600),
  ];

  group('layout audit', () {
    for (final e in screens.entries) {
      for (final size in sizes) {
        for (final scale in <double>[1.0, 1.5]) {
          testWidgets(
              '${e.key} @ ${size.width.toInt()}x${size.height.toInt()} text x$scale',
              (tester) async {
            _size(tester, size);
            await tester.pumpWidget(_app(e.value(), scale));
            await tester.pump(const Duration(milliseconds: 1600));
            await tester.pump(const Duration(milliseconds: 600));
            final ex = tester.takeException();
            if (ex != null) {
              debugPrint(
                  'EXC ${e.key}: ${ex is FlutterError ? ex.diagnostics.map((d) => d.toStringDeep()).join(' | ') : ex}');
            }
            expect(ex, isNull, reason: 'overflow or exception on ${e.key}');

            for (final b
                in tester.widgetList<IconButton>(find.byType(IconButton))) {
              final s = tester.getSize(find.byWidget(b));
              expect(s.width >= 44 && s.height >= 44, isTrue,
                  reason: 'tap target ${s.width}x${s.height} on ${e.key}');
            }
            for (final t in tester.widgetList<Text>(find.byType(Text))) {
              final fs = t.style?.fontSize ?? 14;
              expect(fs >= 11, isTrue,
                  reason: 'font $fs too small on ${e.key}: ${t.data}');
            }
            // nothing cut off: every visible text stays inside the window horizontally; fixed (non-scrolling)
            // screens must also fit vertically
            final fixed = (e.key.startsWith('pin') || e.key == 'game') &&
                size.height >= 520;
            for (final f in find.byType(Text).evaluate()) {
              final r = tester.getRect(find.byWidget(f.widget));
              expect(r.left >= -1 && r.right <= size.width + 1, isTrue,
                  reason:
                      'text cut off horizontally on ${e.key}: ${(f.widget as Text).data} $r');
              if (fixed) {
                expect(r.top >= -1 && r.bottom <= size.height + 1, isTrue,
                    reason:
                        'text cut off vertically on ${e.key}: ${(f.widget as Text).data} $r');
              }
            }
          });
        }
      }
    }
  });

  group('dimension sweep (every width x every height, text scale 1.0 and 1.5)',
      () {
    final sweep = <String, Widget Function()>{
      'vault': () => const VaultScreen(),
      'photos': () => const FolderScreen(folderId: 'pictures'),
      'files': () => const FilesScreen(),
      'about': () => const AboutScreen(),
      'settings': () => const SettingsScreen(),
      'export': () => const ExportScreen(),
      'import': () => const ImportScreen(),
      'duplicates': () => const DuplicatesScreen(),
      'pin': () => const PinScreen(mode: PinMode.unlock),
      'game': () => const GameScreen(),
    };
    const widths = <double>[280, 320, 360, 411, 480, 600, 768, 1024, 1366];
    const heights = <double>[260, 320, 400, 480, 568, 700, 900, 1200];
    for (final e in sweep.entries) {
      for (final w in widths) {
        for (final h in heights) {
          for (final scale in <double>[1.0, 1.5]) {
            testWidgets('${e.key} ${w.toInt()}x${h.toInt()} x$scale',
                (tester) async {
              _size(tester, Size(w, h));
              await tester.pumpWidget(_app(e.value(), scale));
              await tester.pump(const Duration(milliseconds: 1200));
              await tester.pump(const Duration(milliseconds: 600));
              final ex = tester.takeException();
              if (ex != null) debugPrint('EXC ${e.key} ${w}x$h x$scale: $ex');
              expect(ex, isNull,
                  reason:
                      'overflow or exception on ${e.key} at ${w}x$h text x$scale');
            });
          }
        }
      }
    }
  });

  group('functional audit', () {
    testWidgets('tap places X and the AI answers', (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(const GameScreen(), 1));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.tapAt(_cell(_boardRect(tester), 4));
      await tester.pump(const Duration(milliseconds: 1200));
      expect(tester.takeException(), isNull);
      expect(_marks, findsNWidgets(2));
      expect(find.text('Your move'), findsOneWidget);
    });

    testWidgets('2-player win shows result overlay; Restart clears the board',
        (tester) async {
      _size(tester, const Size(360, 740));
      session.settings.mode = 'two';
      await tester.pumpWidget(_app(const GameScreen(), 1));
      await tester.pump(const Duration(milliseconds: 100));
      final r = _boardRect(tester);
      for (final c in <int>[0, 3, 1, 4, 2]) {
        await tester.tapAt(_cell(r, c));
        await tester.pump(const Duration(milliseconds: 450));
      }
      await tester.pump(const Duration(milliseconds: 3000));
      await tester.pump(const Duration(milliseconds: 1500));
      expect(tester.takeException(), isNull);
      expect(find.text('Restart'), findsOneWidget);
      await tester.tap(find.text('Restart'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Restart'), findsNothing);
      expect(_marks, findsNothing);
    });

    testWidgets('3-second hold on the center square opens the PIN screen',
        (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(const GameScreen(), 1));
      await tester.pump(const Duration(milliseconds: 100));
      final g = await tester.startGesture(_cell(_boardRect(tester), 4));
      await tester.pump(const Duration(milliseconds: 3100));
      await g.up();
      await tester.pumpAndSettle();
      expect(find.text('Create a PIN'), findsOneWidget);
    });

    testWidgets('a 2-second hold on the center square does not open the vault',
        (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(const GameScreen(), 1));
      await tester.pump(const Duration(milliseconds: 100));
      final g = await tester.startGesture(_cell(_boardRect(tester), 4));
      await tester.pump(const Duration(milliseconds: 2000));
      await g.up();
      await tester.pump(const Duration(milliseconds: 1500));
      expect(find.text('Create a PIN'), findsNothing);
    });

    testWidgets('920000 on the normal PIN screen is just a wrong PIN',
        (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(const PinScreen(mode: PinMode.unlock), 1));
      for (final d in '920000'.split('')) {
        await tester.tap(find.text(d));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Wrong PIN · 4 tries left'), findsOneWidget);
      expect(find.text('Developer PIN accepted'), findsNothing);
      await tester.pump(const Duration(milliseconds: 600));
    });

    testWidgets('Forgot PIN -> developer PIN -> option to create a new PIN',
        (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(const PinScreen(mode: PinMode.unlock), 1));
      await tester.tap(find.text('Forgot PIN?'));
      await tester.pumpAndSettle();
      expect(find.text('Enter developer PIN'), findsOneWidget);
      await tester.tap(find.text('Enter developer PIN'));
      await tester.pumpAndSettle();
      expect(find.text('Developer PIN'), findsOneWidget);
      for (final d in '920000'.split('')) {
        await tester.tap(find.text(d));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Developer PIN accepted'), findsOneWidget);
      expect(find.text('Create new PIN'), findsOneWidget);
    });

    testWidgets('the developer PIN cannot be chosen as a user PIN',
        (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(const PinScreen(mode: PinMode.setup), 1));
      for (final d in '920000'.split('')) {
        await tester.tap(find.text(d));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Choose a less obvious PIN'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 600));
    });

    testWidgets(
        'vault home: three hero tiles always visible with counts, storage line, grouped folders, no thumbnails',
        (tester) async {
      _size(tester, const Size(360, 900));
      await tester.pumpWidget(_app(const VaultScreen(), 1));
      await tester.pump(const Duration(milliseconds: 900));
      for (final k in ['hero-photos', 'hero-videos', 'hero-files']) {
        expect(find.byKey(ValueKey(k)), findsOneWidget);
      }
      expect(find.text('Photos'), findsOneWidget);
      expect(find.text('Videos'), findsOneWidget);
      expect(find.text('Files'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('hero-photos')),
              matching: find.text('7')),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('hero-videos')),
              matching: find.text('1')),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('hero-files')),
              matching: find.text('5')),
          findsOneWidget);
      expect(find.textContaining('encrypted on this phone'), findsOneWidget);
      expect(find.text('FOLDERS'), findsOneWidget);
      expect(find.textContaining('A very long folder name'), findsOneWidget);
      expect(find.byTooltip('New Folder'), findsOneWidget);
      expect(find.text('Add'), findsOneWidget);
      expect(find.byType(Image), findsNothing,
          reason: 'no thumbnails on the home screen');
      expect(find.byType(LinearProgressIndicator), findsOneWidget,
          reason: 'thin storage line');
    });

    testWidgets(
        'vault home: the Files tile is there even when the vault is empty and opens the Files section',
        (tester) async {
      _size(tester, const Size(360, 900));
      session.vault.debugSeed(<VaultItem>[], <VaultFolder>[
        VaultFolder(id: 'pictures', name: 'Pictures', created: 0),
        VaultFolder(id: 'videos', name: 'Videos', created: 0),
        VaultFolder(id: 'files', name: 'Files', created: 0),
      ]);
      await tester.pumpWidget(_app(const VaultScreen(), 1));
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.byKey(const ValueKey('hero-files')), findsOneWidget);
      expect(find.textContaining('No folders yet'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('hero-files')));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('No files yet'), findsOneWidget);
    });

    testWidgets(
        'gallery: date section headers with counts, All/Photos/Videos filter, 2 px grid',
        (tester) async {
      _size(tester, const Size(360, 900));
      final now = DateTime.now().millisecondsSinceEpoch;
      final pics =
          session.vault.items.where((e) => e.folder == 'pictures').toList();
      for (var i = 0; i < pics.length; i++) {
        pics[i].added =
            i < 4 ? now - i : now - const Duration(days: 1).inMilliseconds - i;
      }
      await tester
          .pumpWidget(_app(const FolderScreen(folderId: 'pictures'), 1));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Photos'), findsNWidgets(2),
          reason: 'title + segmented label');
      expect(find.textContaining('7 items · newest first'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('4'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      final grid = tester.widget<SliverGrid>(find.byType(SliverGrid).first);
      final d = grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect((d.mainAxisSpacing, d.crossAxisSpacing, d.crossAxisCount),
          (2.0, 2.0, 3));
      await tester.tap(find.text('Videos'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('No videos here'), findsOneWidget);
      await tester.tap(find.text('All'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Today'), findsOneWidget);
    });

    testWidgets(
        'gallery: selection bar (Share, Move, More, Add) and drag-to-select',
        (tester) async {
      _size(tester, const Size(411, 900));
      await tester
          .pumpWidget(_app(const FolderScreen(folderId: 'pictures'), 1));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.widgetWithText(TextButton, 'Select').last);
      await tester.pump(const Duration(milliseconds: 300));
      final tiles = find.byType(ThumbTile);
      await tester.tap(tiles.at(0));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.text('Share'), findsOneWidget);
      expect(find.text('Move'), findsOneWidget);
      expect(find.text('More'), findsOneWidget);
      expect(find.text('Add'), findsOneWidget);
      final g = await tester.startGesture(tester.getCenter(tiles.at(1)));
      await tester.pump(const Duration(milliseconds: 700));
      await g.moveTo(tester.getCenter(tiles.at(2)));
      await tester.pump(const Duration(milliseconds: 100));
      await g.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('3 selected'), findsOneWidget);
      await tester.tap(find.byTooltip('Cancel selection'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('3 selected'), findsNothing);
    });

    testWidgets('gallery: long-press menu on a tile has Share', (tester) async {
      _size(tester, const Size(360, 900));
      await tester
          .pumpWidget(_app(const FolderScreen(folderId: 'pictures'), 1));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.longPress(find.byType(ThumbTile).first);
      await tester.pumpAndSettle();
      expect(find.text('Share'), findsOneWidget);
      expect(find.text('Move to folder'), findsOneWidget);
      expect(find.text('Restore to gallery'), findsOneWidget);
    });

    testWidgets(
        'files: lists every non-media file from every folder, with size and date; overflow menu',
        (tester) async {
      _size(tester, const Size(360, 900));
      await tester.pumpWidget(_app(const FilesScreen(), 1));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Files'), findsOneWidget);
      expect(find.textContaining('5 documents'), findsOneWidget);
      expect(find.text('notes.docx'), findsOneWidget);
      expect(find.text('Receipt in another folder.pdf'), findsOneWidget,
          reason: 'non-media imported anywhere appears here');
      expect(find.text('PDF'), findsWidgets);
      expect(find.byTooltip('More'), findsWidgets);
      await tester.tap(find.byTooltip('More').first);
      await tester.pumpAndSettle();
      for (final t in ['Share', 'Move', 'Rename', 'Delete']) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
    });

    testWidgets('files: filter chips All / PDF / Docs / Other and search',
        (tester) async {
      _size(tester, const Size(411, 900));
      await tester.pumpWidget(_app(const FilesScreen(), 1));
      await tester.pump(const Duration(milliseconds: 600));
      Finder chip(String t) => find.widgetWithText(AnimatedContainer, t);
      for (final c in ['All', 'PDF', 'Docs', 'Other']) {
        expect(chip(c), findsOneWidget, reason: c);
      }
      await tester.tap(chip('PDF'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('notes.docx'), findsNothing);
      expect(find.text('Receipt in another folder.pdf'), findsOneWidget);
      await tester.tap(chip('Docs'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('notes.docx'), findsOneWidget);
      expect(find.text('archive.zip'), findsNothing);
      await tester.tap(chip('Other'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('archive.zip'), findsOneWidget);
      expect(find.text('noextension'), findsOneWidget);
      expect(find.text('notes.docx'), findsNothing);
      await tester.tap(chip('All'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.enterText(find.byType(TextField), 'NOTES');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('notes.docx'), findsOneWidget);
      expect(find.text('archive.zip'), findsNothing);
      await tester.enterText(find.byType(TextField), 'zzzz');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('No matches'), findsOneWidget);
    });

    testWidgets(
        'files: selection mode shows Share / Move / Delete and Add Files',
        (tester) async {
      _size(tester, const Size(411, 900));
      await tester.pumpWidget(_app(const FilesScreen(), 1));
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.widgetWithText(TextButton, 'Select'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('notes.docx'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('1 selected'), findsOneWidget);
      for (final t in ['Share', 'Move', 'Delete', 'Add Files']) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
    });

    testWidgets(
        'about: cinematic page with the exact copy, credits and the real version',
        (tester) async {
      _size(tester, const Size(360, 900));
      await tester.pumpWidget(_app(const AboutScreen(), 1));
      await tester.pump(const Duration(milliseconds: 2500));
      bool rich(String s) =>
          find.textContaining(s, findRichText: true).evaluate().isNotEmpty;
      expect(rich('It’s a game.'), isTrue);
      expect(rich('Until you hold'), isTrue);
      expect(rich('the middle.'), isTrue);
      expect(find.text('No cloud. No account. No questions.'), findsOneWidget);
      expect(find.text('What you put here, stays here.'), findsOneWidget);
      expect(find.text('CONCEPTUALIZED BY'), findsOneWidget);
      expect(find.text('Ayush'), findsOneWidget);
      expect(rich('A product by'), isTrue);
      expect(rich('Lucenq'), isTrue);
      expect(find.text('VERSION $kFallbackVersion'), findsOneWidget);
      expect(find.byTooltip('Back'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets(
        'about: honours reduced motion (content visible on the first frame)',
        (tester) async {
      _size(tester, const Size(360, 900));
      await tester.pumpWidget(MediaQuery(
          data: const MediaQueryData(
              size: Size(360, 900), disableAnimations: true),
          child: _app(const AboutScreen(), 1)));
      await tester.pump();
      final ops = tester
          .widgetList<Opacity>(find.byType(Opacity))
          .map((o) => o.opacity)
          .toList();
      expect(ops.every((o) => o == 1), isTrue,
          reason: 'no fade when animations are disabled');
    });

    testWidgets('settings About row opens the About page', (tester) async {
      _size(tester, const Size(360, 1800));
      await tester.pumpWidget(_app(const SettingsScreen(), 1));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('About'));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 800));
      expect(find.text('CONCEPTUALIZED BY'), findsOneWidget);
    });

    testWidgets(
        'an empty folder shows the premium empty state with an Add action',
        (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(const FolderScreen(folderId: 'empty'), 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Nothing here yet'), findsOneWidget);
      expect(find.text('Add Files'), findsWidgets);
    });

    testWidgets(
        'viewer: Share in the toolbar, next/previous buttons move through the files',
        (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(
          ViewerScreen(items: session.vault.items.take(3).toList(), index: 0),
          1));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byTooltip('Share'), findsOneWidget);
      expect(find.byTooltip('Previous'), findsOneWidget);
      expect(find.byTooltip('Next'), findsOneWidget);
      expect(find.textContaining('1 of 3'), findsOneWidget);
      Future<void> settle() async {
        await tester.pump(); // first frame starts the animation
        await tester.pump(const Duration(milliseconds: 600));
      }

      await tester.tap(find.byTooltip('Next'));
      await settle();
      expect(find.textContaining('2 of 3'), findsOneWidget);
      await tester.tap(find.byTooltip('Previous'));
      await settle();
      expect(find.textContaining('1 of 3'), findsOneWidget);
      await tester.fling(find.byType(PageView), const Offset(-300, 0), 1500);
      await settle();
      expect(find.textContaining('2 of 3'), findsOneWidget,
          reason: 'swipe goes to the next file');
    });

    group('viewer swipe', () {
      var created = 0, disposed = 0, live = 0;

      VaultItem vid(int i) => VaultItem(
          id: 'v$i'.padRight(32, 'e'),
          name: 'Clip $i.mp4',
          mime: 'video/mp4',
          isVideo: true,
          size: 1000 + i,
          hash: 'vh$i',
          added: 100 + i,
          folder: 'videos',
          durMs: 5000);

      setUp(() {
        created = disposed = live = 0;
        PhotoCache.clear();
        ViewerScreen.debugVideoBuilder = (c, id, g) => _Probe(
              gestures: g,
              onCreate: () {
                created++;
                live++;
              },
              onDispose: () {
                disposed++;
                live--;
              },
            );
      });
      tearDown(() => ViewerScreen.debugVideoBuilder = null);

      Future<void> moveSteps(WidgetTester t, TestGesture g, double dx) async {
        final n = (dx.abs() / 10).ceil();
        for (var k = 0; k < n; k++) {
          await g.moveBy(Offset(dx / n, 0));
          await t.pump(const Duration(milliseconds: 16));
        }
      }

      Future<void> settle(WidgetTester t) async {
        await t.pump();
        await t.pump(const Duration(milliseconds: 700));
        await t.pump(const Duration(milliseconds: 700));
      }

      double pixels(WidgetTester t) => t
          .state<ScrollableState>(find
              .descendant(
                  of: find.byType(PageView), matching: find.byType(Scrollable))
              .first)
          .position
          .pixels;

      Future<void> open(WidgetTester t, List<VaultItem> items, int index,
          {Size size = const Size(360, 740)}) async {
        _size(t, size);
        await t.pumpWidget(_app(ViewerScreen(items: items, index: index), 1));
        await t.pump(const Duration(milliseconds: 500));
      }

      for (final size in const <Size>[
        Size(320, 480),
        Size(360, 740),
        Size(480, 320),
        Size(900, 280),
        Size(1280, 720),
      ]) {
        testWidgets(
            'swipe left/right moves between photos and keeps the counter and buttons in sync @ ${size.width.toInt()}x${size.height.toInt()}',
            (tester) async {
          await open(tester, session.vault.items.take(3).toList(), 0,
              size: size);
          final w = size.width;
          await tester.fling(find.byType(PageView), Offset(-w * 0.8, 0), 2000);
          await settle(tester);
          expect(find.textContaining('2 of 3'), findsOneWidget);
          expect(pixels(tester), closeTo(w, 0.5), reason: 'snapped to page');
          await tester.fling(find.byType(PageView), Offset(-w * 0.8, 0), 2000);
          await settle(tester);
          expect(find.textContaining('3 of 3'), findsOneWidget);
          await tester.fling(find.byType(PageView), Offset(w * 0.8, 0), 2000);
          await settle(tester);
          expect(find.textContaining('2 of 3'), findsOneWidget);
          await tester.tap(find.byTooltip('Previous'));
          await settle(tester);
          expect(find.textContaining('1 of 3'), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets(
          'first and last file: no wrap, no crash, the pager bounces and settles back',
          (tester) async {
        await open(tester, session.vault.items.take(3).toList(), 0);
        // first file, swipe right
        final g = await tester.startGesture(const Offset(180, 300));
        await moveSteps(tester, g, 80);
        await moveSteps(tester, g, 40);
        expect(pixels(tester), lessThan(0),
            reason: 'rubber-band past the start');
        expect(pixels(tester), greaterThan(-60), reason: 'gentle, not a jump');
        await g.up();
        await settle(tester);
        expect(pixels(tester), 0);
        expect(find.textContaining('1 of 3'), findsOneWidget);
        await tester.fling(find.byType(PageView), const Offset(300, 0), 2500);
        await settle(tester);
        expect(find.textContaining('1 of 3'), findsOneWidget);
        expect(find.byTooltip('Previous').hitTestable(), findsOneWidget);
        // last file, swipe left
        await tester.tap(find.byTooltip('Next'));
        await settle(tester);
        await tester.tap(find.byTooltip('Next'));
        await settle(tester);
        expect(find.textContaining('3 of 3'), findsOneWidget);
        final max = pixels(tester);
        final g2 = await tester.startGesture(const Offset(180, 300));
        await moveSteps(tester, g2, -80);
        await moveSteps(tester, g2, -40);
        expect(pixels(tester), greaterThan(max));
        await g2.up();
        await settle(tester);
        expect(pixels(tester), closeTo(max, 0.5));
        await tester.fling(find.byType(PageView), const Offset(-300, 0), 2500);
        await settle(tester);
        expect(find.textContaining('3 of 3'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'photo <-> video: old player is disposed as soon as the page changes, the new one starts only when settled, never two live',
          (tester) async {
        final items = <VaultItem>[
          session.vault.items.first,
          vid(1),
          session.vault.items.skip(1).first,
          vid(2),
        ];
        await open(tester, items, 0);
        expect(live, 0);
        // drag towards the video but stay on the photo's side of halfway: nothing created
        final g = await tester.startGesture(const Offset(300, 300));
        await moveSteps(tester, g, -100);
        expect(created, 0);
        // cross halfway while the finger is still down: page index changes, player must NOT start yet
        await moveSteps(tester, g, -120);
        expect(find.textContaining('2 of 4'), findsOneWidget);
        expect(created, 0, reason: 'not started while the pager is moving');
        await g.up();
        await settle(tester);
        expect(created, 1);
        expect(live, 1, reason: 'started once settled');
        // swiping away over the video itself (native view uses the same recognizer) disposes it at once
        final g2 = await tester.startGesture(const Offset(300, 250));
        await moveSteps(tester, g2, -100);
        await moveSteps(tester, g2, -120);
        expect(live, 0, reason: 'old player disposed on page change');
        expect(disposed, 1);
        await g2.up();
        await settle(tester);
        expect(find.textContaining('3 of 4'), findsOneWidget);
        expect(live, 0);
        // buttons: next lands on a video, back to the photo, never more than one player alive
        await tester.tap(find.byTooltip('Next'));
        await settle(tester);
        expect(find.textContaining('4 of 4'), findsOneWidget);
        expect(live, 1);
        await tester.tap(find.byTooltip('Previous'));
        await settle(tester);
        expect(live, 0);
        expect(created - disposed, live);
        // leaving the viewer disposes the player too
        await tester.tap(find.byTooltip('Previous'));
        await settle(tester);
        expect(live, 1);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(live, 0, reason: 'no player leaks after the viewer closes');
      });

      testWidgets(
          'swiping over a playing video follows the finger and changes page (both directions, ends do not wrap)',
          (tester) async {
        final items = <VaultItem>[vid(1), vid(2), vid(3)];
        await open(tester, items, 1);
        await tester.pump(const Duration(milliseconds: 400));
        expect(live, 1);
        await tester.fling(
            find.byKey(const ValueKey('probe')), const Offset(-300, 0), 2000);
        await settle(tester);
        expect(find.textContaining('3 of 3'), findsOneWidget);
        expect(live, 1);
        await tester.fling(
            find.byKey(const ValueKey('probe')), const Offset(-300, 0), 2000);
        await settle(tester);
        expect(find.textContaining('3 of 3'), findsOneWidget,
            reason: 'no wrap');
        expect(pixels(tester), closeTo(2 * 360, 0.5));
        await tester.fling(
            find.byKey(const ValueKey('probe')), const Offset(300, 0), 2000);
        await settle(tester);
        expect(find.textContaining('2 of 3'), findsOneWidget);
        expect(live, 1);
        expect(created - disposed, live);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'zoomed photo: pan moves the image, the swipe changes page only at the image edge; pinch zoom is untouched',
          (tester) async {
        await open(tester, session.vault.items.take(3).toList(), 1);
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(InteractiveViewer), findsOneWidget);
        // not zoomed: swipe works
        await tester.fling(find.byType(PageView), const Offset(-300, 0), 2000);
        await settle(tester);
        expect(find.textContaining('3 of 3'), findsOneWidget);
        await tester.fling(find.byType(PageView), const Offset(300, 0), 2000);
        await settle(tester);
        expect(find.textContaining('2 of 3'), findsOneWidget);
        // zoom in with a double tap (image sits at its left edge)
        await tester.tap(find.byType(InteractiveViewer));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.byType(InteractiveViewer));
        await tester.pump(const Duration(milliseconds: 400));
        final iv =
            tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
        expect(iv.transformationController!.value.getMaxScaleOnAxis(), 2.5);
        // dragging left pans the image (not at the right edge yet): page does not change
        await tester.drag(
            find.byType(InteractiveViewer), const Offset(-150, 0));
        await settle(tester);
        expect(find.textContaining('2 of 3'), findsOneWidget);
        expect(iv.transformationController!.value.storage[12], lessThan(-1),
            reason: 'image panned');
        // keep panning until the right edge, then the swipe goes to the next file
        for (var k = 0;
            k < 8 && find.textContaining('3 of 3').evaluate().isEmpty;
            k++) {
          await tester.drag(
              find.byType(InteractiveViewer), const Offset(-150, 0));
          await settle(tester);
        }
        expect(find.textContaining('3 of 3'), findsOneWidget,
            reason: 'edge swipe changed page');
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'zoomed photo at its left edge: swipe right goes to the previous file',
          (tester) async {
        await open(tester, session.vault.items.take(3).toList(), 1);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.byType(InteractiveViewer));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(find.byType(InteractiveViewer));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.drag(find.byType(InteractiveViewer), const Offset(200, 0));
        await settle(tester);
        expect(find.textContaining('1 of 3'), findsOneWidget);
        expect(pixels(tester), closeTo(0, 0.5));
        // the previous page starts un-zoomed and swipes normally
        await tester.fling(find.byType(PageView), const Offset(-300, 0), 2000);
        await settle(tester);
        expect(find.textContaining('2 of 3'), findsOneWidget);
      });

      group('pdf zoom', () {
        double colWidth(WidgetTester t) => t
            .widget<SizedBox>(find
                .descendant(
                    of: find.byType(SingleChildScrollView),
                    matching: find.byType(SizedBox))
                .first)
            .width!;

        List<VaultItem> mixed() => <VaultItem>[
              session.vault.items.first,
              session.vault
                  .itemsIn('files')
                  .firstWhere((e) => e.kind == FileKind.pdf),
              session.vault.items.skip(1).first,
            ];

        Future<void> openPdf(WidgetTester t, Size size) async {
          _size(t, size);
          await t.pumpWidget(_app(ViewerScreen(items: mixed(), index: 1), 1));
          await t.pump(const Duration(milliseconds: 600));
          await t.pump(const Duration(milliseconds: 600));
        }

        Future<void> pinch(
            WidgetTester t, Offset c, double from, double to) async {
          final a = await t.startGesture(c - Offset(from / 2, 0), pointer: 11);
          final b = await t.startGesture(c + Offset(from / 2, 0), pointer: 12);
          const steps = 8;
          for (var k = 1; k <= steps; k++) {
            final d = from + (to - from) * k / steps;
            await a.moveTo(c - Offset(d / 2, 0));
            await b.moveTo(c + Offset(d / 2, 0));
            await t.pump(const Duration(milliseconds: 16));
          }
          await a.up();
          await b.up();
          await t.pump(const Duration(milliseconds: 600));
        }

        Future<void> dtap(WidgetTester t, Offset c) async {
          await t.tapAt(c, pointer: 31);
          await t.pump(const Duration(milliseconds: 60));
          await t.tapAt(c, pointer: 32);
          await t.pump(const Duration(milliseconds: 50));
          await t.pump(const Duration(milliseconds: 400));
        }

        for (final size in const <Size>[
          Size(320, 480),
          Size(360, 740),
          Size(480, 320),
          Size(1280, 720),
        ]) {
          testWidgets(
              'pinch out zooms in, pinch in zooms out, double tap toggles @ ${size.width.toInt()}x${size.height.toInt()}',
              (tester) async {
            await openPdf(tester, size);
            final w = size.width;
            expect(colWidth(tester), closeTo(w, 0.5));
            final c = Offset(w / 2, size.height / 2);
            await pinch(tester, c, 60, 200);
            final z1 = colWidth(tester);
            expect(z1, greaterThan(w * 2), reason: 'pinch out zoomed in');
            expect(z1, lessThanOrEqualTo(w * kPdfMaxZoom + 0.5));
            await pinch(tester, c, 200, 60);
            expect(colWidth(tester), lessThan(z1),
                reason: 'pinch in zoomed out');
            await pinch(tester, c, 200, 20);
            expect(colWidth(tester), closeTo(w, 0.5),
                reason: 'snaps back to fit');
            await dtap(tester, c);
            expect(colWidth(tester), closeTo(w * 2.5, 1));
            await dtap(tester, c);
            expect(colWidth(tester), closeTo(w, 1));
            expect(tester.takeException(), isNull);
          });
        }

        testWidgets(
            'not zoomed: swipe changes the file; zoomed: pan first, the file changes only at the page edge',
            (tester) async {
          await openPdf(tester, const Size(360, 740));
          Future<void> settleAll() async {
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 700));
            await tester.pump(const Duration(milliseconds: 700));
            await tester.pump(const Duration(milliseconds: 600));
          }

          await tester.fling(find.byType(PageView), const Offset(300, 0), 2000);
          await settleAll();
          expect(find.textContaining('1 of 3'), findsOneWidget,
              reason: 'unzoomed swipe goes to the previous file');
          await tester.fling(
              find.byType(PageView), const Offset(-300, 0), 2000);
          await settleAll();
          expect(find.textContaining('2 of 3'), findsOneWidget);
          await dtap(tester, const Offset(180, 370));
          expect(colWidth(tester), closeTo(900, 1));
          await tester.drag(find.byType(PageView), const Offset(-150, 0));
          await settleAll();
          expect(find.textContaining('2 of 3'), findsOneWidget,
              reason: 'panning the zoomed page does not swipe files');
          for (var k = 0;
              k < 8 && find.textContaining('3 of 3').evaluate().isEmpty;
              k++) {
            await tester.drag(find.byType(PageView), const Offset(-150, 0));
            await settleAll();
          }
          expect(find.textContaining('3 of 3'), findsOneWidget);
          expect(tester.takeException(), isNull);
        });
      });

      testWidgets(
          'delete in the viewer keeps the index valid (last, middle, only file)',
          (tester) async {
        final all = session.vault.items.take(3).toList();
        await open(tester, all, 2);
        await tester.tap(find.byTooltip('Delete'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Delete').last);
        await settle(tester);
        expect(find.textContaining('2 of 2'), findsOneWidget);
        // swipe still works after the removal
        await tester.fling(find.byType(PageView), const Offset(300, 0), 2000);
        await settle(tester);
        expect(find.textContaining('1 of 2'), findsOneWidget);
        await tester.tap(find.byTooltip('Delete'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.text('Delete').last);
        await settle(tester);
        expect(find.textContaining('1 of 1'), findsOneWidget);
        expect(find.byTooltip('Next').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
          'moving a file out of the folder drops it from the viewer and keeps the index valid',
          (tester) async {
        final all = session.vault.items.take(3).toList();
        await open(tester, all, 1, size: const Size(360, 1600));
        await tester.tap(find.byTooltip('Move'));
        await settle(tester);
        await tester.tap(find.text('Videos').last);
        await settle(tester);
        await settle(tester);
        expect(find.textContaining('of 2'), findsOneWidget);
        expect(find.textContaining('2 of 2'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    });

    testWidgets(
        'viewer shows a clean no-preview page with Share for unknown file types',
        (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(
          ViewerScreen(items: session.vault.itemsIn('files'), index: 2), 1));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.textContaining('No preview'), findsOneWidget);
    });

    testWidgets(
        'settings: security, backup and decoy rows are there for the real vault, hidden in the decoy',
        (tester) async {
      _size(tester, const Size(360, 1800));
      await tester.pumpWidget(_app(const SettingsScreen(), 1));
      await tester.pump(const Duration(milliseconds: 400));
      for (final t in <String>[
        'Panic Lock',
        'Decoy Vault',
        'Intruder Log',
        'Export Vault',
        'Import Vault',
        'Find Duplicates',
        'Compatibility Sharing'
      ]) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      session.vault.profile = 'decoy';
      await tester.pumpWidget(_app(const SettingsScreen(), 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Decoy Vault'), findsNothing);
      expect(find.text('Intruder Log'), findsNothing);
      expect(find.text('Export Vault'), findsOneWidget);
    });

    testWidgets('intruder log lists attempts with their count', (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(const IntruderLogScreen(), 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('3 wrong attempts'), findsOneWidget);
    });

    testWidgets(
        'duplicate finder marks all but the oldest copy and never deletes without a tap',
        (tester) async {
      _size(tester, const Size(360, 740));
      session.vault.items.add(VaultItem(
        id: 'dd'.padRight(32, 'd'),
        name: 'copy.jpg',
        mime: 'image/jpeg',
        isVideo: false,
        size: 123457,
        hash: 'hash25',
        added: 99,
        folder: 'pictures',
      ));
      await tester.pumpWidget(_app(const DuplicatesScreen(), 1));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.textContaining('2 copies'), findsOneWidget);
      expect(find.textContaining('1 marked'), findsOneWidget);
      expect(session.vault.items.any((e) => e.name == 'copy.jpg'), isTrue);
    });

    testWidgets(
        'export: Export stays disabled until destination and a matching 8+ character passphrase are set',
        (tester) async {
      _size(tester, const Size(360, 900));
      await tester.pumpWidget(_app(const ExportScreen(), 1));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
      PillButton btn() =>
          tester.widget<PillButton>(find.widgetWithText(PillButton, 'Export'));
      expect(btn().onPressed, isNull);
      expect(find.text('Too short'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, 'Tr0ub4dor&3xyz');
      await tester.enterText(find.byType(TextField).last, 'different');
      await tester.pump();
      expect(find.text('Strong'), findsOneWidget);
      expect(find.textContaining('don’t match'), findsOneWidget);
      expect(btn().onPressed, isNull);
      await tester.enterText(find.byType(TextField).last, 'Tr0ub4dor&3xyz');
      await tester.pump();
      expect(btn().onPressed, isNull, reason: 'no destination yet');
      expect(find.textContaining('14 files'), findsOneWidget);
    });

    testWidgets('export shows the resume card for an unfinished export',
        (tester) async {
      _size(tester, const Size(360, 900));
      _resumable = true;
      await tester.pumpWidget(_app(const ExportScreen(), 1));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Unfinished export'), findsOneWidget);
      expect(find.textContaining('3 of 12 parts'), findsOneWidget);
      expect(find.text('Start over'), findsOneWidget);
    });

    testWidgets(
        'import: lists exactly which parts are missing and hides the passphrase step',
        (tester) async {
      _size(tester, const Size(360, 900));
      _scanResult = <String, Object?>{
        ..._scanResult,
        'parts': <Object?>['u1', '', 'u3', '', ''],
        'total': 5,
        'missing': <Object?>[2, 4, 5],
        'foreign': <Object?>['vault-OTHER-0003.vault'],
      };
      await tester.pumpWidget(_app(const ImportScreen(), 1));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Choose the folder with the parts'));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('The backup is incomplete'), findsOneWidget);
      expect(
          find.textContaining('Missing part numbers: 2, 4, 5'), findsOneWidget);
      expect(find.textContaining('vault-OTHER-0003.vault'), findsOneWidget);
      expect(find.text('Backup passphrase'), findsNothing);
    });

    testWidgets(
        'import: wrong passphrase gives the generic message and no manifest; the right one shows the summary and free-space check',
        (tester) async {
      _size(tester, const Size(360, 1100));
      await tester.pumpWidget(_app(const ImportScreen(), 1));
      await tester.pump(const Duration(milliseconds: 300));
      Future<void> pick() async {
        await tester.tap(find.text('Choose the folder with the parts'));
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 300));
      }

      Future<void> verify() async {
        await tester.enterText(
            find.byType(TextField).first, 'secret passphrase');
        await tester.pump();
        await tester.tap(find.byWidgetPredicate((w) =>
            w is PillButton &&
            (w.label == 'Verify' || w.label == 'Verify again')));
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 300));
      }

      await pick();
      expect(find.text('All 3 parts found'), findsOneWidget);
      _wrongPass = true;
      await verify();
      expect(find.textContaining('Wrong passphrase, or the backup is damaged'),
          findsOneWidget);
      expect(find.text('READY TO RESTORE'), findsNothing);
      _wrongPass = false;
      await verify();
      expect(find.text('READY TO RESTORE'), findsOneWidget);
      expect(find.textContaining('3 files · 2 folders'), findsOneWidget);
      expect(find.text('Skip files already in the vault'), findsOneWidget);
      final imp =
          tester.widget<PillButton>(find.widgetWithText(PillButton, 'Import'));
      expect(imp.onPressed, isNotNull);
    });

    testWidgets('import: not enough free space disables Import and says so',
        (tester) async {
      _size(tester, const Size(360, 1100));
      _freeBytes = 1000;
      await tester.pumpWidget(_app(const ImportScreen(), 1));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Choose the folder with the parts'));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(find.byType(TextField).first, 'pw');
      await tester.pump();
      await tester.tap(find.text('Verify'));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('free'), findsWidgets);
      expect(
          tester
              .widget<PillButton>(find.widgetWithText(PillButton, 'Import'))
              .onPressed,
          isNull);
    });

    testWidgets(
        'settings has one export/import system: Export Vault and Import Vault, no old backup rows',
        (tester) async {
      _size(tester, const Size(360, 1800));
      await tester.pumpWidget(_app(const SettingsScreen(), 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Export Vault'), findsOneWidget);
      expect(find.text('Import Vault'), findsOneWidget);
      expect(find.text('Export Backup'), findsNothing);
      expect(find.text('Import Backup'), findsNothing);
    });

    testWidgets('splash plays for about 2 seconds, then hands over to the game',
        (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(const SplashScreen(), 1));
      await tester.pump(const Duration(milliseconds: 1500));
      expect(find.byType(GameScreen), findsNothing);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
      expect(find.byType(GameScreen), findsOneWidget);
    });

    testWidgets('PIN setup rejects an obvious PIN', (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(const PinScreen(mode: PinMode.setup), 1));
      for (var i = 0; i < kPinLength; i++) {
        await tester.tap(find.text('1'));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Choose a less obvious PIN'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 600));
      expect(tester.takeException(), isNull);
    });
  });
}

/// Stand-in for the native video surface in tests: counts create/dispose and uses the same swipe
/// recognizers the real platform view gets.
class _Probe extends StatefulWidget {
  const _Probe(
      {required this.gestures,
      required this.onCreate,
      required this.onDispose});
  final Set<Factory<OneSequenceGestureRecognizer>> gestures;
  final VoidCallback onCreate;
  final VoidCallback onDispose;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  @override
  void initState() {
    super.initState();
    widget.onCreate();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawGestureDetector(
        key: const ValueKey('probe'),
        behavior: HitTestBehavior.opaque,
        gestures: <Type, GestureRecognizerFactory>{
          ViewerSwipeRecognizer:
              GestureRecognizerFactoryWithHandlers<ViewerSwipeRecognizer>(
            () => widget.gestures.first.constructor() as ViewerSwipeRecognizer,
            (_) {},
          ),
        },
        child: const SizedBox.expand(),
      );
}
