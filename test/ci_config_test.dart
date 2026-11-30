// Static + behavioural guards for CI: both CI definitions keep the gate, the certificate check and the permission check,
// the keystore export workflow cannot leak secrets, and the verify scripts really fail on a wrong identity.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const String kSha =
    'fe0c6d5d043b1b9bbe51440ad3672015397957268795f7079ec80e1194d38b82';

String _r(String p) => File(p).readAsStringSync();

void main() {
  final gh = _r('.github/workflows/build-apk.yml');
  final cm = _r('codemagic.yaml');
  final ex = _r('.github/workflows/export-keystore.yml');
  final verifyApk = _r('tool/verify_apk.sh');
  final verifyKs = _r('tool/verify_keystore.sh');

  group('both CI definitions (GitHub Actions and Codemagic)', () {
    for (final e in <String, String>{'build-apk.yml': gh, 'codemagic.yaml': cm}
        .entries) {
      test(
          '${e.key}: gate first, keystore identity, APK certificate + permission check, pinned Flutter, same build number',
          () {
        final s = e.value;
        expect(s, contains(kSha));
        expect(s, contains('tool/check.sh'));
        expect(s, contains('tool/verify_keystore.sh'));
        expect(s, contains('tool/verify_apk.sh'));
        expect(s, contains('3.44.1'),
            reason:
                'Flutter must be pinned: a floating stable broke the analyze gate');
        expect(s.contains('channel: stable') && !s.contains('flutter-version'),
            isFalse);
        expect(s, contains('--split-per-abi'));
        expect(s, contains('--obfuscate'));
        expect(s, contains('101 +'));
        expect(s, contains('*-release.apk'));
        expect(s, contains('build/symbols'));
        // order: gate -> keystore identity -> build -> verify apk
        final gate = s.indexOf('tool/check.sh');
        final ks = s.indexOf('tool/verify_keystore.sh');
        final build = s.indexOf('flutter build apk');
        final apk = s.indexOf('tool/verify_apk.sh');
        expect(gate < ks && ks < build && build < apk, isTrue);
        expect(s.contains('\t'), isFalse);
      });
    }

    test(
        'github: secrets are required with a clear message, APK + symbols uploaded, signing files removed',
        () {
      for (final n in [
        'ANDROID_KEYSTORE_BASE64',
        'ANDROID_KEYSTORE_PASSWORD',
        'ANDROID_KEY_PASSWORD',
        'ANDROID_KEY_ALIAS'
      ]) {
        expect(gh, contains(n));
      }
      expect(gh, contains('::error::'));
      expect(gh, contains('name: tictactoe-release-apks'));
      expect(gh, contains('name: tictactoe-symbols'));
      expect(
          gh,
          contains(
              'rm -f android/app/upload-keystore.jks android/key.properties'));
      expect(gh, contains('if-no-files-found: error'));
    });

    test(
        'codemagic: keystore comes from a code-signing reference, never from the repo',
        () {
      expect(cm, contains('android_signing:'));
      expect(cm, contains('release_keystore'));
      expect(cm, contains(r'$CM_KEYSTORE_PATH'));
      expect(cm, contains('PROJECT_BUILD_NUMBER'));
      expect(cm, contains('artifacts:'));
    });

    test(
        'verify scripts contain the certificate, debug-key and INTERNET checks',
        () {
      expect(verifyApk, contains(kSha));
      expect(verifyApk, contains('Android Debug'));
      expect(verifyApk, contains('android.permission.INTERNET'));
      expect(verifyApk, contains('apksigner'));
      expect(verifyKs, contains(kSha));
      expect(verifyKs, contains('SHA256'));
    });
  });

  group('one-time keystore export workflow', () {
    test(
        'manual only, verifies the identity, 1-day artifact, never prints secrets',
        () {
      expect(ex, contains('workflow_dispatch:'));
      expect(
          ex.contains('push:') ||
              ex.contains('pull_request') ||
              ex.contains('schedule:'),
          isFalse);
      expect(ex, contains('tool/verify_keystore.sh'));
      expect(ex, contains(kSha));
      expect(ex, contains('retention-days: 1'));
      expect(ex, contains('signing-info.txt'));
      expect(ex.contains('set -x'), isFalse);
      // the only lines that may expand a secret are inside the block that writes signing-info.txt
      final lines = ex.split('\n');
      var inBlock = false;
      for (final l in lines) {
        if (l.trim() == '{') inBlock = true;
        final uses = RegExp(r'\$\{?(STOREPASS|KEY_PASSWORD|KEYSTORE_BASE64)')
            .hasMatch(l);
        if (uses && !l.contains('KEYSTORE_BASE64" | base64 -d')) {
          expect(inBlock, isTrue,
              reason: 'secret expanded outside signing-info block: $l');
        }
        if (l.contains('signing-info.txt') && l.contains('}')) inBlock = false;
      }
      expect(
          RegExp(r'echo\s+"\$(STOREPASS|KEY_PASSWORD)"').hasMatch(ex), isFalse);
    });
  });

  group('verify_keystore.sh really enforces the identity', () {
    final hasKeytool = Process.runSync('which', ['keytool']).exitCode == 0;
    late Directory tmp;
    late String ks;

    setUpAll(() {
      if (!hasKeytool) return;
      tmp = Directory.systemTemp.createTempSync('ks');
      ks = '${tmp.path}/t.jks';
      Process.runSync('keytool', [
        '-genkeypair',
        '-keystore',
        ks,
        '-alias',
        'k',
        '-storepass',
        'pw123456',
        '-keypass',
        'pw123456',
        '-keyalg',
        'RSA',
        '-keysize',
        '2048',
        '-validity',
        '30',
        '-dname',
        'CN=test',
      ]);
    });
    tearDownAll(() {
      if (hasKeytool) tmp.deleteSync(recursive: true);
    });

    ProcessResult run(Map<String, String> env, [String alias = 'k']) =>
        Process.runSync('bash', ['tool/verify_keystore.sh', ks, alias],
            environment: env);

    test(
        'rejects a keystore whose certificate is not the installed app identity; never prints the password',
        () {
      if (!hasKeytool) return;
      final r = run({'STOREPASS': 'pw123456'});
      expect(r.exitCode, 1);
      expect(
          r.stdout.toString(), contains('would NOT update the installed app'));
      expect('${r.stdout}${r.stderr}'.contains('pw123456'), isFalse);
    });

    test(
        'accepts it when the expected fingerprint matches; rejects wrong password and wrong alias',
        () {
      if (!hasKeytool) return;
      final listing = Process.runSync('keytool', [
        '-list',
        '-v',
        '-keystore',
        ks,
        '-storepass',
        'pw123456'
      ]).stdout.toString();
      final fp = RegExp(r'SHA256:\s*([0-9A-F:]+)')
          .firstMatch(listing)!
          .group(1)!
          .replaceAll(':', '')
          .toLowerCase();
      expect(run({'STOREPASS': 'pw123456', 'EXPECTED_SHA256': fp}).exitCode, 0);
      final bad = run({'STOREPASS': 'nope', 'EXPECTED_SHA256': fp});
      expect(bad.exitCode, 1);
      expect(bad.stdout.toString(), contains('could not open the keystore'));
      expect(
          run({'STOREPASS': 'pw123456', 'EXPECTED_SHA256': fp}, 'other')
              .exitCode,
          1);
      expect(run({'STOREPASS': '', 'EXPECTED_SHA256': fp}).exitCode, 1);
    });
  });
}
