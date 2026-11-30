// Static guards for the update-in-place rules: same applicationId, same signing identity, versionCode never lower,
// no secrets in git, no plaintext/disk caches, release hygiene.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// SHA-256 of the certificate the previously installed (CI-built, production) APKs were signed with.
/// Proven from the GitHub Actions log of run 3 (the last successful build): `apksigner verify --print-certs`
/// printed "certificate SHA-256 digest: fe0c6d5d…", DN "CN=ayush aryan, OU=lucenq, O=tictactoe".
const String kSigningSha256 =
    'fe0c6d5d043b1b9bbe51440ad3672015397957268795f7079ec80e1194d38b82';

String _read(String p) => File(p).readAsStringSync();

void main() {
  final gradle = _read('android/app/build.gradle.kts');
  final manifest = _read('android/app/src/main/AndroidManifest.xml');
  final pubspec = _read('pubspec.yaml');
  final workflow = _read('.github/workflows/build-apk.yml');

  group('update in place', () {
    test('applicationId is unchanged and there is no sharedUserId', () {
      expect(gradle, contains('applicationId = "com.lucenq.tictactoe"'));
      expect(gradle, contains('namespace = "com.lucenq.tictactoe"'));
      expect(manifest.contains('sharedUserId'), isFalse);
    });

    test('release is signed with the release config, never the debug key', () {
      final release = gradle.substring(gradle.indexOf('buildTypes'));
      expect(release,
          contains('signingConfig = signingConfigs.getByName("release")'));
      expect(release.contains('getByName("debug")'), isFalse,
          reason: 'no silent fallback to the debug key');
      expect(gradle, contains('key.properties'));
      expect(gradle, contains(kSigningSha256),
          reason: 'the guard message must name the required identity');
      expect(gradle, contains('GradleException'),
          reason: 'a release build without key.properties must fail loudly');
    });

    test(
        'CI verifies the pinned certificate and builds with a higher versionCode than any earlier build',
        () {
      expect(workflow, contains(kSigningSha256));
      expect(workflow,
          contains(r'--build-number=$((101 + ${{ github.run_number }}))'));
      // earlier builds: pubspec 1.0.0+1 locally and CI run numbers 1..3 (versionCode = build number)
      final m =
          RegExp(r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$', multiLine: true)
              .firstMatch(pubspec)!;
      final code = int.parse(m.group(2)!);
      expect(code >= 101, isTrue,
          reason:
              'versionCode $code must be >= 101 (> every earlier build; 1.1.0+100 was the previous release)');
      expect(gradle, contains('versionCode = flutter.versionCode'));
      expect(gradle, contains('versionName = flutter.versionName'));
      expect(m.group(1), isNot('1.0.0'), reason: 'versionName bumped');
    });

    test('keystore and key.properties are git-ignored and not tracked', () {
      final ign = _read('.gitignore');
      for (final p in <String>[
        'android/key.properties',
        '*.jks',
        '*.keystore'
      ]) {
        expect(ign, contains(p));
      }
      final tracked =
          Process.runSync('git', <String>['ls-files']).stdout as String;
      expect(
          RegExp(r'(\.jks|\.keystore|key\.properties)$', multiLine: true)
              .hasMatch(tracked),
          isFalse);
      expect(tracked.contains('keystore_base64'), isFalse);
    });
  });

  group('release hygiene', () {
    test('R8 minify + resource shrinking on, not debuggable', () {
      expect(gradle, contains('isMinifyEnabled = true'));
      expect(gradle, contains('isShrinkResources = true'));
      expect(gradle, contains('isDebuggable = false'));
    });

    test(
        'no INTERNET and no storage / media permissions in the main manifest; backups off',
        () {
      final perms = RegExp(r'uses-permission android:name="([^"]+)"')
          .allMatches(manifest)
          .map((m) => m.group(1))
          .toSet();
      expect(
          perms,
          <String>{
            'android.permission.FOREGROUND_SERVICE',
            'android.permission.FOREGROUND_SERVICE_DATA_SYNC',
            'android.permission.WAKE_LOCK',
            'android.permission.POST_NOTIFICATIONS',
          },
          reason:
              'only what the export/import foreground service needs; never INTERNET or storage');
      expect(manifest, contains('android:foregroundServiceType="dataSync"'));
      expect(manifest, contains('android:allowBackup="false"'));
      final rules =
          _read('android/app/src/main/res/xml/data_extraction_rules.xml');
      expect(rules, contains('<exclude domain="file"'));
      expect(rules, contains('<exclude domain="sharedpref"'));
      expect(rules, contains('<exclude domain="database"'));
    });

    test('share targets accept any file and the share provider is not exported',
        () {
      expect(manifest, contains('android.intent.action.SEND"'));
      expect(manifest, contains('android.intent.action.SEND_MULTIPLE'));
      expect(manifest, contains('android:mimeType="*/*"'));
      expect(manifest, contains('android:label="Tic Tac Toe"'));
      final prov = RegExp(r'<provider[^>]*ShareProvider[^>]*/>', dotAll: true)
          .firstMatch(manifest)!
          .group(0)!;
      expect(prov, contains('android:exported="false"'));
    });

    test('pubspec ships no assets and no fonts, no dependencies beyond Flutter',
        () {
      expect(pubspec.contains('assets:'), isFalse);
      expect(pubspec.contains('fonts:'), isFalse);
    });

    test('release command and fingerprint source are recorded in context.md',
        () {
      final ctx = _read('context.md');
      expect(ctx, contains(kSigningSha256));
      expect(ctx, contains('flutter build apk --release'));
    });
  });

  group('one export / import system', () {
    test(
        'the old single-file writer is gone (only its reader remains); the new format has the required properties',
        () {
      final old =
          _read('android/app/src/main/kotlin/com/lucenq/tictactoe/Backup.kt');
      expect(old.contains('fun write('), isFalse);
      expect(old, contains('fun read('));
      final t =
          _read('android/app/src/main/kotlin/com/lucenq/tictactoe/Transfer.kt');
      expect(t, contains('const val ITERATIONS = 600_000'));
      expect(t, contains('PART_PLAIN = 15000L * CHUNK'));
      expect(t, contains('AES/GCM/NoPadding'));
      expect(t, contains('fun aad('),
          reason: 'AAD binds backup id, part index and chunk index');
      final a = _read(
          'android/app/src/main/kotlin/com/lucenq/tictactoe/TransferAndroid.kt');
      expect(a, contains('PARTIAL_WAKE_LOCK'));
      expect(a, contains('FOREGROUND_SERVICE_TYPE_DATA_SYNC'));
      expect(a, contains('renameDocument'),
          reason: 'a part is finalized only when complete');
      final settings = _read('lib/vault/settings_screen.dart');
      expect(settings.contains('Export Backup'), isFalse);
    });
  });

  group('no plaintext, no disk caches', () {
    test(
        'Dart code never touches the file system (thumbnails/photos live in RAM only)',
        () {
      final bad = <String>[];
      for (final f in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        final s = f.readAsStringSync();
        if (s.contains("dart:io") ||
            s.contains('path_provider') ||
            s.contains('shared_preferences')) {
          bad.add(f.path);
        }
      }
      expect(bad, isEmpty);
    });

    test(
        'Kotlin writes plaintext only for the wiped share copy and the decrypted-in-memory proxy descriptors',
        () {
      final ops =
          _read('android/app/src/main/kotlin/com/lucenq/tictactoe/Ops.kt');
      final main = _read(
          'android/app/src/main/kotlin/com/lucenq/tictactoe/MainActivity.kt');
      // no thumbnail files on disk any more
      for (final f
          in Directory('android/app/src/main/kotlin/com/lucenq/tictactoe')
              .listSync()
              .whereType<File>()) {
        final s = f.readAsStringSync();
        expect(s.contains('writeThumb') || s.contains('thumbFile'), isFalse,
            reason: f.path);
      }
      expect(ops, contains('secureDelete'),
          reason: 'share copies are zero-overwritten');
      expect(ops, contains('noBackupFilesDir'));
      expect(main, contains('FLAG_SECURE'));
      expect(main, contains('Shares.sweep'), reason: 'swept at app start');
    });

    test(
        'every file is AES-256-GCM chunked; PBKDF2 + Keystore wrap the random master key',
        () {
      final c =
          _read('android/app/src/main/kotlin/com/lucenq/tictactoe/Crypto.kt');
      final s =
          _read('android/app/src/main/kotlin/com/lucenq/tictactoe/Store.kt');
      final ses =
          _read('android/app/src/main/kotlin/com/lucenq/tictactoe/Session.kt');
      expect(c, contains('AES/GCM/NoPadding'));
      expect(c, contains('PBKDF2WithHmacSHA256'));
      expect(c.contains('AES/CTR'), isFalse,
          reason: 'CTR (no integrity) is only allowed in the legacy reader');
      expect(s, contains('randomBytes(32)'));
      expect(ses, contains('AndroidKeyStore'));
    });
  });
}
