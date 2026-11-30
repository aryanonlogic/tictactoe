import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../design.dart';
import '../format.dart';
import '../native.dart';
import '../ui.dart';
import 'actions.dart';
import 'busy_overlay.dart';
import 'models.dart';
import 'transfer.dart';
import 'widgets.dart';

String _treeLabel(String uri) {
  final last = Uri.decodeComponent(uri.split('/').last);
  final i = last.lastIndexOf(':');
  final n = i >= 0 ? last.substring(i + 1) : last;
  return n.isEmpty ? 'Selected folder' : n;
}

/// Passphrase input with a show/hide toggle (48 dp target).
class PassField extends StatefulWidget {
  const PassField(
      {super.key,
      required this.controller,
      required this.hint,
      this.onChanged,
      this.autofocus = false});
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String>? onChanged;
  final bool autofocus;

  @override
  State<PassField> createState() => _PassFieldState();
}

class _PassFieldState extends State<PassField> {
  bool _show = false;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      obscureText: !_show,
      autofocus: widget.autofocus,
      autocorrect: false,
      enableSuggestions: false,
      onChanged: widget.onChanged,
      style: Ty.body,
      decoration: InputDecoration(
        hintText: widget.hint,
        suffixIcon: IconButton(
          tooltip: _show ? 'Hide' : 'Show',
          onPressed: () => setState(() => _show = !_show),
          icon: Icon(
              _show ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              size: 20),
        ),
      ),
    );
  }
}

class StrengthMeter extends StatelessWidget {
  const StrengthMeter(this.level, {super.key});
  final int level;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < 4; i++) ...[
          Expanded(
            child: AnimatedContainer(
              duration: Mo.fast,
              height: 4,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(2),
                color: i < level ? kInk : const Color(0x1F000000),
              ),
            ),
          ),
          if (i < 3) const SizedBox(width: Sp.x4),
        ],
        const SizedBox(width: Sp.x12),
        Text(strengthLabel(level), style: Ty.footnote),
      ],
    );
  }
}

/// Bytes, percent, ETA, current file, cancel.
class TransferProgressCard extends StatelessWidget {
  const TransferProgressCard(
      {super.key, required this.status, required this.onCancel});
  final TransferStatus status;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final s = status;
    final title = switch (s.phase) {
      'verify' => 'Verifying every part…',
      'import' => 'Restoring files…',
      _ => 'Exporting…',
    };
    final pct = (s.fraction * 100).floor();
    return GlassPanel(
      radius: Rad.lg,
      padding: const EdgeInsets.all(Sp.x20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title, style: Ty.headline)),
              Text('$pct%', style: Ty.title),
            ],
          ),
          const SizedBox(height: Sp.x12),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: s.total <= 0 ? null : s.fraction,
              minHeight: 6,
              color: kInk,
              backgroundColor: const Color(0x1F000000),
            ),
          ),
          const SizedBox(height: Sp.x12),
          Text('${fmtSize(s.bytes)} of ${fmtSize(s.total)}', style: Ty.callout),
          const SizedBox(height: Sp.x2),
          Text(
            [
              if (s.parts > 1) 'Part ${s.part.clamp(1, s.parts)} of ${s.parts}',
              'About ${fmtEta(s.etaSec)} left',
            ].join(' · '),
            style: Ty.footnote,
          ),
          if (s.file.isNotEmpty) ...[
            const SizedBox(height: Sp.x8),
            Text(s.file,
                style: Ty.footnote,
                maxLines: 1,
                overflow: TextOverflow.ellipsis),
          ],
          const SizedBox(height: Sp.x16),
          Text(
            'You can lock the screen or switch apps. The transfer keeps running.',
            style: Ty.footnote,
          ),
          const SizedBox(height: Sp.x12),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(onPressed: onCancel, child: const Text('Cancel')),
          ),
        ],
      ),
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard(
      {required this.ok,
      required this.title,
      required this.message,
      this.actions = const <Widget>[]});
  final bool ok;
  final String title;
  final String message;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      radius: Rad.lg,
      padding: const EdgeInsets.all(Sp.x20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(ok ? Icons.check_circle_outline : Icons.error_outline,
              size: 36, color: kInk),
          const SizedBox(height: Sp.x12),
          Text(title, style: Ty.title),
          const SizedBox(height: Sp.x8),
          Text(message, style: Ty.subhead),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: Sp.x20),
            Wrap(spacing: Sp.x12, runSpacing: Sp.x8, children: actions),
          ],
        ],
      ),
    );
  }
}

/// Shared polling of the foreground service.
mixin _Polling<T extends StatefulWidget> on State<T> {
  Timer? _poll;
  TransferStatus st = const TransferStatus();

  void startPolling(void Function(TransferStatus) onUpdate) {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 500), (_) async {
      try {
        final s = await Native.transferStatus();
        if (!mounted) return;
        setState(() => st = s);
        onUpdate(s);
      } catch (_) {}
    });
  }

  void stopPolling() => _poll?.cancel();

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }
}

// ======================================================================= EXPORT

class ExportScreen extends StatefulWidget {
  const ExportScreen({super.key});

  @override
  State<ExportScreen> createState() => _ExportScreenState();
}

class _ExportScreenState extends State<ExportScreen>
    with _Polling<ExportScreen> {
  final TextEditingController _pass = TextEditingController();
  final TextEditingController _again = TextEditingController();
  String? _tree;
  Map<String, dynamic> _info = const <String, dynamic>{};
  bool _starting = false;
  bool _handled = false;

  @override
  void initState() {
    super.initState();
    Native.exportInfo().then((v) {
      if (mounted) setState(() => _info = v);
    }).catchError((Object _) {});
    Native.transferStatus().then((s) {
      if (!mounted) return;
      setState(() => st = s);
      if (s.running && s.kind == 'export') startPolling(_onStatus);
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    _pass.dispose();
    _again.dispose();
    super.dispose();
  }

  int get _level => passStrength(_pass.text);
  bool get _valid =>
      _tree != null && _pass.text.length >= 8 && _pass.text == _again.text;
  bool get _resumable => _info['resumable'] == true;

  void _onStatus(TransferStatus s) {
    if (s.finished && !_handled) {
      _handled = true;
      stopPolling();
      session.endTransfer();
      HapticFeedback.mediumImpact();
      Native.exportInfo().then((v) {
        if (mounted) setState(() => _info = v);
      }).catchError((Object _) {});
    }
  }

  Future<void> _pick() async {
    final u = await session.external(() => Native.transferPickTree());
    if (u != null && mounted) setState(() => _tree = u);
  }

  Future<void> _start({required bool resume}) async {
    if (!_valid || _starting) return;
    setState(() => _starting = true);
    final v = session.vault;
    try {
      await Native.exportStart(
        tree: _tree!,
        pass: _pass.text,
        resume: resume,
        folders: [
          for (final f in v.folders)
            {'id': f.id, 'name': f.name, 'created': f.created}
        ],
        items: [
          for (final it in v.items)
            {
              'id': it.id,
              'folder': it.folder ?? defaultFolderFor(it),
              'name': it.name,
              'mime': it.mime,
              'size': it.size,
              'added': it.added,
              'dur': it.durMs,
              'video': it.isVideo,
              'hash': it.hash.length == 64 ? it.hash : '',
            },
        ],
      );
      session.beginTransfer();
      _handled = false;
      setState(() => st = TransferStatus(
          phase: 'export',
          kind: 'export',
          total: v.items.fold<int>(0, (a, e) => a + e.size)));
      startPolling(_onStatus);
    } catch (e) {
      if (mounted) snack(context, 'Couldn’t start the export');
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _startOver() async {
    await Native.exportDiscard();
    final v = await Native.exportInfo();
    if (mounted) setState(() => _info = v);
  }

  Future<void> _done() async {
    await Native.transferReset();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final v = session.vault;
    final bytes = v.items.fold<int>(0, (a, e) => a + e.size);
    final parts = (bytes / 983040000).ceil().clamp(1, 100000);
    final active = st.kind == 'export' && (st.running || st.finished);
    return Scaffold(
      backgroundColor: kPaper,
      body: Stack(
        children: [
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  children: [
                    VTopBar(
                        title: 'Export Vault',
                        subtitle: 'Move everything to a new phone',
                        onBack: st.running
                            ? null
                            : () => Navigator.of(context).pop()),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(
                            Sp.gutter, Sp.x4, Sp.gutter, Sp.x32),
                        children: [
                          if (active) ..._status() else ..._setup(bytes, parts),
                        ],
                      ),
                    ),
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

  List<Widget> _status() {
    if (st.running) {
      return [
        TransferProgressCard(
            status: st, onCancel: () => Native.transferCancel())
      ];
    }
    if (st.phase == 'done') {
      final r = st.result;
      return [
        _ResultCard(
          ok: true,
          title: 'Export complete and verified',
          message:
              '${r['parts'] ?? st.parts} ${(r['parts'] ?? st.parts) == 1 ? 'part' : 'parts'} · ${fmtSize((r['bytes'] as num?)?.toInt() ?? st.total)}. '
              'Every part was read back and checked. Copy all of them to your new phone, then use Import Vault there.',
          actions: [PillButton(label: 'Done', width: 140, onPressed: _done)],
        ),
      ];
    }
    final canResume =
        (st.phase == 'paused' || st.phase == 'cancelled') && _resumable;
    return [
      _ResultCard(
        ok: false,
        title: st.phase == 'cancelled'
            ? 'Export cancelled'
            : (st.phase == 'paused' ? 'Export paused' : 'Export failed'),
        message: transferMessage(st.code) +
            (canResume
                ? ' Finished parts are kept; resuming continues from there.'
                : ''),
        actions: [
          if (canResume && _valid)
            PillButton(
                label: 'Resume',
                width: 140,
                onPressed: () => _start(resume: true)),
          PillButton(
              label: 'Close', width: 120, outlined: true, onPressed: _done),
        ],
      ),
    ];
  }

  List<Widget> _setup(int bytes, int parts) {
    final n = session.vault.items.length;
    return [
      GlassPanel(
        radius: Rad.lg,
        padding: const EdgeInsets.all(Sp.x20),
        child: Row(
          children: [
            const Icon(Icons.inventory_2_outlined, size: 28),
            const SizedBox(width: Sp.x16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$n ${n == 1 ? 'file' : 'files'} · ${fmtSize(bytes)}',
                      style: Ty.headline),
                  const SizedBox(height: Sp.x2),
                  Text(
                      'Saved as about $parts ${parts == 1 ? 'part' : 'parts'} of up to 1 GB, encrypted with your passphrase.',
                      style: Ty.footnote),
                ],
              ),
            ),
          ],
        ),
      ),
      if (_resumable) ...[
        const SizedBox(height: Sp.x12),
        _ResultCard(
          ok: false,
          title: 'Unfinished export',
          message:
              '${_info['done']} of ${_info['total']} parts were saved. Choose the same folder and passphrase to continue where it stopped.',
          actions: [
            if (_valid)
              PillButton(
                  label: 'Resume',
                  width: 140,
                  onPressed: () => _start(resume: true)),
            PillButton(
                label: 'Start over',
                width: 140,
                outlined: true,
                onPressed: _startOver),
          ],
        ),
      ],
      const SectionLabel('Destination'),
      GlassPanel(
        radius: Rad.lg,
        child: RowTile(
          icon: Icons.folder_open_outlined,
          title: _tree == null ? 'Choose a folder' : _treeLabel(_tree!),
          subtitle: _tree == null
              ? 'On this phone, an SD card or a USB drive'
              : 'Tap to change',
          onTap: _pick,
        ),
      ),
      const SectionLabel('Passphrase'),
      GlassPanel(
        radius: Rad.lg,
        padding: const EdgeInsets.all(Sp.x16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PassField(
                controller: _pass,
                hint: 'Passphrase',
                onChanged: (_) => setState(() {})),
            const SizedBox(height: Sp.x8),
            PassField(
                controller: _again,
                hint: 'Repeat passphrase',
                onChanged: (_) => setState(() {})),
            const SizedBox(height: Sp.x16),
            StrengthMeter(_level),
            const SizedBox(height: Sp.x8),
            Text(
              _again.text.isNotEmpty && _again.text != _pass.text
                  ? 'The passphrases don’t match.'
                  : 'At least 8 characters. There is no recovery: without it the backup can’t be opened.',
              style: Ty.footnote,
            ),
          ],
        ),
      ),
      const SizedBox(height: Sp.x24),
      Center(
        child: PillButton(
          label: _starting ? 'Starting…' : 'Export',
          width: 200,
          onPressed: _valid && !_starting ? () => _start(resume: false) : null,
        ),
      ),
    ];
  }
}

// ======================================================================= IMPORT

class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen>
    with _Polling<ImportScreen> {
  final TextEditingController _pass = TextEditingController();
  Map<String, dynamic>? _scan;
  BackupManifest? _manifest;
  bool _skipExisting = false;
  bool _busy = false;
  String? _error;
  String? _summary;
  ImportPlan? _plan;
  bool _handled = false;

  @override
  void initState() {
    super.initState();
    Native.transferStatus().then((s) {
      if (!mounted) return;
      setState(() => st = s);
      if (s.running && s.kind != 'export') startPolling(_onStatus);
    }).catchError((Object _) {});
  }

  @override
  void dispose() {
    _pass.dispose();
    super.dispose();
  }

  List<String> get _parts =>
      ((_scan?['parts'] as List?) ?? const <Object?>[]).cast<String>();
  List<int> get _missing => ((_scan?['missing'] as List?) ?? const <Object?>[])
      .map((e) => (e as num).toInt())
      .toList();
  List<Map<dynamic, dynamic>> get _legacy =>
      ((_scan?['legacy'] as List?) ?? const <Object?>[])
          .cast<Map<dynamic, dynamic>>();
  bool get _found => _scan?['found'] == true;
  bool get _complete =>
      _found &&
      _missing.isEmpty &&
      ((_scan?['foreign'] as List?)?.isEmpty ?? true);

  Future<void> _scanWith(Future<Map<String, dynamic>> Function() f) async {
    setState(() {
      _busy = true;
      _error = null;
      _manifest = null;
      _summary = null;
    });
    try {
      final r = await f();
      if (mounted) setState(() => _scan = r);
    } catch (e) {
      if (mounted) setState(() => _error = 'Couldn’t read that location.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickFolder() async {
    final u = await session.external(() => Native.transferPickTree());
    if (u == null || !mounted) return;
    await _scanWith(() => Native.transferScan(tree: u));
  }

  Future<void> _pickFiles() async {
    final f = await session.external(() => Native.transferPickFiles());
    if (f.isEmpty || !mounted) return;
    await _scanWith(() => Native.transferScan(files: f));
  }

  String _errCode(Object e) => e is PlatformException ? e.code : 'ERR';

  Future<void> _open() async {
    if (_pass.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final m = await Native.transferOpen(_parts, _pass.text);
      if (mounted) setState(() => _manifest = BackupManifest.fromMap(m));
    } catch (e) {
      if (mounted) setState(() => _error = transferMessage(_errCode(e)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importLegacy(String uri) async {
    if (_pass.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await session.vault.importBackup(uri, _pass.text);
      if (mounted) {
        setState(() => _summary =
            'Restored ${r.imported} verified${r.skipped > 0 ? ' · ${r.skipped} already here' : ''}'
                '${r.failed > 0 ? ' · ${r.failed} failed verification and were discarded' : ''}.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = _errCode(e) == 'TAMPER'
            ? transferMessage('AUTH')
            : 'Couldn’t read that backup.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _start() async {
    final m = _manifest;
    if (m == null) return;
    final plan = await buildImportPlan(session.vault, m,
        skipExisting: _skipExisting, onClash: clashResolver(context));
    if (!mounted) return;
    if (plan.ids.isEmpty) {
      setState(() => _summary = 'Nothing to import: every file was skipped.');
      return;
    }
    if (BackupManifest.needed(plan.bytes) > m.available) {
      setState(() => _error = transferMessage('SPACE'));
      return;
    }
    _plan = plan;
    try {
      await Native.importStart(_parts, _pass.text, plan.ids.toList());
      session.beginTransfer();
      _handled = false;
      setState(() {
        _error = null;
        st = TransferStatus(phase: 'verify', kind: 'verify', total: m.total);
      });
      startPolling(_onStatus);
    } catch (e) {
      if (mounted) setState(() => _error = 'Couldn’t start the import.');
    }
  }

  Future<void> _onStatus(TransferStatus s) async {
    if (!s.finished || _handled) return;
    _handled = true;
    stopPolling();
    HapticFeedback.mediumImpact();
    try {
      if (s.phase == 'done') {
        final items = ((s.result['items'] as List?) ?? const <Object?>[])
            .map((e) => e as Map<dynamic, dynamic>)
            .toList();
        final r =
            await session.vault.applyTransferImport(_manifest!, _plan!, items);
        await Native.transferFinish();
        if (mounted) {
          setState(() => _summary =
              'Restored ${r.imported} ${r.imported == 1 ? 'file' : 'files'}'
                  '${r.replaced > 0 ? ' · ${r.replaced} replaced' : ''}'
                  '${_plan!.skippedExisting > 0 ? ' · ${_plan!.skippedExisting} already in the vault' : ''}'
                  '${_plan!.skippedClash > 0 ? ' · ${_plan!.skippedClash} skipped' : ''}. Folders and names are the same as before.');
        }
      } else if (mounted) {
        setState(() => _error = transferMessage(s.code));
      }
    } finally {
      session.endTransfer();
      await Native.transferReset();
      if (mounted) setState(() => st = const TransferStatus());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kPaper,
      body: Stack(
        children: [
          SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  children: [
                    VTopBar(
                        title: 'Import Vault',
                        subtitle: 'Restore from exported parts',
                        onBack: st.running
                            ? null
                            : () => Navigator.of(context).pop()),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.fromLTRB(
                            Sp.gutter, Sp.x4, Sp.gutter, Sp.x32),
                        children: _content(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_busy)
            const Positioned.fill(
                child: AbsorbPointer(
                    child: ColoredBox(
                        color: Color(0x66FFFFFF),
                        child: Center(
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: kInk))))),
        ],
      ),
    );
  }

  List<Widget> _content() {
    if (st.running) {
      return [
        TransferProgressCard(
            status: st, onCancel: () => Native.transferCancel())
      ];
    }
    if (_summary != null) {
      return [
        _ResultCard(
          ok: true,
          title: 'Import complete',
          message: _summary!,
          actions: [
            PillButton(
                label: 'Done',
                width: 140,
                onPressed: () => Navigator.of(context).pop())
          ],
        ),
      ];
    }
    final out = <Widget>[];
    if (_error != null) {
      out.add(
          _ResultCard(ok: false, title: 'Can’t continue', message: _error!));
      out.add(const SizedBox(height: Sp.x12));
    }
    out.add(const SectionLabel('Backup location'));
    out.add(GlassPanel(
      radius: Rad.lg,
      child: Column(
        children: [
          RowTile(
              icon: Icons.folder_open_outlined,
              title: 'Choose the folder with the parts',
              subtitle: 'All vault-…-0001.vault files in one folder',
              onTap: _pickFolder),
          const Divider(indent: 58),
          RowTile(
              icon: Icons.attach_file,
              title: 'Select the files',
              subtitle: 'Pick the .vault files yourself',
              onTap: _pickFiles),
        ],
      ),
    ));
    if (_scan == null) return out;

    if (_found) out.addAll(_scanCard());
    if (!_found && _legacy.isNotEmpty) out.addAll(_legacyCard());
    if (!_found && _legacy.isEmpty) {
      out.add(const SizedBox(height: Sp.x16));
      out.add(const _ResultCard(
          ok: false,
          title: 'No backup found',
          message: 'None of the selected files is a vault backup part.'));
    }
    if (_found && _complete) out.addAll(_passAndOptions());
    return out;
  }

  List<Widget> _scanCard() {
    final total = (_scan!['total'] as num).toInt();
    final foreign =
        ((_scan!['foreign'] as List?) ?? const <Object?>[]).cast<String>();
    final dups =
        ((_scan!['duplicates'] as List?) ?? const <Object?>[]).cast<String>();
    final lines = <String>[
      'Backup ${_scan!['id'].toString().substring(0, 12)} · ${total - _missing.length} of $total parts found',
      if (_missing.isNotEmpty) 'Missing part numbers: ${_missing.join(', ')}',
      if (foreign.isNotEmpty)
        'Not from this backup (ignored): ${foreign.join(', ')}',
      if (dups.isNotEmpty) 'Duplicates (ignored): ${dups.join(', ')}',
    ];
    return [
      const SizedBox(height: Sp.x16),
      _ResultCard(
        ok: _complete,
        title:
            _complete ? 'All $total parts found' : 'The backup is incomplete',
        message: lines.join('\n'),
      ),
    ];
  }

  List<Widget> _legacyCard() => [
        const SectionLabel('Old backup file'),
        GlassPanel(
          radius: Rad.lg,
          padding: const EdgeInsets.all(Sp.x16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_legacy.first['name'] as String,
                  style: Ty.callout,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
              const SizedBox(height: Sp.x4),
              const Text(
                  'Made by the previous version of the app. It still imports.',
                  style: Ty.footnote),
              const SizedBox(height: Sp.x12),
              PassField(
                  controller: _pass,
                  hint: 'Passphrase',
                  onChanged: (_) => setState(() {})),
              const SizedBox(height: Sp.x16),
              Center(
                  child: PillButton(
                      label: 'Import',
                      width: 160,
                      onPressed: _pass.text.isEmpty
                          ? null
                          : () =>
                              _importLegacy(_legacy.first['uri'] as String))),
            ],
          ),
        ),
      ];

  List<Widget> _passAndOptions() {
    final m = _manifest;
    final out = <Widget>[const SectionLabel('Passphrase')];
    out.add(GlassPanel(
      radius: Rad.lg,
      padding: const EdgeInsets.all(Sp.x16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PassField(
              controller: _pass,
              hint: 'Backup passphrase',
              onChanged: (_) => setState(() {})),
          const SizedBox(height: Sp.x16),
          Center(
              child: PillButton(
                  label: m == null ? 'Verify' : 'Verify again',
                  width: 160,
                  outlined: m != null,
                  onPressed: _pass.text.isEmpty ? null : _open)),
        ],
      ),
    ));
    if (m == null) return out;
    final enough = BackupManifest.needed(m.itemBytes) <= m.available;
    out.add(const SectionLabel('Ready to restore'));
    out.add(GlassPanel(
      radius: Rad.lg,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(Sp.x16),
            child: Row(
              children: [
                const Icon(Icons.inventory_2_outlined),
                const SizedBox(width: Sp.x16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          '${m.items.length} files · ${m.folders.length} folders · ${fmtSize(m.itemBytes)}',
                          style: Ty.callout),
                      const SizedBox(height: Sp.x2),
                      Text(
                        enough
                            ? 'Free space on this phone: ${fmtSize(m.available)}'
                            : 'Needs ${fmtSize(BackupManifest.needed(m.itemBytes))}, only ${fmtSize(m.available)} free',
                        style: Ty.footnote,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(),
          RowTile(
            icon: Icons.content_copy_outlined,
            title: 'Skip files already in the vault',
            subtitle: 'Compared by SHA-256',
            trailing: Switch(
              value: _skipExisting,
              onChanged: (v) => setState(() => _skipExisting = v),
              activeThumbColor: Colors.white,
              activeTrackColor: kInk,
              inactiveThumbColor: Colors.white,
              inactiveTrackColor: const Color(0xFFBDBDB8),
              trackOutlineColor:
                  const WidgetStatePropertyAll<Color>(Colors.transparent),
            ),
            onTap: () => setState(() => _skipExisting = !_skipExisting),
          ),
        ],
      ),
    ));
    out.add(const SizedBox(height: Sp.x24));
    out.add(Center(
        child: PillButton(
            label: 'Import', width: 200, onPressed: enough ? _start : null)));
    return out;
  }
}
