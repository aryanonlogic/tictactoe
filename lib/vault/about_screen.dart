import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../design.dart';
import '../native.dart';
import '../ui.dart';
import 'widgets.dart';

/// Used until the platform reports the installed version (kept equal to pubspec.yaml by a test).
const String kFallbackVersion = '1.1.0';

/// Cinematic About page: the hold target, big light type, credits.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen>
    with SingleTickerProviderStateMixin {
  String _version = kFallbackVersion;
  late final AnimationController _ring = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1600));
  bool _started = false;

  @override
  void initState() {
    super.initState();
    Native.appVersion().then((v) {
      if (mounted && v != null && v.isNotEmpty) setState(() => _version = v);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _ring.value = 1;
    } else {
      _ring.forward();
    }
  }

  @override
  void dispose() {
    _ring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: LayoutBuilder(
        builder: (context, c) {
          final w = c.maxWidth;
          final h = c.maxHeight;
          final gridH = (h * 0.36).clamp(150.0, 340.0);
          final fs = (w * 0.125).clamp(30.0, 58.0);
          final light = TextStyle(
              fontSize: fs,
              fontWeight: FontWeight.w200,
              letterSpacing: -fs * 0.03,
              height: 1.04,
              color: kInk);
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: h),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      SizedBox(
                        height: gridH + MediaQuery.paddingOf(context).top,
                        width: double.infinity,
                        child: AnimatedBuilder(
                          animation: _ring,
                          builder: (context, _) => CustomPaint(
                              painter: _GridPainter(
                                  Curves.easeOutCubic.transform(_ring.value),
                                  MediaQuery.paddingOf(context).top)),
                        ),
                      ),
                      SafeArea(
                        child: Padding(
                            padding: const EdgeInsets.fromLTRB(
                                Sp.gutter, Sp.x8, 0, 0),
                            child: const RoundBack()),
                      ),
                    ],
                  ),
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(Sp.x24, Sp.x24, Sp.x24,
                            Sp.x32 + MediaQuery.paddingOf(context).bottom),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FadeSlideIn(
                              delay: 1,
                              child: Text.rich(
                                TextSpan(style: light, children: [
                                  const TextSpan(text: 'It’s a '),
                                  TextSpan(
                                      text: 'game',
                                      style: light.copyWith(
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: -fs * 0.04)),
                                  const TextSpan(
                                      text: '.\nUntil you hold\nthe middle.'),
                                ]),
                              ),
                            ),
                            const SizedBox(height: Sp.x24),
                            FadeSlideIn(
                              delay: 2,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('No cloud. No account. No questions.',
                                      style: Ty.body.copyWith(
                                          color: const Color(0xFF55554F))),
                                  const SizedBox(height: Sp.x4),
                                  Text('What you put here, stays here.',
                                      style: Ty.body.copyWith(
                                          fontWeight: FontWeight.w600)),
                                ],
                              ),
                            ),
                            const SizedBox(height: Sp.x48),
                            FadeSlideIn(
                              delay: 3,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('CONCEPTUALIZED BY',
                                      style: Ty.eyebrow.copyWith(
                                          letterSpacing: 2.4, fontSize: 12)),
                                  const SizedBox(height: Sp.x4),
                                  Text('Ayush',
                                      style: TextStyle(
                                          fontSize: 36,
                                          fontWeight: FontWeight.w200,
                                          letterSpacing: -0.8,
                                          color: kInk)),
                                  const SizedBox(height: Sp.x16),
                                  const Divider(
                                      height: 1,
                                      thickness: 0.5,
                                      color: Color(0xFFD9D9D6)),
                                  const SizedBox(height: Sp.x16),
                                  Text.rich(
                                      TextSpan(style: Ty.body, children: const [
                                    TextSpan(text: 'A product by '),
                                    TextSpan(
                                        text: 'Lucenq',
                                        style: TextStyle(
                                            fontWeight: FontWeight.w800)),
                                  ])),
                                  const SizedBox(height: Sp.x16),
                                  Text('VERSION $_version',
                                      style: Ty.eyebrow
                                          .copyWith(letterSpacing: 2.4)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Hairline 3x3 grid with a thin ring and dot in the centre cell (the hold target).
class _GridPainter extends CustomPainter {
  _GridPainter(this.t, this.top);
  final double t;
  final double top;

  @override
  void paint(Canvas canvas, Size s) {
    final line = Paint()
      ..color = const Color(0xFFE2E2DE)
      ..strokeWidth = 0.8;
    final cw = s.width / 3;
    final ch = s.height / 3;
    for (var i = 1; i < 3; i++) {
      canvas.drawLine(Offset(cw * i, 0), Offset(cw * i, s.height), line);
      canvas.drawLine(Offset(0, ch * i), Offset(s.width, ch * i), line);
    }
    canvas.drawLine(
        Offset(0, s.height - 0.4), Offset(s.width, s.height - 0.4), line);
    final c = Offset(s.width / 2, s.height / 2);
    final r = math.min(cw, ch) * 0.3;
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r),
      -math.pi * 0.5,
      math.pi * 2 * 0.86 * t,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round
        ..color = kInk,
    );
    canvas.drawCircle(c, 3 * t, Paint()..color = kInk);
  }

  @override
  bool shouldRepaint(covariant _GridPainter old) =>
      old.t != t || old.top != top;
}
