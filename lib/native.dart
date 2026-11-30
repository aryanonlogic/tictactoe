import 'dart:async';
import 'dart:collection';

import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

class PinResult {
  const PinResult({
    required this.ok,
    required this.lockMs,
    required this.left,
    this.dev = false,
    this.profile,
    this.legacy = false,
  });
  final bool ok;
  final bool dev;
  final int lockMs;
  final int left;

  /// 'real' | 'decoy' (what the PIN opened)
  final String? profile;

  /// Files from the previous storage format still need migrating.
  final bool legacy;
}

class DeleteResult {
  const DeleteResult(this.status, this.message);

  /// deleted | cancelled | failed | unsupported
  final String status;
  final String? message;
}

class PdfDoc {
  const PdfDoc(this.handle, this.pages);
  final int handle;
  final int pages;
}

/// Live state of a running (or just finished) export / import, polled from the foreground service.
class TransferStatus {
  const TransferStatus({
    this.phase = 'idle',
    this.bytes = 0,
    this.total = 0,
    this.part = 0,
    this.parts = 0,
    this.file = '',
    this.code = '',
    this.etaSec = 0,
    this.elapsedSec = 0,
    this.verified = false,
    this.kind = '',
    this.result = const <String, dynamic>{},
  });

  /// idle | export | verify | import | done | error | cancelled | paused
  final String phase;
  final int bytes;
  final int total;
  final int part;
  final int parts;
  final String file;
  final String code;
  final int etaSec;
  final int elapsedSec;
  final bool verified;
  final String kind;
  final Map<String, dynamic> result;

  bool get running =>
      phase == 'export' || phase == 'verify' || phase == 'import';
  bool get finished =>
      phase == 'done' ||
      phase == 'error' ||
      phase == 'cancelled' ||
      phase == 'paused';
  double get fraction => total <= 0 ? 0 : (bytes / total).clamp(0.0, 1.0);

  factory TransferStatus.fromMap(Map<String, dynamic> m) => TransferStatus(
        phase: (m['phase'] as String?) ?? 'idle',
        bytes: (m['bytes'] as num?)?.toInt() ?? 0,
        total: (m['total'] as num?)?.toInt() ?? 0,
        part: (m['part'] as num?)?.toInt() ?? 0,
        parts: (m['parts'] as num?)?.toInt() ?? 0,
        file: (m['file'] as String?) ?? '',
        code: (m['code'] as String?) ?? '',
        etaSec: (m['etaSec'] as num?)?.toInt() ?? 0,
        elapsedSec: (m['elapsedSec'] as num?)?.toInt() ?? 0,
        verified: m['verified'] == true,
        kind: (m['kind'] as String?) ?? '',
        result: m['result'] is Map
            ? Map<String, dynamic>.from(m['result'] as Map)
            : const <String, dynamic>{},
      );
}

class BackupImportResult {
  const BackupImportResult(this.indexJson, this.hashes, this.skipped);
  final String indexJson;
  final Map<String, String> hashes;
  final List<String> skipped;
}

/// Thin typed wrapper over the Kotlin side (crypto, storage, pickers, sharing).
class Native {
  static const MethodChannel _ch = MethodChannel('com.lucenq.tictactoe/native');
  static void Function()? onShared;
  static void Function()? onPanic;
  static void Function(String op, int done, int total)? onProgress;

  static void init() {
    _ch.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'shared':
          onShared?.call();
        case 'panic':
          onPanic?.call();
        case 'progress':
          final m = call.arguments as Map<Object?, Object?>;
          onProgress?.call(m['op'] as String, (m['done'] as num).toInt(),
              (m['total'] as num).toInt());
      }
      return null;
    });
  }

  // ---- PIN / session ----
  static Future<bool> hasPin() async =>
      (await _ch.invokeMethod<bool>('hasPin')) ?? false;

  /// Sets the PIN of the open vault (or creates the first one). Returns false when the PIN is used by the other vault.
  static Future<bool> setPin(String pin) async {
    final m =
        await _ch.invokeMapMethod<String, dynamic>('setPin', {'pin': pin});
    return m == null || m['ok'] != false;
  }

  static Future<PinResult> verifyPin(String pin, {bool dev = false}) async {
    final m = await _ch.invokeMapMethod<String, dynamic>(
        'verifyPin', {'pin': pin, 'dev': dev});
    return PinResult(
      ok: m?['ok'] == true,
      lockMs: (m?['lockMs'] as num?)?.toInt() ?? 0,
      left: (m?['left'] as num?)?.toInt() ?? 0,
      dev: m?['dev'] == true,
      profile: m?['profile'] as String?,
      legacy: m?['legacy'] == true,
    );
  }

  static Future<void> lock() async {
    try {
      await _ch.invokeMethod<void>('lock');
    } catch (_) {}
  }

  static Future<bool> hasDecoy() async =>
      (await _ch.invokeMethod<bool>('hasDecoy')) ?? false;

  static Future<bool> setDecoyPin(String pin) async {
    final m =
        await _ch.invokeMapMethod<String, dynamic>('setDecoyPin', {'pin': pin});
    return m == null || m['ok'] != false;
  }

  static Future<void> removeDecoy() => _ch.invokeMethod<void>('removeDecoy');

  static Future<({int count, List<int> times})> intruderLog() async {
    final m = await _ch.invokeMapMethod<String, dynamic>('intruderLog');
    return (
      count: (m?['count'] as num?)?.toInt() ?? 0,
      times: ((m?['times'] as List?) ?? const <Object?>[])
          .map((e) => (e as num).toInt())
          .toList(),
    );
  }

  static Future<void> clearIntruderLog() =>
      _ch.invokeMethod<void>('clearIntruderLog');
  static Future<void> setPanic(bool on) =>
      _ch.invokeMethod<void>('setPanic', {'on': on});

  // ---- settings / index ----
  static Future<String?> getSettings() =>
      _ch.invokeMethod<String>('getSettings');
  static Future<void> saveSettings(String json) =>
      _ch.invokeMethod<void>('saveSettings', {'json': json});
  static Future<String?> loadIndex() => _ch.invokeMethod<String>('loadIndex');
  static Future<void> saveIndex(String json) =>
      _ch.invokeMethod<void>('saveIndex', {'json': json});
  static Future<void> cleanupOrphans(List<String> ids) =>
      _ch.invokeMethod<void>('cleanupOrphans', {'ids': ids});
  static Future<void> deleteBlobs(List<String> ids) =>
      _ch.invokeMethod<void>('deleteBlobs', {'ids': ids});
  static Future<void> wipeAll() => _ch.invokeMethod<void>('wipeAll');

  // ---- media ----
  static Future<Uint8List?> getThumb(String id, String mime, int px) => _ch
      .invokeMethod<Uint8List>('getThumb', {'id': id, 'mime': mime, 'px': px});

  static Future<Uint8List?> getPoster(String id) =>
      _ch.invokeMethod<Uint8List>('getPoster', {'id': id});

  static Future<Uint8List?> getPhoto(String id, String mime, int maxSide) =>
      _ch.invokeMethod<Uint8List>(
          'getPhoto', {'id': id, 'mime': mime, 'maxSide': maxSide});

  static Future<String?> hashBlob(String id) =>
      _ch.invokeMethod<String>('hashBlob', {'id': id});

  static Future<List<String>> pick(String kind) async =>
      (await _ch.invokeListMethod<String>('pick', {'kind': kind})) ??
      <String>[];

  static Future<String?> capture(String kind) =>
      _ch.invokeMethod<String>('capture', {'kind': kind});
  static Future<void> purgeCapture() => _ch.invokeMethod<void>('purgeCapture');

  static Future<List<Map<dynamic, dynamic>>> importUris(
          List<String> uris, List<String> known) async =>
      (await _ch.invokeListMethod<Map<dynamic, dynamic>>(
          'importUris', {'uris': uris, 'known': known})) ??
      <Map<dynamic, dynamic>>[];

  static Future<DeleteResult> deleteOriginals(List<String> uris) async {
    final m = await _ch
        .invokeMapMethod<String, dynamic>('deleteOriginals', {'uris': uris});
    return DeleteResult(
        (m?['status'] as String?) ?? 'failed', m?['message'] as String?);
  }

  static Future<List<String>> restore(List<Map<String, String>> items) async =>
      (await _ch.invokeListMethod<String>('restore', {'items': items})) ??
      <String>[];

  // ---- pdf ----
  static Future<PdfDoc> pdfOpen(String id) async {
    final m = await _ch.invokeMapMethod<String, dynamic>('pdfOpen', {'id': id});
    return PdfDoc((m!['handle'] as num).toInt(), (m['pages'] as num).toInt());
  }

  static Future<List<double>> pdfSize(int handle, int index) async =>
      ((await _ch.invokeListMethod<double>(
              'pdfSize', {'handle': handle, 'index': index})) ??
          <double>[1, 1.414]);

  static Future<Uint8List?> pdfPage(int handle, int index, int width) =>
      _ch.invokeMethod<Uint8List>(
          'pdfPage', {'handle': handle, 'index': index, 'width': width});

  static Future<void> pdfClose(int handle) =>
      _ch.invokeMethod<void>('pdfClose', {'handle': handle});

  // ---- share out ----
  static Future<void> share(List<Map<String, String>> items,
          {bool compat = false}) =>
      _ch.invokeMethod<void>('share', {'items': items, 'compat': compat});

  static Future<void> endShare() => _ch.invokeMethod<void>('endShare');
  static Future<void> setSecure(bool on) =>
      _ch.invokeMethod<void>('setSecure', {'on': on});

  // ---- device info ----
  static Future<int?> storageFree() async {
    try {
      return (await _ch.invokeMethod<num>('storageFree'))?.toInt();
    } catch (_) {
      return null;
    }
  }

  static Future<String?> appVersion() async {
    try {
      return await _ch.invokeMethod<String>('appVersion');
    } catch (_) {
      return null;
    }
  }

  // ---- share in (from other apps) ----
  static Future<List<String>> takeShared() async =>
      (await _ch.invokeListMethod<String>('takeShared')) ?? <String>[];

  static Future<void> clearShared() => _ch.invokeMethod<void>('clearShared');

  // ---- migration of the previous storage format ----
  static Future<String?> legacyIndex() =>
      _ch.invokeMethod<String>('legacyIndex');

  static Future<bool> migrateBlob(String id, String? hash) async =>
      (await _ch.invokeMethod<bool>('migrateBlob', {'id': id, 'hash': hash})) ??
      false;

  static Future<void> finishMigration() =>
      _ch.invokeMethod<void>('finishMigration');

  // ---- vault export / import (multi-part, foreground service) ----
  static Future<String?> transferPickTree() =>
      _ch.invokeMethod<String>('transferPickTree');

  static Future<List<String>> transferPickFiles() async =>
      (await _ch.invokeListMethod<String>('transferPickFiles')) ?? <String>[];

  static Future<Map<String, dynamic>> transferScan(
          {String? tree, List<String>? files}) async =>
      Map<String, dynamic>.from((await _ch.invokeMapMethod<String, dynamic>(
              'transferScan', {'tree': tree, 'files': files})) ??
          <String, dynamic>{});

  static Future<Map<String, dynamic>> transferOpen(
          List<String> parts, String pass) async =>
      Map<String, dynamic>.from((await _ch.invokeMapMethod<String, dynamic>(
              'transferOpen', {'parts': parts, 'pass': pass})) ??
          <String, dynamic>{});

  static Future<Map<String, dynamic>> exportInfo() async =>
      Map<String, dynamic>.from(
          (await _ch.invokeMapMethod<String, dynamic>('exportInfo')) ??
              <String, dynamic>{});

  static Future<void> exportDiscard() =>
      _ch.invokeMethod<void>('exportDiscard');

  static Future<void> exportStart({
    required String tree,
    required String pass,
    required List<Map<String, Object?>> folders,
    required List<Map<String, Object?>> items,
    required bool resume,
  }) =>
      _ch.invokeMethod<void>('exportStart', {
        'tree': tree,
        'pass': pass,
        'folders': folders,
        'items': items,
        'resume': resume
      });

  static Future<void> importStart(
          List<String> parts, String pass, List<String> ids) =>
      _ch.invokeMethod<void>(
          'importStart', {'parts': parts, 'pass': pass, 'ids': ids});

  static Future<TransferStatus> transferStatus() async =>
      TransferStatus.fromMap(
          (await _ch.invokeMapMethod<String, dynamic>('transferStatus')) ??
              <String, dynamic>{});

  static Future<void> transferCancel() =>
      _ch.invokeMethod<void>('transferCancel');
  static Future<void> transferFinish() =>
      _ch.invokeMethod<void>('transferFinish');
  static Future<void> transferReset() =>
      _ch.invokeMethod<void>('transferReset');

  /// Old single-file backups (made by the previous version) still import through this.
  static Future<BackupImportResult> backupImport(
      String uri, String pass) async {
    final m = await _ch.invokeMapMethod<String, dynamic>(
        'backupImport', {'uri': uri, 'pass': pass});
    return BackupImportResult(
      m!['index'] as String,
      (m['hashes'] as Map<Object?, Object?>)
          .map((k, v) => MapEntry(k as String, v as String)),
      ((m['skipped'] as List?) ?? const <Object?>[]).cast<String>(),
    );
  }
}

/// In-memory thumbnails only: decrypted, downscaled, LRU by bytes, never written to disk, wiped on lock/background.
class ThumbCache {
  static const int maxBytes = 24 * 1024 * 1024;
  static const int px = 256;
  static final LinkedHashMap<String, Uint8List?> _map =
      LinkedHashMap<String, Uint8List?>();
  static final Map<String, Future<Uint8List?>> _pending =
      <String, Future<Uint8List?>>{};
  static final ListQueue<_Job> _queue = ListQueue<_Job>();
  static int _bytes = 0;
  static int _running = 0;
  static int _epoch = 0;

  static bool has(String id) => _map.containsKey(id);

  static Uint8List? peek(String id) {
    if (!_map.containsKey(id)) return null;
    final v = _map.remove(id);
    _map[id] = v; // touch: most recently used
    return v;
  }

  static int get cachedBytes => _bytes;
  static int get cachedCount => _map.length;

  /// Newest request first (LIFO): while flinging, tiles that scrolled past are dropped before they cost any work.
  static Future<Uint8List?> load(String id, String mime, {ThumbToken? token}) {
    if (_map.containsKey(id)) return Future<Uint8List?>.value(peek(id));
    final p = _pending[id];
    if (p != null) return p;
    final c = Completer<Uint8List?>();
    _pending[id] = c.future;
    _queue.addLast(_Job(id, mime, c, token, _epoch));
    _pump();
    return c.future;
  }

  static void _pump() {
    while (_running < 3 && _queue.isNotEmpty) {
      final j = _queue.removeLast();
      if (j.epoch != _epoch || (j.token?.cancelled ?? false)) {
        _pending.remove(j.id);
        j.c.complete(null);
        continue;
      }
      _running++;
      Native.getThumb(j.id, j.mime, px)
          .then<Uint8List?>((v) => v, onError: (Object _) => null)
          .then((v) {
        _running--;
        if (j.epoch == _epoch) {
          _put(j.id, v);
        }
        _pending.remove(j.id);
        j.c.complete(j.epoch == _epoch ? v : null);
        _pump();
      });
    }
  }

  static void _put(String id, Uint8List? v) {
    _map[id] = v;
    _bytes += v?.length ?? 0;
    while (_bytes > maxBytes && _map.length > 1) {
      final k = _map.keys.first;
      _bytes -= _map.remove(k)?.length ?? 0;
    }
  }

  static void clear() {
    _epoch++;
    _map.clear();
    _pending.clear();
    _queue.clear();
    _bytes = 0;
    try {
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
    } catch (_) {}
  }
}

class _Job {
  _Job(this.id, this.mime, this.c, this.token, this.epoch);
  final String id;
  final String mime;
  final Completer<Uint8List?> c;
  final ThumbToken? token;
  final int epoch;
}

/// Lets a tile cancel its queued thumbnail request when it scrolls away.
class ThumbToken {
  bool cancelled = false;
}

/// Small LRU for full-screen photos so neighbours are ready when you swipe. Cleared on lock.
class PhotoCache {
  static const int keep = 5;
  static final LinkedHashMap<String, Future<Uint8List?>> _map =
      LinkedHashMap<String, Future<Uint8List?>>();

  static Future<Uint8List?> get(String id, String mime, int maxSide) {
    final k = '$id@$maxSide';
    final hit = _map.remove(k);
    if (hit != null) {
      _map[k] = hit;
      return hit;
    }
    final f = Native.getPhoto(id, mime, maxSide).catchError((Object _) => null);
    _map[k] = f;
    while (_map.length > keep) {
      _map.remove(_map.keys.first);
    }
    return f;
  }

  static void clear() {
    _map.clear();
    try {
      PaintingBinding.instance.imageCache
        ..clear()
        ..clearLiveImages();
    } catch (_) {}
  }
}
