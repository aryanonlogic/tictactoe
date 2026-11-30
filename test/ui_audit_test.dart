// UI audit. Runs as part of `flutter test` (and tool/check.sh).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tictactoe/app_state.dart';
import 'package:tictactoe/game/game_screen.dart';
import 'package:tictactoe/game/painters.dart';
import 'package:tictactoe/splash.dart';
import 'package:tictactoe/ui.dart';
import 'package:tictactoe/vault/duplicates_screen.dart';
import 'package:tictactoe/vault/folder_screen.dart';
import 'package:tictactoe/vault/models.dart';
import 'package:tictactoe/vault/pin_screen.dart';
import 'package:tictactoe/vault/settings_screen.dart';
import 'package:tictactoe/vault/transfer_screens.dart';
import 'package:tictactoe/vault/vault_screen.dart';
import 'package:tictactoe/vault/viewer.dart';

const MethodChannel _native = MethodChannel('com.lucenq.tictactoe/native');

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
      case 'pdfOpen':
        return <String, Object?>{'handle': 1, 'pages': 2};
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
    'folder-files': () => const FolderScreen(folderId: 'files'),
    'folder-empty': () => const FolderScreen(folderId: 'empty'),
    'duplicates': () => const DuplicatesScreen(),
    'intruder': () => const IntruderLogScreen(),
    'export': () => const ExportScreen(),
    'import': () => const ImportScreen(),
    'viewer-photo': () =>
        ViewerScreen(items: session.vault.items.take(3).toList(), index: 0),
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
    Size(800, 500),
    Size(1280, 720),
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
            expect(tester.takeException(), isNull,
                reason: 'overflow or exception on ${e.key}');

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
            final fixed = e.key.startsWith('pin') || e.key == 'game';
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
        'vault home lists folders by name and count only: no thumbnails',
        (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(const VaultScreen(), 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Pictures'), findsOneWidget);
      expect(find.text('Videos'), findsOneWidget);
      expect(find.text('Files'), findsOneWidget);
      expect(find.byType(Image), findsNothing);
      expect(find.text('7'), findsOneWidget, reason: 'Pictures holds 7 files');
    });

    testWidgets(
        'folder: placeholder tiles show name and size; long-press menu has Share; Select shows the action bar',
        (tester) async {
      _size(tester, const Size(360, 740));
      await tester.pumpWidget(_app(const FolderScreen(folderId: 'files'), 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('notes.docx'), findsOneWidget);
      expect(find.text('PDF'), findsOneWidget);
      expect(find.textContaining('MB'), findsWidgets);
      await tester.longPress(find.text('notes.docx'));
      await tester.pumpAndSettle();
      expect(find.text('Share'), findsOneWidget);
      expect(find.text('Move to folder'), findsOneWidget);
      expect(find.text('Restore to gallery'), findsOneWidget);
      await tester.tapAt(const Offset(180, 40)); // dismiss
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('notes.docx'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.text('Share'), findsOneWidget);
      expect(find.text('Move'), findsOneWidget);
      expect(find.text('Delete'), findsOneWidget);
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
      expect(find.textContaining('13 files'), findsOneWidget);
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
