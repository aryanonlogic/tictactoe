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
- applicationId com.lucenq.tictactoe unchanged, no sharedUserId. versionName 1.1.0, versionCode 101+ (earlier builds: 1 local, 3 on CI; CI now uses 100 + run number). Asserted in test/release_config_test.dart.

### Exact production release command (run elsewhere, not on this machine)
    cd ~/tictactoe/android && cp /path/to/upload-keystore.jks app/upload-keystore.jks   # + write key.properties (storeFile=upload-keystore.jks)
    cd .. && flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/symbols --build-number=101
    # install build/app/outputs/flutter-apk/app-arm64-v8a-release.apk over the old app (updates in place, files kept)
    # check: apksigner verify --print-certs <apk>   must show SHA-256 fe0c6d5d...38b82
  (GitHub Actions does the same on every push to main with --build-number=$((101 + run_number)).) Release uses R8 minify + shrinkResources, icon tree-shaking, obfuscation, per-ABI split, no INTERNET and no permissions at all.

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

## Update 2026-11-30 (b): Export / Import Vault for moving to a new phone (replaces the old encrypted backup)
- ONE system: Settings > Export Vault / Import Vault (lib/vault/transfer_screens.dart, transfer.dart; Kotlin Transfer.kt = pure core, TransferAndroid.kt = SAF + foreground service). The old single-file writer was removed; `Backup.read` stays so old "TVB1" backup files still import (Import screen detects them).
- Format "TVX2": parts `vault-<backupId12>-0001.vault` ..., each <= 983,040,000 plaintext bytes (< 1 GB, FAT32 safe). Logical stream = [manifest length][manifest: folders, names, sizes, timestamps, per-file SHA-256][files...] cut at fixed plaintext offsets, so a file may span many parts and file-to-part ranges are implied by the offsets. Header (magic, version, backupId, part index/total, PBKDF2-HMAC-SHA256 600,000 iterations, salt, chunk size, part size). 64 KiB chunks of AES-256-GCM, nonce = part || chunk index, AAD = backupId, part index, part total, chunk index, kind. Each part ends with an encrypted trailer (chunk count, bytes, SHA-256 of the part); the last carries the whole-backup hash (SHA-256 over all part hashes). Reordered / dropped / truncated / flipped / foreign parts all fail; wrong passphrase and tampering give the same generic message.
- Export streams vault -> backup key with ~64 KB buffers (never a whole file or part in RAM), runs in TransferService (foreground, dataSync, PARTIAL_WAKE_LOCK, notification with Cancel). A part is written as `*.vault.part` and renamed only when complete; an encrypted journal (noBackupFiles/xfer) records finished parts, so a cancelled / full-disk / killed export resumes from the last finished part (same passphrase required: the last finished trailer must authenticate). After the last part an automatic verify pass reads every part back (all tags, part hashes, whole hash, manifest, every file's SHA-256) and the result is shown. The vault stays open (auto-lock deferred) while a transfer runs and locks right after if the app is in the background.
- Import: pick the folder (or files); scan groups parts by backupId and lists exactly which part numbers are missing / foreign / duplicate; passphrase -> manifest check + free-space check (needs size + 3% + 64 MB); a full verify pass runs BEFORE anything is written to the vault; then files stream into the vault re-encrypted with this device's key, each written to a temp file, hash-verified and renamed atomically (Profile.importStream). An append-only sealed journal makes it resumable and protects finished blobs from the orphan sweep until the index is saved. Name clashes: Replace / Keep both / Skip with apply-to-all (planned in Dart before the stream starts), optional "skip files already in the vault" by SHA-256. Folders/names/timestamps are restored identically.
- Tests: Kotlin (tool/kotlin_test.sh): TransferTest (multi-part round trip with tiny parts incl. a file spanning many parts, a file ending exactly on a boundary, an empty file, unicode and nested folder names; missing/flipped/truncated/dropped-chunk/swapped/foreign parts, wrong passphrase, no vault change on failure, export resume after failed commit / cancel / disk full, import resume, subset import with seeking, old-format backup), ScaleTest (a synthetic 9 GB file through export and import in a JVM with a 64 MB heap, parts consumed and deleted as the importer advances). Dart: transfer_flow_test, UI audit (Export/Import screens at all sizes + functional flows).
- Build number: 1.1.0+101 (CI uses 101 + run number). Signing, applicationId and the CI certificate check are unchanged. New manifest entries: FOREGROUND_SERVICE, FOREGROUND_SERVICE_DATA_SYNC, WAKE_LOCK, POST_NOTIFICATIONS (still no INTERNET).

## Update 2026-11-30 (c): CI repair, keystore export, Codemagic
- Root cause of the red runs #4 and #5: `subosito/flutter-action` used the floating `stable` channel, which had moved to Flutter 3.50.1; there `package:flutter/material.dart` is deprecated and `flutter analyze` (info = failure) failed the gate step ("20 issues found", 1m07s). The UI audit itself passed on CI. Fix: Flutter is pinned to 3.44.1 (the version the gate is run with locally) in GitHub Actions and Codemagic. Raise the pin only together with a code change that passes analyze on the new version.
- The checks now live in two scripts used by every CI: `tool/verify_keystore.sh` (keystore SHA-256 must equal fe0c6d5d...38b82, checked BEFORE building; password only via env) and `tool/verify_apk.sh` (apksigner certificate must match, not debug, no INTERNET). Workflow steps print `::error::` messages per step; order is gate -> secrets -> keystore identity -> build -> APK verify -> upload APKs + symbols.
- Static + behavioural guard: test/ci_config_test.dart (both CI files keep gate/cert/permission checks and the pin; the scripts are executed against a generated keystore to prove they reject a wrong identity/password/alias and never print the password).

### One-time keystore export (then delete it)
1. GitHub > repo > Actions > "Export signing keystore (one-time)" > Run workflow (branch main). It decodes the secrets, FAILS unless the certificate is fe0c6d5d...38b82, and uploads artifact `signing-keystore-export` (release.jks + signing-info.txt with alias and both passwords) for 1 day. Secrets are never echoed.
2. Open the finished run > Artifacts > download `signing-keystore-export` (zip). Unzip, move release.jks + signing-info.txt to a password manager / encrypted offline storage, make a second copy elsewhere.
3. Delete the artifact (run page > Artifacts > trash icon) and delete the workflow file: `git rm .github/workflows/export-keystore.yml && git commit -m "Remove one-time keystore export" && git push` (test/ci_config_test.dart then needs its export group removed in the same commit). Never commit the keystore: *.jks, *.keystore and android/key.properties are git-ignored.

### Codemagic setup (codemagic.yaml at the repo root, workflow `android-release`)
1. codemagic.io > Add application > connect the GitHub repo aryanonlogic/tictactoe > choose "Flutter App" and select the codemagic.yaml configuration.
2. Team settings > Code signing identities > Android keystores > upload release.jks (from the export above). Reference name MUST be `release_keystore`; enter the keystore password, key alias and key password from signing-info.txt.
3. Start a build of branch main (it also triggers on every push to main). Instance linux_x2, Flutter 3.44.1, Java 17 are set in the file.
4. It runs the same gate, writes android/key.properties from the Codemagic keystore, verifies the keystore identity, builds `flutter build apk --release --split-per-abi --obfuscate --build-number=$((101 + PROJECT_BUILD_NUMBER))`, verifies every APK (certificate fe0c6d5d...38b82, not debug, no INTERNET) and publishes `build/app/outputs/flutter-apk/*-release.apk` and `build/symbols/**` as artifacts. Install app-arm64-v8a-release.apk. Use ONE CI for installable builds at a time so versionCode stays monotonic (GitHub uses 101 + run number, Codemagic 101 + its build number).

## Update 2026-11-30 (d): premium vault UI pass (reference: ~/Downloads/ui-mockup-v2.png)
- Tokens: lib/design.dart gained `kPaper` (#FBFBF9, the page colour of every vault screen), `Ty.numeral` (large light tabular numerals), `Ty.eyebrow`, `Ty.tabular`, `Mo.spring`. Palette is still strictly black/white/neutral grey (the audit's neutral check accepts #FBFBF9: spread 2).
- Vault home (vault_screen.dart): large "Vault" title + "N items · encrypted on this phone"; three hero tiles always built (Photos = dark radial tile, Videos, Files) with large light counts and press-spring; thin storage line (vault size vs device free space, `storageFree` native call); "FOLDERS" inset grouped card (custom folders only, icon chip, name, count, chevron, long-press menu); floating blurred glass bar (New Folder, Add). No thumbnails. Staggered FadeSlideIn entrance (honours disableAnimations).
- The Files built-in folder is created at load for every vault (`_load` adds it next to existing data; nothing is moved or rewritten; idempotent; tested incl. a pre-Files index). The Files tile/section shows ALL non-media files wherever they were filed (`VaultController.documents`).
- Gallery (folder_screen.dart): large title ("Photos" for the built-in Pictures folder) + "N items · newest first", All / Photos / Videos pill control, edge-to-edge grid with 2 px gaps and adaptive columns (>= 3), day section headers with counts (Today, Yesterday, dates), video duration pill, selection with check circles and press-and-hold-then-drag range selection, floating bar (Share, Move, More = Restore/Delete, Add), Hero shared-element transition thumbnail -> viewer. Long-press on a tile still opens the menu with Share.
- Files section (files_screen.dart): large title + "N documents · size", search field, chips All / PDF / Docs / Other (a partition: every file matches exactly one of PDF/Docs/Other), inset grouped list with folded-corner document tiles, name, size · date, per-file overflow menu (Share, Move, Rename, Delete), selection mode, Add Files.
- About (about_screen.dart): hairline 3x3 grid with an animated ring + dot in the centre cell, the exact copy ("It's a game. / Until you hold / the middle.", "No cloud. No account. No questions." / "What you put here, stays here."), CONCEPTUALIZED BY Ayush, A product by Lucenq, VERSION read from the installed package (`appVersion` native call; fallback constant `kFallbackVersion` is asserted equal to pubspec). Reached from Settings > About.
- Responsive: game screen has three layouts (landscape/wide row, short-and-narrow scrolling column, normal), splash scales to the window, sheets and dialogs scroll when the window is short, the floating bar collapses to icons on narrow/large-text windows, EmptyState no longer uses LayoutBuilder. Tests: layout audit on every screen at 13 window sizes x text 1.0/1.5, plus a "dimension sweep" (9 widths x 8 heights x 2 scales from 280x260 to 1366x1200) for Vault, Photos, Files, About, Settings, Export, Import, Duplicates, PIN and the game. The "no text cut off vertically" check applies to fixed screens only at heights >= 520 (below that they scroll).
- New tests: test/premium_ui_test.dart (Files folder migration safety, day grouping/labels, file filters, version/paper/no-thumbnail guards) and the functional UI tests for hero tiles, always-present Files, filter chips, search, section headers, selection bar, drag-to-select, About and reduced motion in test/ui_audit_test.dart.

## Update 2026-12-06: viewer swipe navigation
- Viewer PageView: finger-following swipe for photos, videos, PDFs; bouncing physics at first/last file (no wrap). Counter and Previous/Next buttons share `_i`.
- Native video swallowed swipes: the platform view now gets `ViewerSwipeRecognizer` (ignores the bottom 110dp so the seek bar works). Recognizer only announces the drag start; the viewer's own Listener then drives the PageController (a video disposed mid-swipe cannot strand the drag).
- Zoomed photo: pan moves the image; a one-finger push outward at the left/right image edge hands over to the pager. Pinch/double-tap untouched.
- Players/PDF start only when the pager has settled (`_ready`); the old one is disposed as soon as the page changes. Move/Delete/Restore drop the item from the list and keep the index valid.
- Tests: `viewer swipe` group in test/ui_audit_test.dart (uses `ViewerScreen.debugVideoBuilder` probe + PNG getPhoto mock) and a `viewer-video` screen in the layout audit.

## Update 2026-12-06 (2): PDF zoom, video formats, version
- PDF viewer zoom (viewer.dart `_PdfPageState`): raw-pointer pinch (two fingers, focal-point preserving, max 4x), raw-pointer double tap (1x <-> 2.5x, animated), pan via horizontal scroller + page list. Pager is locked for the whole pinch (`onZoom(true)`), and while zoomed the file changes only when a one-finger push goes outward at the left/right edge. Render resolution steps up after the gesture ends. Tests: `pdf zoom` group in test/ui_audit_test.dart.
- Video: VideoViewFactory uses DefaultExtractorsFactory + AviExtractor (not in the default list), CBR seeking, decoder fallback on. Static guard test/video_formats_test.dart. Kotlin is only compiled on CI.
- Secret hold was already raw-pointer (lib/game/secret_hold.dart, 3 s, slop 18, light haptic, tests in test/secret_hold_test.dart).
- Version 1.2.0+110 in pubspec (CI overrides the build number with 101 + run number; last installed CI build was run 8).
