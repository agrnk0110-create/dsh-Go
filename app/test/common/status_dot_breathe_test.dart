import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget dot(StatusTone tone) => MaterialApp(
    theme: buildLightTheme(),
    home: Scaffold(
      body: StatusDot(tone: tone, alwaysBreathe: true, breatheFor: const Duration(seconds: 1)),
    ),
  );

  Widget stepped(
    StatusTone tone, {
    bool disableAnimations = false,
    bool tickers = true,
    bool breatheInLightMode = false,
  }) => MaterialApp(
    theme: buildLightTheme(),
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: disableAnimations),
      child: TickerMode(
        enabled: tickers,
        child: Scaffold(
          body: StatusDot(
            tone: tone,
            alwaysBreathe: true,
            breatheInLightMode: breatheInLightMode,
            breatheStep: const Duration(milliseconds: 100),
            breatheHalfPeriod: tone == StatusTone.ok
                ? const Duration(milliseconds: 2400)
                : const Duration(milliseconds: 1200),
            breatheMinOpacity: tone == StatusTone.ok ? 0.55 : 0.40,
          ),
        ),
      ),
    ),
  );

  double opacityOf(WidgetTester tester) => tester
      .widget<FadeTransition>(
        find.descendant(of: find.byType(StatusDot), matching: find.byType(FadeTransition)),
      )
      .opacity
      .value;

  testWidgets('alwaysBreathe rests after breatheFor and wakes again on a tone change', (tester) async {
    await tester.pumpWidget(dot(StatusTone.ok));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isTrue);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pumpWidget(dot(StatusTone.warn));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isTrue);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('busy keeps breathing past the window', (tester) async {
    await tester.pumpWidget(dot(StatusTone.busy));
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('alwaysBreathe without breatheFor keeps breathing', (tester) async {
    await tester.pumpWidget(stepped(StatusTone.ok));
    await tester.pump();
    expect(opacityOf(tester), 1.0);

    // 10 Hz: nothing moves during the first 100 ms, then one step lands.
    await tester.pump(const Duration(milliseconds: 99));
    expect(opacityOf(tester), 1.0);
    await tester.pump(const Duration(milliseconds: 1));
    final first = opacityOf(tester);
    expect(first, lessThan(1.0));
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      expect(opacityOf(tester), first, reason: 'no vsync frame in between: one step per 100 ms');
    }

    // 2.4 s is one half cycle: the trough; 4.8 s returns to full brightness.
    await tester.pump(const Duration(milliseconds: 2300));
    expect(opacityOf(tester), closeTo(0.55, 0.002));
    await tester.pump(const Duration(milliseconds: 2400));
    expect(opacityOf(tester), closeTo(1.0, 0.002));

    // A tone change restarts the breath with the warning half cycle and floor.
    await tester.pumpWidget(stepped(StatusTone.warn));
    await tester.pump();
    expect(opacityOf(tester), 1.0);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(opacityOf(tester), closeTo(0.40, 0.002));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(opacityOf(tester), closeTo(1.0, 0.002));
  });

  testWidgets('stepped breathing stops when motion is reduced', (tester) async {
    await tester.pumpWidget(stepped(StatusTone.ok, disableAnimations: true));
    await tester.pump();
    // No opacity animation at all: the dot stays a static, fully opaque circle.
    final fade = find.descendant(of: find.byType(StatusDot), matching: find.byType(FadeTransition));
    expect(fade, findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(milliseconds: 700));
    expect(fade, findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('stepped breathing stops when its tickers are off', (tester) async {
    await tester.pumpWidget(stepped(StatusTone.ok, tickers: false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(opacityOf(tester), 1.0);
    await tester.pump(const Duration(milliseconds: 2000));
    expect(opacityOf(tester), 1.0);
  });

  testWidgets('light mode turns animations off but the header breath keeps going', (tester) async {
    await tester.pumpWidget(stepped(StatusTone.ok, disableAnimations: true, breatheInLightMode: true));
    await tester.pump();
    expect(opacityOf(tester), 1.0);
    await tester.pump(const Duration(milliseconds: 100));
    expect(opacityOf(tester), lessThan(1.0));
    await tester.pump(const Duration(milliseconds: 2300));
    expect(opacityOf(tester), closeTo(0.55, 0.002));
  });

  testWidgets('system reduce motion still stops the header breath in light mode', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(stepped(StatusTone.ok, disableAnimations: true, breatheInLightMode: true));
    await tester.pump();
    final fade = find.descendant(of: find.byType(StatusDot), matching: find.byType(FadeTransition));
    expect(fade, findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(milliseconds: 700));
    expect(fade, findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
