import 'package:flutter/material.dart';

/// Design tokens. Every screen uses these (spacing, type scale, radii, elevation, motion), never ad-hoc numbers.
/// Palette stays strictly black / white / neutral grey (enforced by the UI audit).
/// Vault page background (near-white paper).
const Color kPaper = Color(0xFFFBFBF9);

class Sp {
  static const double x2 = 2,
      x4 = 4,
      x8 = 8,
      x12 = 12,
      x16 = 16,
      x20 = 20,
      x24 = 24,
      x32 = 32,
      x48 = 48,
      x64 = 64;

  /// Screen edge gutter.
  static const double gutter = 16;
}

class Rad {
  static const double xs = 8, sm = 12, md = 16, lg = 20, xl = 28, pill = 999;
  static BorderRadius get tile => BorderRadius.circular(sm);
  static BorderRadius get card => BorderRadius.circular(lg);
}

/// Type scale (sp). Minimum 12 so it also passes the audit at 1.5x.
class Ty {
  static const Color ink = Color(0xFF0A0A0A);
  static const Color sub = Color(0xFF6E6E6A);
  static const TextStyle largeTitle = TextStyle(
      fontSize: 32,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.8,
      height: 1.1,
      color: ink);
  static const TextStyle display = TextStyle(
      fontSize: 36, fontWeight: FontWeight.w300, height: 1.1, color: ink);

  /// Large light numerals for the hero tiles (tabular so counts never jitter).
  static const TextStyle numeral = TextStyle(
    fontSize: 44,
    fontWeight: FontWeight.w200,
    letterSpacing: -1.5,
    height: 1.0,
    color: ink,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
  );
  static const TextStyle tabular =
      TextStyle(fontFeatures: <FontFeature>[FontFeature.tabularFigures()]);
  static const TextStyle eyebrow = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w600,
      letterSpacing: 1.4,
      height: 1.2,
      color: sub);
  static const TextStyle title = TextStyle(
      fontSize: 20,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.3,
      height: 1.2,
      color: ink);
  static const TextStyle headline = TextStyle(
      fontSize: 17,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
      height: 1.25,
      color: ink);
  static const TextStyle body = TextStyle(
      fontSize: 16, fontWeight: FontWeight.w400, height: 1.35, color: ink);
  static const TextStyle callout = TextStyle(
      fontSize: 15, fontWeight: FontWeight.w500, height: 1.3, color: ink);
  static const TextStyle subhead = TextStyle(
      fontSize: 14, fontWeight: FontWeight.w400, height: 1.3, color: sub);
  static const TextStyle footnote = TextStyle(
      fontSize: 13, fontWeight: FontWeight.w400, height: 1.3, color: sub);
  static const TextStyle caption = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      letterSpacing: 0.1,
      height: 1.25,
      color: sub);
}

class Elev {
  static const List<BoxShadow> none = <BoxShadow>[];
  static const List<BoxShadow> low = <BoxShadow>[
    BoxShadow(color: Color(0x0F000000), blurRadius: 8, offset: Offset(0, 2)),
  ];
  static const List<BoxShadow> mid = <BoxShadow>[
    BoxShadow(color: Color(0x14000000), blurRadius: 24, offset: Offset(0, 8)),
    BoxShadow(color: Color(0x0A000000), blurRadius: 4, offset: Offset(0, 1)),
  ];
}

class Mo {
  /// Spring used for press feedback and selection (physics-style overshoot-free settle).
  static const SpringDescription spring =
      SpringDescription(mass: 1, stiffness: 420, damping: 30);

  static const Duration fast = Duration(milliseconds: 140);
  static const Duration base = Duration(milliseconds: 240);
  static const Duration slow = Duration(milliseconds: 380);
  static const Curve out = Curves.easeOutCubic;
  static const Curve inOut = Curves.easeInOutCubic;
  static const Curve emphasized = Curves.easeOutQuart;
}

/// Columns for a grid so tiles stay ~[target] dp wide on any window (phone, tablet, Chromebook).
int gridColumns(double width,
        {double target = 112, int min = 3, int max = 10}) =>
    (width / target).floor().clamp(min, max);

/// Shrinks fixed layouts on short windows (used by the keypad and empty states).
double heightScale(BuildContext c, {double full = 700, double floor = 0.62}) =>
    (MediaQuery.sizeOf(c).height / full).clamp(floor, 1.0);
