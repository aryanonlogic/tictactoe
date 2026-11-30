import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tictactoe/game/secret_hold.dart';

void main() {
  late int fired;
  late List<String> haptics;

  setUp(() {
    fired = 0;
    haptics = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'HapticFeedback.vibrate') {
        haptics.add(c.arguments as String);
      }
      return null;
    });
  });

  Future<int> pumpHold(WidgetTester t, {VoidCallback? onTapBelow}) async {
    await t.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox(
          width: 200,
          height: 200,
          child: Stack(children: [
            Positioned.fill(
                child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onTapBelow ?? () {})),
            Positioned.fill(child: SecretHold(onComplete: () => fired++)),
          ]),
        ),
      ),
    ));
    return 0;
  }

  testWidgets('fires exactly once after 3.0 s, with a light haptic', (t) async {
    await pumpHold(t);
    final g = await t.startGesture(const Offset(400, 300));
    await t.pump(const Duration(milliseconds: 2990));
    expect(fired, 0);
    await t.pump(const Duration(milliseconds: 20));
    expect(fired, 1);
    expect(haptics, ['HapticFeedbackType.lightImpact']);
    await t.pump(const Duration(seconds: 5));
    expect(fired, 1, reason: 'holding longer must not fire again');
    await g.up();
  });

  testWidgets('lifting early disarms it', (t) async {
    await pumpHold(t);
    final g = await t.startGesture(const Offset(400, 300));
    await t.pump(const Duration(seconds: 2));
    await g.up();
    await t.pump(const Duration(seconds: 5));
    expect(fired, 0);
    expect(haptics, isEmpty);
  });

  testWidgets('moving beyond the slop disarms it, small jitter does not',
      (t) async {
    await pumpHold(t);
    var g = await t.startGesture(const Offset(400, 300));
    await g.moveBy(const Offset(6, 6));
    await t.pump(const Duration(milliseconds: 3100));
    expect(fired, 1, reason: 'finger jitter within the slop is fine');
    await g.up();

    g = await t.startGesture(const Offset(400, 300));
    await t.pump(const Duration(seconds: 1));
    await g.moveBy(const Offset(40, 0));
    await t.pump(const Duration(seconds: 5));
    expect(fired, 1, reason: 'a drag must cancel');
    await g.up();
  });

  testWidgets('pointer cancel disarms it', (t) async {
    await pumpHold(t);
    final g = await t.startGesture(const Offset(400, 300));
    await t.pump(const Duration(seconds: 1));
    await g.cancel();
    await t.pump(const Duration(seconds: 5));
    expect(fired, 0);
  });

  testWidgets('a second finger is never the secret', (t) async {
    await pumpHold(t);
    final a = await t.startGesture(const Offset(400, 300), pointer: 1);
    await t.pump(const Duration(seconds: 1));
    final b = await t.startGesture(const Offset(420, 310), pointer: 2);
    await t.pump(const Duration(seconds: 5));
    expect(fired, 0);
    await a.up();
    await b.up();
  });

  testWidgets(
      'does not conflict with taps: a quick tap still reaches the widget below and never fires',
      (t) async {
    var taps = 0;
    await pumpHold(t, onTapBelow: () => taps++);
    await t.tapAt(const Offset(400, 300));
    await t.pump(const Duration(seconds: 4));
    expect(taps, 1);
    expect(fired, 0);
  });

  testWidgets('disposing while armed cancels the timer', (t) async {
    await pumpHold(t);
    final g = await t.startGesture(const Offset(400, 300));
    await t.pump(const Duration(seconds: 1));
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    expect(fired, 0);
    await g.up();
  });
}
