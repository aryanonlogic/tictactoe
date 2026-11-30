import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../design.dart';
import '../format.dart';
import '../native.dart';
import '../ui.dart';
import 'busy_overlay.dart';
import 'duplicates_screen.dart';
import 'pin_screen.dart';
import 'vault_flow.dart';
import 'widgets.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const Map<int, String> _autoLockOptions = <int, String>{
    0: 'Immediately',
    30: 'After 30 seconds',
    60: 'After 1 minute',
    300: 'After 5 minutes',
  };

  AppSettings get _s => session.settings;
  bool get _real => !session.vault.isDecoy;
  bool _hasDecoy = false;

  @override
  void initState() {
    super.initState();
    if (_real) {
      Native.hasDecoy().then((v) {
        if (mounted) setState(() => _hasDecoy = v);
      }).catchError((Object _) {});
    }
  }

  Future<bool> _confirmPin() async {
    final ok = await Navigator.of(context).push<bool>(fadeRoute<bool>(
        const PinScreen(mode: PinMode.verify, heading: 'Confirm with PIN')));
    return ok == true && mounted;
  }

  Future<void> _changePin() async {
    final nav = Navigator.of(context);
    final ok = await nav.push<bool>(fadeRoute<bool>(
        const PinScreen(mode: PinMode.verify, heading: 'Current PIN')));
    if (ok != true || !mounted) return;
    final done = await nav.push<bool>(fadeRoute<bool>(
        const PinScreen(mode: PinMode.setup, heading: 'New PIN')));
    if (done == true && mounted) snack(context, 'PIN changed');
  }

  Future<void> _autoLock() async {
    final v = await showGlassSheet<int>(
      context: context,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SheetTitle('Auto Lock'),
              for (final e in _autoLockOptions.entries)
                SheetRow(
                  icon: e.key == _s.autoLockSec
                      ? Icons.check
                      : Icons.timer_outlined,
                  label: e.value,
                  onTap: () => Navigator.pop(ctx, e.key),
                ),
              const Padding(
                padding: EdgeInsets.fromLTRB(Sp.x24, Sp.x4, Sp.x24, Sp.x16),
                child: Text(
                  'How long the vault stays open after you leave the app. It also locks right away if the app closes.',
                  style: Ty.footnote,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (v == null) return;
    _s.autoLockSec = v;
    unawaited(_s.save());
    if (mounted) setState(() {});
  }

  void _togglePanic(bool on) {
    HapticFeedback.selectionClick();
    _s.panicLock = on;
    unawaited(_s.save());
    session.syncPanic();
    setState(() {});
  }

  void _toggleCompat(bool on) {
    HapticFeedback.selectionClick();
    _s.shareCompat = on;
    unawaited(_s.save());
    setState(() {});
  }

  Future<void> _decoy() async {
    if (_hasDecoy) {
      final a = await showGlassSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.only(bottom: Sp.x12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SheetTitle('Decoy vault'),
                SheetRow(
                    icon: Icons.pin_outlined,
                    label: 'Change decoy PIN',
                    onTap: () => Navigator.pop(ctx, 'change')),
                SheetRow(
                    icon: Icons.delete_outline,
                    label: 'Remove decoy vault',
                    destructive: true,
                    onTap: () => Navigator.pop(ctx, 'remove')),
              ],
            ),
          ),
        ),
      );
      if (a == null || !mounted) return;
      if (a == 'remove') {
        if (!await confirmDialog(context,
            title: 'Remove decoy vault?',
            body: 'Its files are deleted. Your real vault is untouched.',
            confirm: 'Remove')) {
          return;
        }
        await Native.removeDecoy();
        if (mounted) setState(() => _hasDecoy = false);
        return;
      }
    } else {
      final go = await confirmDialog(
        context,
        title: 'Set up a decoy vault',
        body:
            'A second PIN opens a separate, fake vault with its own key. Anything imported while it is open stays in the decoy. '
            'Pick a PIN different from your real one.',
        confirm: 'Choose decoy PIN',
      );
      if (!go || !mounted) return;
    }
    final done = await Navigator.of(context).push<bool>(fadeRoute<bool>(
        const PinScreen(mode: PinMode.decoy, heading: 'Decoy PIN')));
    if (done == true && mounted) {
      setState(() => _hasDecoy = true);
      snack(context, 'Decoy vault ready');
    }
  }

  Future<String?> _passphrase({required bool confirm}) async {
    final a = TextEditingController();
    final b = TextEditingController();
    String? err;
    final r = await showGlassDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(Rad.lg)),
          title: Text(confirm ? 'Backup passphrase' : 'Enter passphrase',
              style: Ty.headline),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (confirm)
                  const Padding(
                    padding: EdgeInsets.only(bottom: Sp.x12),
                    child: Text(
                        'There is no recovery. Without this passphrase the backup can’t be opened.',
                        style: Ty.footnote),
                  ),
                TextField(
                    controller: a,
                    obscureText: true,
                    autofocus: true,
                    decoration: const InputDecoration(hintText: 'Passphrase')),
                if (confirm) ...[
                  const SizedBox(height: Sp.x8),
                  TextField(
                      controller: b,
                      obscureText: true,
                      decoration:
                          const InputDecoration(hintText: 'Repeat passphrase')),
                ],
                if (err != null)
                  Padding(
                      padding: const EdgeInsets.only(top: Sp.x8),
                      child: Text(err!, style: Ty.footnote)),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            TextButton(
              onPressed: () {
                if (confirm && a.text.length < 8) {
                  set(() => err = 'Use at least 8 characters');
                } else if (confirm && a.text != b.text) {
                  set(() => err = 'Passphrases don’t match');
                } else if (a.text.isEmpty) {
                  set(() => err = 'Enter the passphrase');
                } else {
                  Navigator.pop(ctx, a.text);
                }
              },
              child: const Text('Continue',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
    a.dispose();
    b.dispose();
    return r;
  }

  Future<void> _export() async {
    final pass = await _passphrase(confirm: true);
    if (pass == null || !mounted) return;
    final uri = await session.external(() => Native.backupPick('export'));
    if (uri == null || !mounted) return;
    try {
      await session.external(() => session.vault.exportBackup(uri, pass));
      if (mounted) snack(context, 'Backup saved');
    } catch (e) {
      if (mounted) snack(context, 'Backup failed. Nothing was changed.');
    }
  }

  Future<void> _import() async {
    final uri = await session.external(() => Native.backupPick('import'));
    if (uri == null || !mounted) return;
    final pass = await _passphrase(confirm: false);
    if (pass == null || !mounted) return;
    try {
      final r =
          await session.external(() => session.vault.importBackup(uri, pass));
      if (!mounted) return;
      snack(
        context,
        r.failed > 0
            ? 'Restored ${r.imported}. ${r.failed} failed verification and were discarded.'
            : 'Restored ${r.imported} verified${r.skipped > 0 ? ' · ${r.skipped} already here' : ''}',
      );
    } catch (e) {
      if (mounted) {
        snack(
            context,
            e.toString().contains('TAMPER')
                ? 'Wrong passphrase, or the backup is damaged'
                : 'Couldn’t read that backup');
      }
    }
  }

  Future<void> _restoreAll() async {
    final n = session.vault.items.length;
    if (n == 0) {
      snack(context, 'The vault is empty');
      return;
    }
    final ok = await confirmDialog(
      context,
      title: 'Restore all $n ${n == 1 ? 'file' : 'files'}?',
      body:
          'Everything is copied to your gallery in small batches, in the background, and removed from the vault only after each copy is verified.',
      confirm: 'Restore all',
    );
    if (!ok || !mounted || !await _confirmPin()) return;
    unawaited(session.vault.restoreAll());
    if (mounted) snack(context, 'Restoring in the background');
  }

  Future<void> _clear() async {
    final ok = await confirmDialog(
      context,
      title: 'Clear vault data?',
      body:
          'Every file and folder in this vault will be permanently deleted. Your PIN stays.',
      confirm: 'Continue',
    );
    if (!ok || !mounted || !await _confirmPin()) return;
    try {
      await session.vault.wipe();
      if (mounted) snack(context, 'Vault cleared');
    } catch (e) {
      if (mounted) snack(context, 'Couldn’t clear the vault');
    }
  }

  void _about() {
    showGlassDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(Rad.lg)),
        title: const Text('Tic Tac Toe', style: Ty.headline),
        content: const Text(
          'Version 1.1.0\n\nEverything stays on this device. No internet access, no analytics.',
          style: Ty.subhead,
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('OK'))
        ],
      ),
    );
  }

  Widget _switch(bool v, ValueChanged<bool> f) => Switch(
        value: v,
        onChanged: f,
        activeThumbColor: Colors.white,
        activeTrackColor: kInk,
        inactiveThumbColor: Colors.white,
        inactiveTrackColor: const Color(0xFFBDBDB8),
        trackOutlineColor:
            const WidgetStatePropertyAll<Color>(Colors.transparent),
      );

  Widget _group(List<Widget> rows) {
    final out = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) out.add(const Divider(indent: 58));
      out.add(rows[i]);
    }
    return GlassPanel(radius: Rad.lg, child: Column(children: out));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  children: [
                    VTopBar(
                        title: 'Settings',
                        onBack: () => Navigator.of(context).pop()),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(
                            Sp.gutter, 0, Sp.gutter, Sp.x32),
                        children: [
                          const SectionLabel('Security'),
                          _group([
                            RowTile(
                                icon: Icons.lock_outline,
                                title: 'Change PIN',
                                onTap: _changePin),
                            RowTile(
                              icon: Icons.timer_outlined,
                              title: 'Auto Lock',
                              subtitle: _autoLockOptions[_s.autoLockSec] ??
                                  'Immediately',
                              onTap: _autoLock,
                            ),
                            RowTile(
                              icon: Icons.vibration,
                              title: 'Panic Lock',
                              subtitle:
                                  'Shake the phone or lay it face down to lock instantly',
                              trailing: _switch(_s.panicLock, _togglePanic),
                              onTap: () => _togglePanic(!_s.panicLock),
                            ),
                            if (_real)
                              RowTile(
                                icon: Icons.layers_outlined,
                                title: 'Decoy Vault',
                                subtitle: _hasDecoy
                                    ? 'On · opens with its own PIN'
                                    : 'A second PIN that opens a fake vault',
                                onTap: _decoy,
                              ),
                            if (_real)
                              RowTile(
                                icon: Icons.report_gmailerrorred_outlined,
                                title: 'Intruder Log',
                                subtitle: 'Wrong PIN attempts',
                                onTap: () => Navigator.of(context).push(
                                    fadeRoute<void>(const IntruderLogScreen())),
                              ),
                          ]),
                          const SectionLabel('Files'),
                          _group([
                            RowTile(
                              icon: Icons.content_copy_outlined,
                              title: 'Find Duplicates',
                              subtitle: 'Same file stored more than once',
                              onTap: () => Navigator.of(context).push(
                                  fadeRoute<void>(const DuplicatesScreen())),
                            ),
                            RowTile(
                              icon: Icons.ios_share,
                              title: 'Compatibility Sharing',
                              subtitle:
                                  'Use a short-lived temporary copy if an app can’t open shared files',
                              trailing: _switch(_s.shareCompat, _toggleCompat),
                              onTap: () => _toggleCompat(!_s.shareCompat),
                            ),
                            RowTile(
                              icon: Icons.unarchive_outlined,
                              title: 'Restore All to Gallery',
                              subtitle:
                                  'Move every file back, in the background',
                              onTap: _restoreAll,
                            ),
                          ]),
                          const SectionLabel('Backup'),
                          _group([
                            RowTile(
                                icon: Icons.file_upload_outlined,
                                title: 'Export Backup',
                                subtitle: 'One encrypted .vault file',
                                onTap: _export),
                            RowTile(
                                icon: Icons.file_download_outlined,
                                title: 'Import Backup',
                                subtitle: 'Verified after import',
                                onTap: _import),
                          ]),
                          const SectionLabel('Other'),
                          _group([
                            RowTile(
                                icon: Icons.delete_sweep_outlined,
                                title: 'Clear Vault Data',
                                onTap: _clear),
                            RowTile(
                                icon: Icons.info_outline,
                                title: 'About',
                                onTap: _about),
                          ]),
                        ],
                      ),
                    ),
                    const RestoreBanner(),
                  ],
                ),
              ),
            ),
          ),
          const BusyOverlay(),
        ],
      ),
    );
  }
}

class IntruderLogScreen extends StatefulWidget {
  const IntruderLogScreen({super.key});

  @override
  State<IntruderLogScreen> createState() => _IntruderLogScreenState();
}

class _IntruderLogScreenState extends State<IntruderLogScreen> {
  late Future<({int count, List<int> times})> _f = Native.intruderLog();

  String _when(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${fmtDate(ms)} · ${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              children: [
                VTopBar(
                  title: 'Intruder Log',
                  subtitle: 'Wrong PIN attempts, newest first',
                  onBack: () => Navigator.of(context).pop(),
                  actions: [
                    TextButton(
                      onPressed: () async {
                        await Native.clearIntruderLog();
                        if (mounted) setState(() => _f = Native.intruderLog());
                      },
                      child: const Text('Clear'),
                    ),
                  ],
                ),
                Expanded(
                  child: FutureBuilder<({int count, List<int> times})>(
                    future: _f,
                    builder: (context, snap) {
                      if (!snap.hasData) {
                        return const Center(
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: kInk));
                      }
                      final r = snap.data!;
                      if (r.count == 0) {
                        return const EmptyState(
                          icon: Icons.verified_user_outlined,
                          title: 'No wrong attempts',
                          message:
                              'If someone enters a wrong PIN, the time is recorded here.',
                        );
                      }
                      final times = r.times.reversed.toList();
                      return ListView(
                        padding: const EdgeInsets.fromLTRB(
                            Sp.gutter, Sp.x4, Sp.gutter, Sp.x32),
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                                Sp.x4, 0, Sp.x4, Sp.x12),
                            child: Text(
                                '${r.count} wrong ${r.count == 1 ? 'attempt' : 'attempts'}',
                                style: Ty.title),
                          ),
                          GlassPanel(
                            radius: Rad.lg,
                            child: Column(
                              children: [
                                for (var i = 0; i < times.length; i++) ...[
                                  if (i > 0) const Divider(indent: Sp.x20),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: Sp.x20, vertical: Sp.x12),
                                    child: Row(
                                      children: [
                                        Expanded(
                                            child: Text(_when(times[i]),
                                                style: Ty.body)),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
