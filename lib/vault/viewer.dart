import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../design.dart';
import '../format.dart';
import '../native.dart';
import '../ui.dart';
import 'actions.dart';
import 'models.dart';
import 'widgets.dart';

/// Full-screen viewer for one folder's files: swipe or use the arrows; photos, videos (Media3 streaming from
/// encrypted storage), PDFs (PdfRenderer) and a clean page for every other file type.
class ViewerScreen extends StatefulWidget {
  const ViewerScreen({super.key, required this.items, required this.index});

  final List<VaultItem> items;
  final int index;

  @override
  State<ViewerScreen> createState() => _ViewerScreenState();
}

class _ViewerScreenState extends State<ViewerScreen> {
  late List<VaultItem> _items = widget.items;
  late int _i =
      widget.index.clamp(0, widget.items.isEmpty ? 0 : widget.items.length - 1);
  late final PageController _page = PageController(initialPage: _i);
  bool _chrome = true;
  bool _zoomed = false;

  VaultItem? get _cur => _items.isEmpty ? null : _items[_i];

  bool get _dark =>
      _cur != null &&
      (_cur!.kind == FileKind.video || _cur!.kind == FileKind.image);

  bool _preloaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_preloaded) {
      _preloaded = true;
      _preload(_i);
    }
  }

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  void _preload(int i) {
    final size = MediaQuery.maybeSizeOf(context) ?? const Size(400, 800);
    final side =
        (math.max(size.width, size.height) * 1.5).clamp(1200, 2600).toInt();
    for (final k in <int>[i - 1, i, i + 1]) {
      if (k < 0 || k >= _items.length) continue;
      final it = _items[k];
      if (it.isImage) PhotoCache.get(it.id, it.mime, side);
    }
  }

  void _go(int to) {
    if (to < 0 || to >= _items.length) return;
    HapticFeedback.selectionClick();
    _page.animateToPage(to, duration: Mo.base, curve: Mo.out);
  }

  void _removeCurrent() {
    if (_items.length <= 1) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _items = List<VaultItem>.of(_items)..removeAt(_i);
      if (_i >= _items.length) _i = _items.length - 1;
    });
    _page.jumpToPage(_i);
    _preload(_i);
  }

  Future<void> _action(Future<bool> Function() f) async {
    final it = _cur;
    if (it == null) return;
    final ok = await f();
    if (ok && mounted && session.vault.byId(it.id) == null) _removeCurrent();
  }

  @override
  Widget build(BuildContext context) {
    final it = _cur;
    final dark = _dark;
    final fg = dark ? Colors.white : kInk;
    if (it == null) {
      return const Scaffold(body: SizedBox.shrink());
    }
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: dark ? Colors.black : Colors.transparent,
        body: Stack(
          children: [
            PageView.builder(
              controller: _page,
              physics: _zoomed
                  ? const NeverScrollableScrollPhysics()
                  : const PageScrollPhysics(),
              itemCount: _items.length,
              onPageChanged: (i) {
                setState(() => _i = i);
                _preload(i);
              },
              itemBuilder: (context, i) => _ViewerPage(
                key: ValueKey(_items[i].id),
                item: _items[i],
                active: i == _i,
                onTap: () => setState(() => _chrome = !_chrome),
                onZoom: (z) {
                  if (z != _zoomed) setState(() => _zoomed = z);
                },
              ),
            ),
            // top bar
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: AnimatedSlide(
                offset: _chrome ? Offset.zero : const Offset(0, -1),
                duration: Mo.base,
                curve: Mo.out,
                child: AnimatedOpacity(
                  opacity: _chrome ? 1 : 0,
                  duration: Mo.base,
                  child: IgnorePointer(
                    ignoring: !_chrome,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: dark
                            ? const LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Color(0xB3000000), Color(0x00000000)])
                            : null,
                      ),
                      child: SafeArea(
                        bottom: false,
                        child: Theme(
                          data: Theme.of(context)
                              .copyWith(iconTheme: IconThemeData(color: fg)),
                          child: Row(
                            children: [
                              IconButton(
                                onPressed: () => Navigator.of(context).pop(),
                                tooltip: 'Back',
                                icon: Icon(Icons.arrow_back_ios_new,
                                    size: 20, color: fg),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(it.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Ty.headline.copyWith(color: fg)),
                                    Text(
                                      '${_i + 1} of ${_items.length} · ${fmtSize(it.size)}',
                                      style: Ty.footnote.copyWith(
                                          color: dark ? Colors.white70 : kSub),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: () =>
                                    shareItemsFlow(context, <String>[it.id]),
                                tooltip: 'Share',
                                icon: Icon(Icons.ios_share, color: fg),
                              ),
                              const SizedBox(width: Sp.x4),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // bottom bar: previous / actions / next
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: AnimatedSlide(
                offset: _chrome ? Offset.zero : const Offset(0, 1),
                duration: Mo.base,
                curve: Mo.out,
                child: AnimatedOpacity(
                  opacity: _chrome ? 1 : 0,
                  duration: Mo.base,
                  child: IgnorePointer(
                    ignoring: !_chrome,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const RestoreBanner(),
                        _bottomBar(it, dark, fg),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottomBar(VaultItem it, bool dark, Color fg) {
    Widget btn(IconData icon, String tip, VoidCallback? f) => IconButton(
        onPressed: f,
        tooltip: tip,
        icon: Icon(icon, color: f == null ? fg.withAlpha(90) : fg));
    final bar = Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.x8, vertical: Sp.x4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          btn(Icons.chevron_left_rounded, 'Previous',
              _i > 0 ? () => _go(_i - 1) : null),
          btn(
              Icons.drive_file_move_outline,
              'Move',
              () => _action(() =>
                  moveItemsFlow(context, <String>[it.id], from: it.folder))),
          btn(Icons.unarchive_outlined, 'Restore to gallery',
              () => _action(() => restoreItemsFlow(context, <String>[it.id]))),
          btn(Icons.delete_outline, 'Delete',
              () => _action(() => deleteItemsFlow(context, <String>[it.id]))),
          btn(Icons.chevron_right_rounded, 'Next',
              _i < _items.length - 1 ? () => _go(_i + 1) : null),
        ],
      ),
    );
    if (dark) {
      return DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: [Color(0xCC000000), Color(0x00000000)]),
        ),
        child: SafeArea(top: false, child: bar),
      );
    }
    return GlassBar(child: bar);
  }
}

class _ViewerPage extends StatelessWidget {
  const _ViewerPage(
      {super.key,
      required this.item,
      required this.active,
      required this.onTap,
      required this.onZoom});

  final VaultItem item;
  final bool active;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoom;

  @override
  Widget build(BuildContext context) {
    switch (item.kind) {
      case FileKind.image:
        return _PhotoPage(item: item, onTap: onTap, onZoom: onZoom);
      case FileKind.video:
        return _VideoPage(item: item, active: active, onTap: onTap);
      case FileKind.pdf:
        return _PdfPage(item: item, active: active);
      case FileKind.other:
        return _FilePage(item: item);
    }
  }
}

class _PhotoPage extends StatefulWidget {
  const _PhotoPage(
      {required this.item, required this.onTap, required this.onZoom});
  final VaultItem item;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoom;

  @override
  State<_PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends State<_PhotoPage> {
  final TransformationController _tc = TransformationController();
  Future<Uint8List?>? _future;
  Uint8List? _thumb;

  @override
  void initState() {
    super.initState();
    _thumb = ThumbCache.peek(widget.item.id);
    _tc.addListener(() => widget.onZoom(_tc.value.getMaxScaleOnAxis() > 1.02));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = MediaQuery.sizeOf(context);
    final side = (math.max(s.width, s.height) * 1.5).clamp(1200, 2600).toInt();
    _future ??= PhotoCache.get(widget.item.id, widget.item.mime, side);
  }

  @override
  void dispose() {
    _tc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onDoubleTap: () {
        final zoomed = _tc.value.getMaxScaleOnAxis() > 1.01;
        _tc.value =
            zoomed ? Matrix4.identity() : Matrix4.diagonal3Values(2.5, 2.5, 1);
      },
      child: Center(
        child: Hero(
          tag: 'item-${widget.item.id}',
          child: FutureBuilder<Uint8List?>(
            future: _future,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                // instant: show the grid thumbnail while the full image is decrypted
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    if (_thumb != null)
                      Image.memory(_thumb!,
                          fit: BoxFit.contain,
                          width: double.infinity,
                          height: double.infinity),
                    const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white)),
                  ],
                );
              }
              final bytes = snap.data;
              if (bytes == null) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.broken_image_outlined,
                        color: Colors.white54, size: 48),
                    const SizedBox(height: Sp.x12),
                    Text('Can’t display this image',
                        style: Ty.subhead.copyWith(color: Colors.white70)),
                  ],
                );
              }
              return InteractiveViewer(
                transformationController: _tc,
                minScale: 1,
                maxScale: 6,
                child: Image.memory(bytes,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                    width: double.infinity,
                    height: double.infinity),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _VideoPage extends StatefulWidget {
  const _VideoPage(
      {required this.item, required this.active, required this.onTap});
  final VaultItem item;
  final bool active;
  final VoidCallback onTap;

  @override
  State<_VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<_VideoPage> {
  bool _started = false;

  @override
  void didUpdateWidget(covariant _VideoPage old) {
    super.didUpdateWidget(old);
    if (!widget.active) _started = false;
  }

  @override
  Widget build(BuildContext context) {
    final poster = ThumbCache.peek(widget.item.id);
    final show = widget.active && _started;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (poster != null)
            Opacity(
                opacity: 0.9, child: Image.memory(poster, fit: BoxFit.contain)),
          if (widget.active)
            // The native player is created only for the page on screen; neighbours show their poster.
            Positioned.fill(
                child: _NativeVideo(
                    id: widget.item.id,
                    onReady: () => setState(() => _started = true))),
          if (!show)
            const Center(
                child: SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white))),
          // edge strips stay in Flutter so swiping between videos works over the native player
          Positioned(
              left: 0,
              top: 120,
              bottom: 160,
              width: 40,
              child: const _EdgeSwipe()),
          Positioned(
              right: 0,
              top: 120,
              bottom: 160,
              width: 40,
              child: const _EdgeSwipe()),
        ],
      ),
    );
  }
}

class _EdgeSwipe extends StatelessWidget {
  const _EdgeSwipe();

  @override
  Widget build(BuildContext context) =>
      const ColoredBox(color: Colors.transparent);
}

class _NativeVideo extends StatefulWidget {
  const _NativeVideo({required this.id, required this.onReady});
  final String id;
  final VoidCallback onReady;

  @override
  State<_NativeVideo> createState() => _NativeVideoState();
}

class _NativeVideoState extends State<_NativeVideo> {
  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 350), () {
      if (mounted) widget.onReady();
    });
  }

  @override
  Widget build(BuildContext context) {
    return AndroidView(
      viewType: 'ttt/video',
      creationParams: <String, dynamic>{'id': widget.id},
      creationParamsCodec: const StandardMessageCodec(),
    );
  }
}

class _FilePage extends StatelessWidget {
  const _FilePage({required this.item});
  final VaultItem item;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding:
              const EdgeInsets.symmetric(horizontal: Sp.x32, vertical: Sp.x64),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(width: 120, child: FileGlyph(item: item)),
              const SizedBox(height: Sp.x24),
              Text(item.name,
                  style: Ty.title,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis),
              const SizedBox(height: Sp.x4),
              Text(
                  '${item.ext.isEmpty ? 'File' : item.ext} · ${fmtSize(item.size)} · ${fmtDate(item.added)}',
                  style: Ty.subhead,
                  textAlign: TextAlign.center),
              const SizedBox(height: Sp.x16),
              const Text(
                'No preview for this type. Share it to open it in another app.',
                style: Ty.footnote,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Sp.x24),
              PillButton(
                  label: 'Share',
                  width: 160,
                  onPressed: () => shareItemsFlow(context, <String>[item.id])),
            ],
          ),
        ),
      ),
    );
  }
}

class _PdfPage extends StatefulWidget {
  const _PdfPage({required this.item, required this.active});
  final VaultItem item;
  final bool active;

  @override
  State<_PdfPage> createState() => _PdfPageState();
}

class _PdfPageState extends State<_PdfPage> {
  PdfDoc? _doc;
  Object? _error;
  bool _opening = false;
  final Map<int, Future<Uint8List?>> _pages = <int, Future<Uint8List?>>{};
  List<double> _ratio = <double>[1, 1.414];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.active && _doc == null && !_opening && _error == null) _open();
  }

  @override
  void didUpdateWidget(covariant _PdfPage old) {
    super.didUpdateWidget(old);
    if (widget.active && _doc == null && !_opening && _error == null) _open();
    if (!widget.active && _doc != null) _close();
  }

  Future<void> _open() async {
    _opening = true;
    try {
      final d = await Native.pdfOpen(widget.item.id);
      List<double> r = <double>[1, 1.414];
      try {
        r = await Native.pdfSize(d.handle, 0);
      } catch (_) {}
      if (!mounted || !widget.active) {
        unawaited(Native.pdfClose(d.handle));
        return;
      }
      setState(() {
        _doc = d;
        _ratio = r;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      _opening = false;
    }
  }

  void _close() {
    final d = _doc;
    _doc = null;
    _pages.clear();
    if (d != null) unawaited(Native.pdfClose(d.handle));
  }

  @override
  void dispose() {
    _close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Center(
          child: Text('This PDF can’t be displayed', style: Ty.subhead));
    }
    final d = _doc;
    if (d == null) {
      return const Center(
          child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2, color: kInk)));
    }
    final width = MediaQuery.sizeOf(context).width;
    final px = (width * MediaQuery.devicePixelRatioOf(context))
        .clamp(600, 1600)
        .toInt();
    final aspect =
        _ratio.length == 2 && _ratio[0] > 0 ? _ratio[1] / _ratio[0] : 1.414;
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(
          Sp.x12, MediaQuery.paddingOf(context).top + 64, Sp.x12, 120),
      itemCount: d.pages,
      itemBuilder: (context, i) {
        final f = _pages.putIfAbsent(
            i,
            () =>
                Native.pdfPage(d.handle, i, px).catchError((Object _) => null));
        return Padding(
          padding: const EdgeInsets.only(bottom: Sp.x12),
          child: AspectRatio(
            aspectRatio: 1 / aspect,
            child: DecoratedBox(
              decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(Rad.xs),
                  boxShadow: Elev.low),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Rad.xs),
                child: FutureBuilder<Uint8List?>(
                  future: f,
                  builder: (context, snap) {
                    if (snap.connectionState != ConnectionState.done) {
                      return const ShimmerBox(radius: 0);
                    }
                    final b = snap.data;
                    if (b == null) {
                      return const Center(
                          child:
                              Icon(Icons.broken_image_outlined, color: kSub));
                    }
                    return Image.memory(b,
                        fit: BoxFit.fitWidth, gaplessPlayback: true);
                  },
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
