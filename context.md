# Tic Tac Toe + private vault: project context
Read this first in every session. Update it at the end of every batch.

## What it is
Android Flutter app disguised as a playable Tic Tac Toe. A hidden gesture opens a PIN-protected, encrypted photo/video vault.
Repo: github.com/aryanonlogic/tictactoe. Local: ~/tictactoe. Package com.lucenq.tictactoe, minSdk 29.

## THE RULE: every batch ends with the gate
    bash tool/check.sh
Runs in order: 1) UI audit (test/ui_audit_test.dart), 2) flutter analyze, 3) unit tests.
- All three must pass before commit + push. Report the result of each.
- Any UI change must be covered by the UI audit (add new screens to its `screens` map).
- After git push, confirm it succeeded before starting new work.

## UI rules (enforced by the audit)
- Strictly black / white / neutral grey only.
- No overflow at 320x568, 360x740, 411x891, text scale 1.0 and 1.5. Tap targets >= 44dp, fonts >= 11sp.
- Release manifest has no INTERNET permission. pubspec has no dependencies besides flutter.

## Working rules with the owner
- Casual Hinglish, male voice, direct, honest, no unrequested suggestions.
- Terminal: ONE command per message, wait for output, never repeat a command. git with long output uses --no-pager.
- Push each finished batch right after commit. No APK build reminders (he tests everything in one build).
- (2026-11-30) The assistant's machine now has Flutter, the Android SDK jars, gh credentials and the Gradle cache, but cannot run aapt2/Gradle builds (aarch64) and must not build APKs; it runs the gate itself (tool/check.sh).

## Architecture
- lib/game: logic (minimax AI), painters (3D X/O, board, gesture overlays), game_screen (input, secret gesture, result overlay).
- lib/vault: pin_screen, vault_screen, viewer, actions, settings_screen, gesture_setup, vault_controller, models.
- lib/app_state.dart: AppSettings + VaultSession (auto-lock; session.external() wraps pickers so they don't lock).
- lib/native.dart: MethodChannel com.lucenq.tictactoe/native to Kotlin.
- Kotlin (android/app/src/main/kotlin/com/lucenq/tictactoe): VaultCrypto (Keystore-wrapped key, AES-GCM index, AES-256-CTR blobs),
  PinStore (PBKDF2 + lockout), MediaOps (import+verify, thumbs, restore, delete originals), EncryptedDataSource + VideoViewFactory
  (Media3 ExoPlayer decrypts on the fly), MainActivity.

## Decisions
- Secret gesture: hold a square 450 ms, then slide through squares. Default four corners (0,2,6,8). Slow taps still play.
- PIN 6 digits, 5 wrong tries then escalating lockout. Auto-lock: Immediately (default) / 30s / 1m / 5m. FLAG_SECURE while open.
- Import: copy, encrypt, verify (size + SHA-256), only then offer to delete originals. Duplicates skipped by SHA-256.
- Restore: to Pictures/Restored or Movies/Restored, hash-verified, then removed from the vault.
- Left out on purpose: Disguise Mode and Fake App Icon rows from the mockup.

## Known limits (update as checked)
- 2026-10-20: code not yet compiled by the assistant. pub get OK on owner machine. Gate run pending.
- Deleting originals picked via Photo Picker is best-effort; verify on a real Android 13+ device.
- (resolved in v2, 2026-11-30) Master key is now Keystore- AND PIN-wrapped, files are chunked GCM with tamper detection, viewer swipes for every type, release is never debug-signed.

## Status log
- 2026-10-20: full app written; UI audit + tool/check.sh added.

## Update 2026-10-20
- Secret gesture is now the only one: hold the CENTER square for 3 seconds (a shorter press is a normal move). Pattern gesture and its setup screen were removed.
- Developer PIN 920000 (owner decision; private 2-person use, never on Play Store): always accepted, bypasses lockout, then offers to create a new PIN. Stored only as a PBKDF2 hash in PinStore.kt; cannot be chosen as a user PIN. Unlock screen shows "Forgot PIN?" -> ask developer.
- Developer PIN is accepted ONLY on the screen behind "Forgot PIN?" (PinMode.developer, verifyPin dev=true). On the normal PIN screen 920000 is just a wrong PIN. After it is accepted the app offers to create a new PIN.
- 2026-10-20: first gate run GREEN (UI audit, analyze, tests). Pushed to origin/main. Single center-hold gesture + developer PIN behind Forgot PIN done.
- Built-in folders Pictures + Videos: imports are filed there automatically (photos/GIFs -> Pictures, videos -> Videos) unless the user imports from inside another folder or moves them. They cannot be renamed or deleted. Deleting a custom folder with 'keep files' returns files to Pictures/Videos by type.
- GIFs animate in the viewer (raw bytes). Video player has +/-10 s buttons and the scrub bar. Launch: icon flash (launch_background) then 1.3 s splash then game.
- Encryption: files, thumbs and index are AES-256 under a Keystore-wrapped key. PIN is a UI gate only (not key material). Open decision: bind the key to the PIN (stronger vs root/forensics) vs keep developer-PIN recovery.
- Splash (lib/splash.dart): 2 s cinematic intro (grid opens from the centre, a game plays itself in 3D X/O, X wins the diagonal, shock ring, title spells out), then fades to the game. Launcher icon is generated from the owner's tictactoeicon.png (round, legacy and themed monochrome).
- Settings > Restore All to Gallery: confirm + PIN, then restoreAll() in batches of 8 (native hash-verify per file, index saved per batch, progress in BusyOverlay). Files land in Pictures/Restored and Movies/Restored (flat).
- Glass UI foundation (lib/glass.dart, re-exported by ui.dart): GlassBackground (monochrome pearl backdrop above the Navigator), GlassPanel, GlassBar, GlassIconButton, showGlassDialog (blurs behind), showGlassSheet. Scaffolds are transparent; use these helpers instead of showDialog/showModalBottomSheet. Palette must stay neutral grey/white (audit).
- Glass applied per screen: board in a GlassPanel, GlassIconButtons, frosted result overlay, glass keypad panel (keys 88 wide, panel 292), GlassBar bottom nav, folder rows as glass cards, settings list in one panel, viewer action bar (dark variant for video), splash board in a panel.
- CI: .github/workflows/build-apk.yml builds the PRODUCTION (release, signed, obfuscated, split-per-abi) APKs on every push to main and on manual run. It runs tool/check.sh first, refuses to build without signing secrets, verifies the APK is not debug-signed and has no INTERNET permission, and uploads artifacts tictactoe-release-apks and tictactoe-symbols. Secrets: ANDROID_KEYSTORE_BASE64, ANDROID_KEYSTORE_PASSWORD, ANDROID_KEY_PASSWORD, ANDROID_KEY_ALIAS. android/app/build.gradle.kts reads android/key.properties (gitignored) for the release signing config. Install the app-arm64-v8a-release.apk on modern phones.
- Android toolchain (must satisfy the stable Flutter on CI, checked against 3.47.7 source): Gradle 8.14.3, AGP 8.11.1 (min 8.11.1), Kotlin 2.2.20 (min 2.2.20), Kotlin jvmTarget via kotlin { compilerOptions }. Not on AGP 9 (new DSL) yet.


## Update 2026-11-30: vault v2 (security, UI system, share, backup)

### Signing identity (proven, do not change)
- The installed production APKs came from CI run 3 (the last successful "Build production APK", commit 882306a). Its log (`gh api repos/aryanonlogic/tictactoe/actions/runs/39404716125/logs`) printed `apksigner verify --print-certs`: DN `CN=ayush aryan, OU=lucenq, O=tictactoe, L=noida, ST=up, C=in`, **SHA-256 fe0c6d5d043b1b9bbe51440ad3672015397957268795f7079ec80e1194d38b82** (SHA-1 2e248f72adfbf4cba01142ca053a645151ea0564).
- That key exists only in the GitHub secrets (ANDROID_KEYSTORE_BASE64 / _PASSWORD / KEY_PASSWORD / KEY_ALIAS, set 2026-10-20). No keystore on this machine opens with that identity (all local ones were checked: Android debug key 6FC7353F..., vaygo, nook, mija, silen, etc. are different or password-protected and belong to other apps). The old run artifact has expired, so the cert came from the log.
- Therefore: the release buildType signs with `signingConfigs.release` (android/key.properties, git-ignored, written by CI from the secrets) and Gradle now REFUSES to build a release without it (never falls back to debug). CI additionally fails if the APK certificate is not the SHA-256 above. If you build elsewhere, create android/key.properties (storeFile, storePassword, keyAlias, keyPassword) from the same keystore as the secrets.
- applicationId com.lucenq.tictactoe unchanged, no sharedUserId. versionName 1.1.0, versionCode 100+ (earlier builds: 1 local, 3 on CI; CI now uses 100 + run number). Asserted in test/release_config_test.dart.

### Exact production release command (run elsewhere, not on this machine)
    cd ~/tictactoe/android && cp /path/to/upload-keystore.jks app/upload-keystore.jks   # + write key.properties (storeFile=upload-keystore.jks)
    cd .. && flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/symbols --build-number=100
    # install build/app/outputs/flutter-apk/app-arm64-v8a-release.apk over the old app (updates in place, files kept)
    # check: apksigner verify --print-certs <apk>   must show SHA-256 fe0c6d5d...38b82
  (GitHub Actions does the same on every push to main with --build-number=$((100 + run_number)).) Release uses R8 minify + shrinkResources, icon tree-shaking, obfuscation, per-ABI split, no INTERNET and no permissions at all.

### Storage v2 (Kotlin: Crypto.kt, Store.kt, Session.kt, Backup.kt, Ops.kt)
- Every file is chunked AES-256-GCM ("TV2": 64 KiB chunks, nonce = random prefix || counter, final-chunk flag in the AAD, so reorder/drop/append/truncate fail). Files are `<random 128-bit>.v` under noBackupFilesDir/vault2/{real,decoy}. Index `i.bin` is sealed with the master key (GCM, tamper detected). No thumbnail files exist anymore: thumbnails are decrypted, downscaled and kept in an in-RAM LRU (24 MB cap), wiped on lock/background.
- Master key: random 256-bit. `k.bin` (sealed by the Android Keystore) holds it wrapped by a PBKDF2-HMAC-SHA256(PIN, 120k) key, plus (real vault only) a Keystore-only recovery copy used by the developer PIN (Forgot PIN) path. The decoy vault has its own random key and no recovery slot.
- PIN screen verifies against real, then decoy (always spends the same KDF time). Wrong PINs: escalating lockout + intruder log (times, Keystore-sealed, viewable in Settings, real vault only).
- Share out: in-app ContentProvider (`<id>.share`) streams through a seekable in-memory proxy file descriptor with correct name/size/MIME; "Compatibility Sharing" setting uses a temp copy in noBackupFiles/share that is zero-overwritten and deleted on lock, after 10 min, when the app returns, and at app start. Auto-lock is deferred (max 5 min) while a share is in progress.
- Share in (SEND / SEND_MULTIPLE, `*/*`): the game screen only holds the URIs; after the 3 s hold + PIN the user picks New or Existing folder, files are imported + verified, then MediaStore.createDeleteRequest is tried for the originals and silently skipped if Android refuses.
- Restore to gallery: background, chunks of <= 8 files / ~48 MB, native SHA-256 verify of the gallery copy, vault copy removed only after that, index saved per chunk, Stop button, progress banner. Non-media goes to Download/Restored.
- Backup: `.vault` file (PBKDF2 150k + chunked GCM stream, files re-encrypted with the target key on import), exported/imported via SAF, every imported file re-hashed against the index.
- Panic Lock (setting): accelerometer shake x3 or face-down 600 ms locks instantly (PanicDetector, unit tested).
- Migration from v1 (CTR blobs, mk.bin, idx.bin): on first PIN success a new master key is created wrapped with that same PIN; Dart drives `migrateLegacy()`: each file is copied + hash-verified into v2, the v2 index is saved, and only then `finishMigration` deletes the old files. Interrupted runs resume; failures keep the old file and retry next unlock.
- FLAG_SECURE is always on. allowBackup=false + extraction rules exclude everything.

### UI system
- lib/design.dart: Sp (spacing), Rad (radii), Ty (type scale), Elev (elevation), Mo (motion) tokens. Colors unchanged (strict black/white/grey). lib/vault/widgets.dart: tiles, file-type glyph placeholder, empty states, shimmer, restore banner, top bar, sheet rows.
- Vault home = folders (name + count only). Folder screen = thumbnail grid (LIFO thumbnail queue, cancelled when a tile scrolls away), selection mode, long-press menu (Share, Move, Select, Rename, Restore, Delete). Viewer = PageView (swipe + prev/next), photo preload +-1, Media3 video, PdfRenderer PDFs, "no preview" page for other files, Share in the toolbar.
- Layout audited at 320x480, 320x568, 360x640, 360x740, 411x891, 600x960, 800x500, 1280x720 and text scale 1.0/1.5.

### Tests / gate
    bash tool/check.sh     # UI audit, analyze, Dart tests, Kotlin core tests (tool/kotlin_test.sh, no Gradle/aapt2 needed)
- Gradle itself cannot run here (this machine is aarch64, AGP's aapt2 is x86), so the Android-dependent Kotlin (Session/Ops/MainActivity/EncryptedDataSource) was type-checked with the embedded Kotlin compiler against android.jar + Flutter embedding + media3 + androidx.core jars (compiles clean). No APK was built.

### Status log (2026-11-30)
- Vault v2 shipped in one batch: trigger via SecretHold (raw Listener, 3.0 s, slop 18 dp, light haptic), share-sheet import for any file type, new vault UI system, viewer for all types, share-out provider, move/multi-select/clash prompts/duplicate finder/background restore, decoy vault, panic lock, encrypted backup, intruder log, storage migration, release hardening and signing guard.
- Gate result: UI audit 244 tests (8 window sizes x text scale 1.0/1.5 on every screen + functional flows), flutter analyze clean, 55 Dart tests, 20 Kotlin core tests.
- Not run here by design: any APK/AAB build. First real-device pass of the v2 build should confirm: sharing to WhatsApp/Gmail through the stream provider (switch on Compatibility Sharing if an app refuses), Photo Picker original deletion on Android 13+, face-down panic sensitivity.
