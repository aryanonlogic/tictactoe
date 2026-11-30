import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../design.dart';
import '../format.dart';
import '../native.dart';
import '../ui.dart';
import 'models.dart';
import 'vault_controller.dart';

/// Consistent screen header: optional back, title (+ subtitle), trailing actions. Always 56 dp tall + status inset.
class VTopBar extends StatelessWidget {
  const VTopBar(
      {super.key,
      required this.title,
      this.subtitle,
      this.onBack,
      this.actions = const <Widget>[]});

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.x4, Sp.x8, Sp.x8, Sp.x8),
      child: Row(
        children: [
          if (onBack != null)
            IconButton(
              onPressed: onBack,
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back_ios_new, size: 20),
            )
          else
            const SizedBox(width: Sp.x12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    style: Ty.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
                if (subtitle != null)
                  Text(subtitle!,
                      style: Ty.footnote,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          ...actions,
        ],
      ),
    );
  }
}

/// Bottom-sheet row: icon + label, 56 dp tall.
class SheetRow extends StatelessWidget {
  const SheetRow(
      {super.key,
      required this.icon,
      required this.label,
      required this.onTap,
      this.destructive = false,
      this.trailing});

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding:
              const EdgeInsets.symmetric(horizontal: Sp.x24, vertical: Sp.x12),
          child: Row(
            children: [
              Icon(icon, size: 22, color: kInk),
              const SizedBox(width: Sp.x16),
              Expanded(
                child: Text(
                  label,
                  style: Ty.body.copyWith(
                      fontWeight:
                          destructive ? FontWeight.w600 : FontWeight.w400),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
        ),
      ),
    );
  }
}

class SheetTitle extends StatelessWidget {
  const SheetTitle(this.text, {super.key, this.subtitle});
  final String text;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Sp.x24, Sp.x4, Sp.x24, Sp.x8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text,
                style: Ty.headline,
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
            if (subtitle != null)
              Text(subtitle!,
                  style: Ty.footnote,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
          ],
        ),
      ),
    );
  }
}

/// Premium empty state: a glass medallion with a glyph, a title, one line of guidance, optional action.
class EmptyState extends StatelessWidget {
  const EmptyState(
      {super.key,
      required this.icon,
      required this.title,
      required this.message,
      this.actionLabel,
      this.onAction});

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).height < 520;
    final d = compact ? 56.0 : 96.0;
    return Center(
      child: SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        padding: EdgeInsets.symmetric(
            horizontal: Sp.x32, vertical: compact ? Sp.x8 : Sp.x16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: d,
              height: d,
              child: GlassPanel(
                  radius: d / 2,
                  child:
                      Center(child: Icon(icon, size: d * 0.38, color: kInk))),
            ),
            SizedBox(height: compact ? Sp.x12 : Sp.x20),
            Text(title, style: Ty.title, textAlign: TextAlign.center),
            const SizedBox(height: Sp.x8),
            Text(message, style: Ty.subhead, textAlign: TextAlign.center),
            if (actionLabel != null) ...[
              SizedBox(height: compact ? Sp.x12 : Sp.x24),
              PillButton(label: actionLabel!, onPressed: onAction, width: 176),
            ],
          ],
        ),
      ),
    );
  }
}

/// Soft pulsing placeholder for content that is still loading.
class ShimmerBox extends StatefulWidget {
  const ShimmerBox({super.key, this.radius = Rad.sm});
  final double radius;

  @override
  State<ShimmerBox> createState() => _ShimmerBoxState();
}

class _ShimmerBoxState extends State<ShimmerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1200))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, _) => DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.radius),
          color: Color.lerp(const Color(0xFFE9E9E7), const Color(0xFFF4F4F2),
              Curves.easeInOut.transform(_c.value)),
        ),
      ),
    );
  }
}

/// File-type glyph: a refined document sheet with a folded corner and the extension on a dark chip.
class FileGlyph extends StatelessWidget {
  const FileGlyph({super.key, required this.item, this.dark = false});
  final VaultItem item;
  final bool dark;

  @override
  Widget build(BuildContext context) {
    final label = item.kind == FileKind.pdf
        ? 'PDF'
        : (item.ext.isEmpty ? 'FILE' : item.ext);
    return AspectRatio(
      aspectRatio: 0.82,
      child: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          return Stack(
            alignment: Alignment.center,
            children: [
              Positioned.fill(
                  child: CustomPaint(painter: _SheetPainter(dark: dark))),
              if (item.kind == FileKind.video)
                Icon(Icons.play_arrow_rounded,
                    size: w * 0.5, color: dark ? Colors.white : kInk)
              else if (item.kind == FileKind.image)
                Icon(Icons.image_outlined,
                    size: w * 0.42, color: dark ? Colors.white70 : kSub),
              if (item.kind != FileKind.video && item.kind != FileKind.image)
                Positioned(
                  bottom: w * 0.14,
                  child: Container(
                    padding: EdgeInsets.symmetric(
                        horizontal: w * 0.09, vertical: w * 0.03),
                    decoration: BoxDecoration(
                      color: dark ? Colors.white : kInk,
                      borderRadius: BorderRadius.circular(w * 0.06),
                    ),
                    child: Text(
                      label.length > 4 ? label.substring(0, 4) : label,
                      maxLines: 1,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontSize: math.max(11, w * 0.17),
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.4,
                        color: dark ? kInk : Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _SheetPainter extends CustomPainter {
  const _SheetPainter({required this.dark});
  final bool dark;

  @override
  void paint(Canvas canvas, Size s) {
    final fold = s.width * 0.28;
    final r = s.width * 0.1;
    final body = Path()
      ..moveTo(r, 0)
      ..lineTo(s.width - fold, 0)
      ..lineTo(s.width, fold)
      ..lineTo(s.width, s.height - r)
      ..quadraticBezierTo(s.width, s.height, s.width - r, s.height)
      ..lineTo(r, s.height)
      ..quadraticBezierTo(0, s.height, 0, s.height - r)
      ..lineTo(0, r)
      ..quadraticBezierTo(0, 0, r, 0)
      ..close();
    canvas.drawShadow(body, const Color(0x33000000), 3, false);
    canvas.drawPath(
        body, Paint()..color = dark ? const Color(0x33FFFFFF) : Colors.white);
    canvas.drawPath(
      body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = dark ? const Color(0x66FFFFFF) : const Color(0xFFD9D9D6),
    );
    final foldPath = Path()
      ..moveTo(s.width - fold, 0)
      ..lineTo(s.width - fold, fold)
      ..lineTo(s.width, fold)
      ..close();
    canvas.drawPath(
        foldPath,
        Paint()
          ..color = dark ? const Color(0x55FFFFFF) : const Color(0xFFEDEDEA));
    final line = Paint()
      ..color = dark ? const Color(0x55FFFFFF) : const Color(0xFFE0E0DD)
      ..strokeWidth = math.max(1.5, s.width * 0.04)
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 3; i++) {
      final y = s.height * (0.34 + i * 0.09);
      canvas.drawLine(Offset(s.width * 0.18, y),
          Offset(s.width * (i == 2 ? 0.5 : 0.7), y), line);
    }
  }

  @override
  bool shouldRepaint(covariant _SheetPainter old) => old.dark != dark;
}

/// One grid tile. Images and videos show an in-memory thumbnail; everything else a placeholder with the
/// same footprint, rounding and typography so the grid reads as one set.
class ThumbTile extends StatefulWidget {
  const ThumbTile({
    super.key,
    required this.item,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    this.radius,
    this.heroTag,
    this.onDragMove,
    this.onDragEnd,
  });

  final VaultItem item;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  /// Corner radius (0 for the edge-to-edge gallery grid).
  final double? radius;

  /// Shared-element transition into the viewer.
  final Object? heroTag;

  /// While selecting: press-and-hold then drag across tiles (global position of the finger).
  final ValueChanged<Offset>? onDragMove;
  final VoidCallback? onDragEnd;

  @override
  State<ThumbTile> createState() => _ThumbTileState();
}

class _ThumbTileState extends State<ThumbTile> {
  Uint8List? _bytes;
  bool _failed = false;
  bool _loading = false;
  final ThumbToken _token = ThumbToken();

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  @override
  void didUpdateWidget(covariant ThumbTile old) {
    super.didUpdateWidget(old);
    if (old.item.id != widget.item.id) {
      _bytes = null;
      _failed = false;
      _fetch();
    }
  }

  void _fetch() {
    final it = widget.item;
    if (!it.hasThumb) return;
    if (ThumbCache.has(it.id)) {
      _bytes = ThumbCache.peek(it.id);
      _failed = _bytes == null;
      return;
    }
    _loading = true;
    ThumbCache.load(it.id, it.mime, token: _token).then((v) {
      if (!mounted || widget.item.id != it.id) return;
      setState(() {
        _bytes = v;
        _failed = v == null;
        _loading = false;
      });
    });
  }

  @override
  void dispose() {
    _token.cancelled = true;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final it = widget.item;
    return Semantics(
      button: true,
      selected: widget.selected,
      label: '${it.name}, ${fmtSize(it.size)}',
      child: RepaintBoundary(
        child: GestureDetector(
          onTap: widget.onTap,
          onLongPress: () {
            HapticFeedback.mediumImpact();
            widget.onLongPress();
          },
          onLongPressMoveUpdate: widget.onDragMove == null
              ? null
              : (d) => widget.onDragMove!(d.globalPosition),
          onLongPressEnd:
              widget.onDragEnd == null ? null : (_) => widget.onDragEnd!(),
          child: MetaData(
            metaData: 'tile:${it.id}',
            behavior: HitTestBehavior.translucent,
            child: AnimatedScale(
              scale: widget.selected ? 0.94 : 1,
              duration: Mo.fast,
              curve: Mo.out,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(widget.radius ?? Rad.sm),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    widget.heroTag != null
                        ? Hero(tag: widget.heroTag!, child: _base(it))
                        : _base(it),
                    if (it.kind == FileKind.video)
                      Positioned(
                        left: Sp.x8,
                        bottom: Sp.x8,
                        child: _Badge(
                          icon: Icons.play_arrow_rounded,
                          text: it.durMs > 0 ? fmtDur(it.durMs) : null,
                        ),
                      ),
                    if (widget.selecting)
                      _SelectMark(selected: widget.selected),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _base(VaultItem it) {
    if (it.hasThumb && !_failed) {
      return Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xFFEDEDEB)),
          if (_loading && _bytes == null) const ShimmerBox(radius: 0),
          if (_bytes != null)
            Image.memory(
              _bytes!,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              cacheWidth: ThumbCache.px,
              frameBuilder: (ctx, child, frame, sync) => AnimatedOpacity(
                opacity: frame == null && !sync ? 0 : 1,
                duration: Mo.base,
                child: child,
              ),
            ),
        ],
      );
    }
    return _Placeholder(item: it);
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.item});
  final VaultItem item;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFF3F3F1), Color(0xFFE4E4E1)],
        ),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          if (c.maxHeight < 96) {
            // tiny tile (e.g. a list thumbnail): the glyph only
            return Padding(
                padding: const EdgeInsets.all(Sp.x4),
                child: Center(child: FileGlyph(item: item)));
          }
          final lines = c.maxHeight >= 130 ? 2 : 1;
          return Padding(
            padding: const EdgeInsets.fromLTRB(Sp.x8, Sp.x12, Sp.x8, Sp.x8),
            child: Column(
              children: [
                Expanded(
                    child: Center(
                        child: FractionallySizedBox(
                            heightFactor: 0.9, child: FileGlyph(item: item)))),
                const SizedBox(height: Sp.x4),
                Text(
                  item.name,
                  maxLines: lines,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Ty.caption
                      .copyWith(color: kInk, fontWeight: FontWeight.w600),
                ),
                Text(fmtSize(item.size), maxLines: 1, style: Ty.caption),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, this.text});
  final IconData icon;
  final String? text;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
          color: const Color(0x99000000),
          borderRadius: BorderRadius.circular(Rad.pill)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Sp.x4, vertical: Sp.x2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: Colors.white),
            if (text != null)
              Padding(
                padding: const EdgeInsets.only(right: Sp.x4),
                child: Text(
                  text!,
                  textScaler: TextScaler.noScaling,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SelectMark extends StatelessWidget {
  const _SelectMark({required this.selected});
  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedContainer(
            duration: Mo.fast,
            color: selected ? const Color(0x33000000) : Colors.transparent),
        Positioned(
          top: Sp.x8,
          right: Sp.x8,
          child: AnimatedContainer(
            duration: Mo.fast,
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? kInk : const Color(0x66FFFFFF),
              border: Border.all(color: Colors.white, width: 1.6),
            ),
            child: selected
                ? const Icon(Icons.check, size: 14, color: Colors.white)
                : null,
          ),
        ),
      ],
    );
  }
}

/// Non-blocking progress for the background restore job. Sits above the bottom edge of any vault screen.
class RestoreBanner extends StatelessWidget {
  const RestoreBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final v = session.vault;
    return ValueListenableBuilder<RestoreProgress?>(
      valueListenable: v.restore,
      builder: (context, p, _) {
        if (p == null) return const SizedBox.shrink();
        final done = p.finished;
        return Padding(
          padding: const EdgeInsets.fromLTRB(Sp.gutter, 0, Sp.gutter, Sp.x8),
          child: GlassPanel(
            radius: Rad.md,
            padding: const EdgeInsets.fromLTRB(Sp.x16, Sp.x12, Sp.x8, Sp.x12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        done
                            ? (p.failed == 0
                                ? 'Restored ${p.done} to your gallery'
                                : 'Restored ${p.done} · ${p.failed} stayed in the vault')
                            : 'Restoring ${p.done + p.failed + 1 > p.total ? p.total : p.done + p.failed + 1} of ${p.total}',
                        style: Ty.callout,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (!done) ...[
                        const SizedBox(height: Sp.x8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: p.fraction,
                            minHeight: 3,
                            color: kInk,
                            backgroundColor: const Color(0x1F000000),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                TextButton(
                  onPressed: done ? v.dismissRestore : v.cancelRestore,
                  child: Text(done ? 'Done' : 'Stop'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Long-lived busy scrim with an optional determinate bar. Use as a Stack child.
class BusyScrim extends StatelessWidget {
  const BusyScrim({super.key});

  @override
  Widget build(BuildContext context) {
    final vault = session.vault;
    return ListenableBuilder(
      listenable: vault,
      builder: (context, _) {
        if (vault.busy == null) return const SizedBox.shrink();
        return Positioned.fill(
          child: AbsorbPointer(
            child: ColoredBox(
              color: const Color(0xD9FFFFFF),
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Sp.x32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (vault.busyProgress == null)
                        const SizedBox(
                            width: 28,
                            height: 28,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: kInk))
                      else
                        SizedBox(
                          width: 200,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: vault.busyProgress,
                              minHeight: 4,
                              color: kInk,
                              backgroundColor: const Color(0x1F000000),
                            ),
                          ),
                        ),
                      const SizedBox(height: Sp.x16),
                      Text(vault.busy!,
                          style: Ty.body, textAlign: TextAlign.center),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Floating blurred glass bar (bottom). Children are laid out in a row; keep them to ~4 items.
class FloatingGlassBar extends StatelessWidget {
  const FloatingGlassBar(
      {super.key,
      required this.children,
      this.mainAxisAlignment = MainAxisAlignment.spaceBetween});
  final List<Widget> children;
  final MainAxisAlignment mainAxisAlignment;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(Sp.gutter, 0, Sp.gutter,
          Sp.x12 + MediaQuery.paddingOf(context).bottom),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: GlassPanel(
            radius: Rad.xl,
            blur: 24,
            padding:
                const EdgeInsets.symmetric(horizontal: Sp.x8, vertical: Sp.x8),
            child:
                Row(mainAxisAlignment: mainAxisAlignment, children: children),
          ),
        ),
      ),
    );
  }
}

/// Text action inside the floating bar (48 dp target).
class BarAction extends StatelessWidget {
  const BarAction(
      {super.key, required this.label, required this.onTap, this.icon});
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final compact = icon != null &&
        (MediaQuery.sizeOf(context).width < 380 ||
            MediaQuery.textScalerOf(context).scale(15) > 19);
    if (compact) {
      return IconButton(
        tooltip: label,
        onPressed: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        icon: Icon(icon, color: onTap == null ? kSub : kInk),
      );
    }
    return Flexible(
      child: TextButton(
        onPressed: onTap == null
            ? null
            : () {
                HapticFeedback.selectionClick();
                onTap!();
              },
        style: TextButton.styleFrom(
            minimumSize: const Size(48, 48),
            padding: const EdgeInsets.symmetric(horizontal: Sp.x12)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 20),
              const SizedBox(width: Sp.x4)
            ],
            Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Ty.callout
                        .copyWith(color: onTap == null ? kSub : kInk))),
          ],
        ),
      ),
    );
  }
}

/// Dark primary pill used for "Add" (same height as BarAction).
class BarPrimary extends StatelessWidget {
  const BarPrimary({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Flexible(
      child: TextButton(
        onPressed: () {
          HapticFeedback.lightImpact();
          onTap();
        },
        style: TextButton.styleFrom(
          backgroundColor: kInk,
          foregroundColor: Colors.white,
          minimumSize: const Size(72, 48),
          padding: const EdgeInsets.symmetric(horizontal: Sp.x20),
          shape: const StadiumBorder(),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label,
              maxLines: 1,
              style: Ty.callout
                  .copyWith(color: Colors.white, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}

/// Pill segmented control on paper (All / Photos / Videos).
class PaperSegmented extends StatelessWidget {
  const PaperSegmented(
      {super.key,
      required this.labels,
      required this.index,
      required this.onChanged});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
          color: const Color(0xFFEFEFEC),
          borderRadius: BorderRadius.circular(Rad.pill)),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Semantics(
                button: true,
                selected: i == index,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (i != index) {
                      HapticFeedback.selectionClick();
                      onChanged(i);
                    }
                  },
                  child: AnimatedContainer(
                    duration: Mo.base,
                    curve: Mo.out,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: i == index ? Colors.white : Colors.transparent,
                      borderRadius: BorderRadius.circular(Rad.pill),
                      boxShadow: i == index ? Elev.low : Elev.none,
                    ),
                    child: Text(labels[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Ty.callout.copyWith(
                            fontWeight:
                                i == index ? FontWeight.w600 : FontWeight.w500,
                            color: i == index ? kInk : kSub)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Rounded inset group: children separated by hairlines.
class InsetGroup extends StatelessWidget {
  const InsetGroup(
      {super.key, required this.children, this.dividerIndent = 64});
  final List<Widget> children;
  final double dividerIndent;

  @override
  Widget build(BuildContext context) {
    final out = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        out.add(Divider(
            height: 1,
            thickness: 0.5,
            indent: dividerIndent,
            color: const Color(0xFFE6E6E3)));
      }
      out.add(children[i]);
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(Rad.lg),
        border: Border.all(color: const Color(0xFFEDEDEA), width: 0.5),
        boxShadow: Elev.low,
      ),
      child: ClipRRect(
          borderRadius: BorderRadius.circular(Rad.lg),
          child: Material(
              color: Colors.transparent, child: Column(children: out))),
    );
  }
}

/// Large screen title with a quiet subtitle (used by Vault, Photos, Files...).
class LargeTitle extends StatelessWidget {
  const LargeTitle({super.key, required this.title, this.subtitle});
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          Sp.gutter + Sp.x4, Sp.x4, Sp.gutter, Sp.x12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: Ty.largeTitle.copyWith(fontSize: 40, letterSpacing: -1.2),
              maxLines: 1,
              overflow: TextOverflow.ellipsis),
          if (subtitle != null) ...[
            const SizedBox(height: Sp.x4),
            Text(subtitle!,
                style: Ty.subhead.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()]),
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
          ],
        ],
      ),
    );
  }
}

/// Round 44 dp glass back/close button.
class RoundBack extends StatelessWidget {
  const RoundBack({super.key, this.onTap});
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => GlassIconButton(
      icon: Icons.arrow_back_ios_new,
      tooltip: 'Back',
      onPressed: onTap ?? () => Navigator.of(context).pop());
}

/// Staggered entrance (fade + 12 dp slide). Honours the system "remove animations" setting.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({super.key, required this.child, this.delay = 0});
  final Widget child;

  /// Stagger step (each step is 70 ms).
  final int delay;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: Mo.slow);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _c.value = 1;
    } else {
      Future<void>.delayed(Duration(milliseconds: 70 * widget.delay), () {
        if (mounted) _c.forward();
      });
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = CurvedAnimation(parent: _c, curve: Mo.emphasized);
    return AnimatedBuilder(
      animation: a,
      builder: (context, child) => Opacity(
          opacity: a.value,
          child: Transform.translate(
              offset: Offset(0, 12 * (1 - a.value)), child: child)),
      child: widget.child,
    );
  }
}
