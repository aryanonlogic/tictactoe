import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'native.dart';
import 'vault/vault_controller.dart';

final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();

/// Plain settings + game stats, stored sealed by the Android Keystore.
class AppSettings extends ChangeNotifier {
  int autoLockSec = 0; // 0 = as soon as the app leaves the foreground
  String mode = 'ai'; // ai | two
  String difficulty = 'hard'; // easy | normal | hard
  int wins = 0;
  int losses = 0;
  int draws = 0;
  bool panicLock = false; // shake or face-down locks the vault instantly
  bool shareCompat =
      false; // sharing uses a short-lived temp copy instead of streaming

  static Future<AppSettings> load() async {
    final s = AppSettings();
    try {
      final raw = await Native.getSettings();
      if (raw != null && raw.isNotEmpty) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        s.autoLockSec = (m['autoLock'] as num?)?.toInt() ?? 0;
        s.mode = (m['mode'] as String?) ?? 'ai';
        s.difficulty = (m['difficulty'] as String?) ?? 'hard';
        s.wins = (m['wins'] as num?)?.toInt() ?? 0;
        s.losses = (m['losses'] as num?)?.toInt() ?? 0;
        s.draws = (m['draws'] as num?)?.toInt() ?? 0;
        s.panicLock = m['panic'] == true;
        s.shareCompat = m['shareCompat'] == true;
      }
    } catch (_) {
      // fall back to defaults
    }
    return s;
  }

  Future<void> save() async {
    notifyListeners();
    try {
      await Native.saveSettings(jsonEncode(<String, dynamic>{
        'autoLock': autoLockSec,
        'mode': mode,
        'difficulty': difficulty,
        'wins': wins,
        'losses': losses,
        'draws': draws,
        'panic': panicLock,
        'shareCompat': shareCompat,
      }));
    } catch (_) {
      // non-fatal
    }
  }
}

late VaultSession session;

/// Owns the vault state and locks it when the app is backgrounded.
class VaultSession with WidgetsBindingObserver {
  VaultSession(this.settings) {
    Native.onPanic = panic;
    Native.onProgress = (op, d, t) => vault.progressTick(d, t);
  }

  final AppSettings settings;
  final VaultController vault = VaultController();

  int _busy = 0;
  DateTime _graceUntil = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _pausedAt;
  Timer? _timer;

  bool get unlocked => vault.unlocked;

  /// Result of the last successful PIN check (which vault opened, whether old-format files need migrating).
  PinResult? lastAuth;

  /// True while another app is reading a shared file from us; the vault must stay open until we are back.
  bool _sharing = false;
  Timer? _shareTimer;

  /// Call right before handing a file to the share sheet. Auto-lock is held back (at most 5 minutes)
  /// so the receiving app can read the stream; when the user returns the share ends and its data is wiped.
  void beginShare() {
    _sharing = true;
    _shareTimer?.cancel();
    _shareTimer = Timer(const Duration(minutes: 5), () {
      _sharing = false;
      if (unlocked) lock();
    });
  }

  void _endShare() {
    if (!_sharing) return;
    _sharing = false;
    _shareTimer?.cancel();
    Timer(const Duration(seconds: 20), () => Native.endShare());
  }

  bool _transferring = false;
  bool _background = false;

  /// An export / import runs in a foreground service: keep the vault open while the app is in the background, and lock
  /// as soon as it finishes if the user has not come back.
  void beginTransfer() => _transferring = true;

  void endTransfer() {
    _transferring = false;
    if (_background && unlocked) lock();
  }

  /// Panic lock: wipe everything now and go back to the game.
  void panic() {
    if (unlocked) lock();
  }

  /// Keeps the shake / face-down sensor on only while the vault is open and the setting is enabled.
  void syncPanic() => Native.setPanic(unlocked && settings.panicLock);

  /// Wrap anything that opens another Android screen (pickers, camera, delete dialog) so it doesn't trigger a lock.
  Future<T> external<T>(Future<T> Function() f) async {
    _busy++;
    try {
      return await f();
    } finally {
      _busy--;
      _graceUntil = DateTime.now().add(const Duration(seconds: 2));
    }
  }

  /// For hand-offs we can't await (the share sheet).
  void suppressFor(Duration d) => _graceUntil = DateTime.now().add(d);

  void lock() {
    _timer?.cancel();
    _shareTimer?.cancel();
    _sharing = false;
    _transferring = false;
    _pausedAt = null;
    lastAuth = null;
    vault.lock();
    Native
        .lock(); // wipes the master key, decrypted caches, PDF handles and share copies on the native side
    Native.setPanic(false);
    navKey.currentState?.popUntil((r) => r.isFirst);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _background = true;
      if (!unlocked) return;
      final now = DateTime.now();
      // drop every decrypted image from memory the moment we leave the foreground
      ThumbCache.clear();
      PhotoCache.clear();
      if (_sharing || _transferring) {
        _pausedAt = null;
        return;
      }
      if (_busy > 0) {
        _pausedAt = null;
        return;
      }
      _timer?.cancel();
      final base = now.isBefore(_graceUntil) ? _graceUntil : now;
      _pausedAt = base;
      final wait =
          base.difference(now) + Duration(seconds: settings.autoLockSec);
      if (wait <= Duration.zero) {
        lock();
      } else {
        _timer = Timer(wait, () {
          if (_pausedAt != null && unlocked) lock();
        });
      }
    } else if (state == AppLifecycleState.resumed) {
      _background = false;
      _endShare();
      _timer?.cancel();
      final p = _pausedAt;
      _pausedAt = null;
      if (unlocked && p != null) {
        final away = DateTime.now().difference(p);
        if (away >= Duration(seconds: settings.autoLockSec)) lock();
      }
    } else if (state == AppLifecycleState.detached) {
      if (unlocked) lock();
    }
  }
}
