// 模型在跑时的外圈「双彗星巡边」流光（lib/ui/shell/running_aurora.dart）：
// 何时亮、何时停，轻量档的 10 Hz 步进，以及系统减弱动效时的静止帧。

import 'package:dsh_app/performance/performance_state.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/shell/running_aurora.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show FakeChatController;

const String _session = 's1';

class _Current extends CurrentSessionController {
  _Current(this.id);

  final String? id;

  @override
  String? build() => id;
}

late FakeChatController _chat;
late ValueNotifier<bool> _tickersOn;

Future<void> pumpAurora(
  WidgetTester tester, {
  required bool active,
  bool lightweight = true,
  bool reduceMotion = true,
}) async {
  _chat = FakeChatController(_session, ChatState(running: active));
  _tickersOn = ValueNotifier<bool>(true);
  addTearDown(_tickersOn.dispose);
  final defaults = PerformanceDefaults(
    lightweight: lightweight,
    blur: false,
    reduceMotion: reduceMotion,
    fluidMotion: false,
    petEnabled: false,
    autoStartLocal: false,
    recommendRemote: false,
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        activeAgentBackendProvider.overrideWithValue(null),
        currentSessionProvider.overrideWith(() => _Current(_session)),
        chatProvider.overrideWith2((id) => _chat),
        performanceDefaultsProvider.overrideWithValue(defaults),
      ],
      child: MaterialApp(
        home: ValueListenableBuilder<bool>(
          valueListenable: _tickersOn,
          builder: (context, on, child) => TickerMode(enabled: on, child: child!),
          child: const Scaffold(
            body: Stack(children: [Positioned.fill(child: RunningAurora())]),
          ),
        ),
      ),
    ),
  );
}

RunningAuroraPainter painterOf(WidgetTester tester) =>
    tester.widget<CustomPaint>(find.byKey(const ValueKey('running-aurora'))).painter! as RunningAuroraPainter;

void main() {
  testWidgets('light tier: fades in, steps at 10 Hz, fades out and stops when the run ends', (tester) async {
    await pumpAurora(tester, active: true);
    final glow = painterOf(tester);
    expect(glow.fade.value, 0);

    await tester.pump(); // first frame: the fade starts ticking
    await tester.pump(const Duration(milliseconds: 200));
    expect(glow.fade.value, 1);
    expect(glow.seconds.value, .2);
    // The controller's simulation is done strictly after 200 ms; the tick
    // that stops its ticker costs one more millisecond.
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'after the fade, frames come only from the 100 ms steps');

    final before = glow.seconds.value;
    await tester.pump(const Duration(milliseconds: 98));
    expect(glow.seconds.value, before);
    await tester.pump(const Duration(milliseconds: 1));
    expect(glow.seconds.value, closeTo(before + .1, 1e-9));

    _chat.emit(const ChatState(running: false));
    await tester.pump();
    expect(glow.fade.value, 1, reason: 'the 250 ms fade starts from the top');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 1));
    expect(glow.fade.value, 0);
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);

    final stopped = glow.seconds.value;
    await tester.pump(const Duration(seconds: 1));
    expect(glow.seconds.value, stopped, reason: 'no Timer survives the fade-out');
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('full tier follows vsync while running', (tester) async {
    await pumpAurora(tester, active: true, lightweight: false, reduceMotion: false);
    final glow = painterOf(tester);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(glow.fade.value, 1);
    expect(tester.binding.hasScheduledFrame, isTrue);

    final before = glow.seconds.value;
    await tester.pump(const Duration(milliseconds: 16));
    expect(glow.seconds.value, greaterThan(before));
    expect(glow.seconds.value - before, closeTo(.016, .001));
  });

  testWidgets('system reduced motion leaves a still ring: no clock, no frames', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    await pumpAurora(tester, active: true);
    await tester.pump();
    final glow = painterOf(tester);
    expect(glow.fade.value, 1);
    expect(glow.seconds.value, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);

    await tester.pump(const Duration(seconds: 1));
    expect(glow.seconds.value, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);

    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(glow.fade.value, 1);
    expect(glow.seconds.value, closeTo(.2, .05));
  });

  testWidgets('background stops the clock at once and resuming lights it again', (tester) async {
    await pumpAurora(tester, active: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final glow = painterOf(tester);
    expect(glow.fade.value, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(glow.fade.value, 0);
    final stopped = glow.seconds.value;
    await tester.pump(const Duration(seconds: 1));
    expect(glow.seconds.value, stopped);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(glow.fade.value, 1);
    expect(glow.seconds.value, greaterThan(0));
    addTearDown(() => tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed));
  });

  testWidgets('an offstage TickerMode stops it and brings it back', (tester) async {
    await pumpAurora(tester, active: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final glow = painterOf(tester);
    expect(glow.fade.value, 1);

    _tickersOn.value = false;
    await tester.pump();
    expect(glow.fade.value, 0);
    final stopped = glow.seconds.value;
    await tester.pump(const Duration(seconds: 1));
    expect(glow.seconds.value, stopped);
    expect(tester.binding.hasScheduledFrame, isFalse);

    _tickersOn.value = true;
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(glow.fade.value, 1);
    expect(glow.seconds.value, greaterThan(0));
  });
}
