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
}
