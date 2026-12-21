import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/ui/chat/chat_list.dart';
import 'package:dsh_app/ui/chat/widgets/assistant_message.dart';
import 'package:dsh_app/ui/chat/widgets/tool_row.dart';
import 'package:dsh_app/ui/chat/widgets/turn_process.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';
import 'support/sample_chat.dart';

final _time = DateTime(2026, 10, 23);
ChatState state({
  bool running = true,
  List<PendingPrompt> pending = const [],
  int steps = 15,
  bool longHistory = false,
  bool steering = false,
}) => ChatState(
  loading: false,
  running: running,
  pending: pending,
  items: [
    if (longHistory)
      user(0, List.generate(30, (i) => 'Earlier history paragraph $i remains above the current turn.').join('\n\n')),
    user(2, '问题'),
    for (var i = 0; i < steps; i++) ...[
      tool('t$i', 'bash', {'command': 'echo $i'}, result: '$i'),
      assistant(i + 3, '', reasoning: '思考 $i'),
    ],
    if (steering) user(50, '补充说明'),
    assistant(100, '最终回答', rowKey: 'm1.20'),
  ],
  turns: [
    TurnTrace(
      turn: 1,
      startSeq: 1,
      start: _time,
      spans: const [],
      endSeq: running ? null : 101,
      end: running ? null : _time.add(const Duration(seconds: 30)),
      endReason: running ? null : const TurnEndReason('completed'),
    ),
  ],
);

Future<ChatHarness> mount(WidgetTester tester, {bool reduced = false, int steps = 15, bool longHistory = false}) async {
  usePhoneView(tester);
  final harness = ChatHarness(
    session: 's1',
    states: {'s1': state(steps: steps, longHistory: longHistory)},
  );
  await tester.pumpWidget(
    testApp(
      Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: const ChatList(sessionId: 's1', topInset: 0, bottomInset: 0),
          ),
        ),
      ),
      overrides: harness.overrides,
    ),
  );
  await pumpFrames(tester, 4);
  return harness;
}

ScrollPosition position(WidgetTester tester) => tester
    .state<ScrollableState>(find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first)
    .position;

void main() {
  setUpAll(loadTestFonts);
  for (final fluid in [false, true]) {
    for (final steering in [false, true]) {
      for (final loadingFirst in [false, true]) {
        testWidgets(
          'opening an active turn preserves visible history on completion (fluid=$fluid, steering=$steering, loading=$loadingFirst)',
          (tester) async {
            usePhoneView(tester);
            final harness = ChatHarness(
              session: 's1',
              states: {'s1': loadingFirst ? const ChatState() : state(longHistory: true, steering: steering)},
            );
            await tester.pumpWidget(
              testApp(
                Scaffold(
                  body: AppMotionScope(
                    fluid: fluid,
                    child: const ChatList(sessionId: 's1', topInset: 24, bottomInset: 6),
                  ),
                ),
                overrides: harness.overrides,
              ),
            );
            if (loadingFirst) {
              harness.controllers['s1']!.emit(state(longHistory: true, steering: steering));
              await tester.pump();
            }
            final reply = find.byWidgetPredicate((w) => w is AssistantMessage && w.item.text == '最终回答');
            final viewport = tester.getRect(find.byType(ChatList));
            // Keeping the running turn after the center must not introduce an initial jump.
            expect(tester.getBottomRight(reply).dy, closeTo(viewport.bottom - 6 - AppSpace.sm, .5));
            final history = find.byKey(const ValueKey('u0'));
            for (var drag = 0; drag < 12; drag++) {
              await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
              await pumpFrames(tester, 35);
              if (history.evaluate().isNotEmpty && tester.getBottomRight(history).dy > viewport.bottom + 100) break;
            }
            final before = tester.getRect(history);
            expect(before.top, lessThan(viewport.top + 24));
            expect(
              before.bottom,
              greaterThan(viewport.bottom + 100),
              reason: 'The reader sees history; the changing current turn is below the whole viewport.',
            );
            harness.controllers['s1']!.emit(state(running: false, longHistory: true, steering: steering));
            await pumpFrames(tester, 12);
            expect(tester.getRect(history).top, closeTo(before.top, .5));
            expect(tester.takeException(), isNull);
            // Completion still folds immediately, and explicitly returning to the latest works.
            await tester.tap(find.byIcon(AppIcons.scrollToBottom));
            await pumpFrames(tester, 35);
            expect(position(tester).pixels, closeTo(position(tester).maxScrollExtent, .5));
            expect(find.byType(TurnProcess), findsOneWidget);
            expect(find.byType(ToolRow), findsNothing);
          },
        );
      }
    }
  }
  testWidgets('pinned completion collapses monotonically and keeps the reply bottom fixed', (tester) async {
    // Keep this original bottom-follow contract in the scrollable regime.
    final harness = await mount(tester, longHistory: true);
    final reply = find.byWidgetPredicate((w) => w is AssistantMessage && w.item.text == '最终回答');
    final bottom = tester.getBottomRight(reply).dy;
    harness.controllers['s1']!.emit(state(running: false, longHistory: true));
    await tester.pump();
    var previous = tester.getSize(find.byType(TurnProcess)).height;
    for (var i = 0; i < 25; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final height = tester.getSize(find.byType(TurnProcess)).height;
      expect(position(tester).maxScrollExtent, greaterThan(position(tester).minScrollExtent));
      expect(height, lessThanOrEqualTo(previous + 0.5));
      expect(tester.getBottomRight(reply).dy, closeTo(bottom, 0.5));
      expect(position(tester).pixels, closeTo(position(tester).maxScrollExtent, 0.5));
      previous = height;
    }
    expect(find.byType(ToolRow), findsNothing);
    expect(previous, 32);
    position(tester).jumpTo(position(tester).minScrollExtent);
    await tester.pump();
    position(tester).jumpTo(position(tester).maxScrollExtent);
    await tester.pump();
    expect(tester.getSize(find.byType(TurnProcess)).height, 32);
  });
  testWidgets('a minimal live fold keeps its top fixed while the last thinking folds away', (tester) async {
    final harness = await mount(tester, steps: 1);
    final reply = find.byWidgetPredicate((w) => w is AssistantMessage && w.item.text == '最终回答');
    final expectedTop = tester.getTopLeft(find.byType(ChatList)).dy + AppSpace.sm;
    final thinking = find.byWidgetPredicate((w) => w is AssistantMessage && w.item.reasoning.trim() == '思考 0');
    expect(thinking, findsOneWidget, reason: '最新一段思考在运行中留在折叠外面');
    expect(find.byType(ToolRow), findsNothing, reason: '运行中的过程已经收成一行');
    final before = tester.getBottomRight(reply).dy;
    final liveHeight = tester.getSize(find.byType(TurnProcess)).height;
    harness.controllers['s1']!.emit(state(running: false, steps: 1));
    await tester.pump();
    expect(thinking, findsNothing, reason: '轮结束后最后一段思考也收进去');
    expect(tester.getBottomRight(reply).dy, lessThan(before - .5));
    var previousBottom = tester.getBottomRight(reply).dy;
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
      final bottom = tester.getBottomRight(reply).dy;
      expect(bottom, greaterThanOrEqualTo(previousBottom - .5), reason: 'frame $frame must not reverse');
      expect(tester.getTopLeft(find.byKey(const ValueKey('u2'))).dy, closeTo(expectedTop, .5));
      expect(tester.takeException(), isNull, reason: 'frame $frame');
      previousBottom = bottom;
    }
    // 运行中的折叠条比完成后的摘要行高;结束后长出的这一段随最后一段思考一起收回。
    expect(previousBottom, closeTo(before - (liveHeight - 32), .5));
    expect(tester.getSize(find.byType(TurnProcess)).height, 32);
    expect(find.byType(ToolRow), findsNothing);
  });
  for (final steps in [2, 15]) {
    testWidgets('completion keeps the top fixed while reply actions reveal ($steps steps)', (tester) async {
      final harness = await mount(tester, steps: steps);
      final reply = find.byWidgetPredicate((w) => w is AssistantMessage && w.item.text == '最终回答');
      final expectedTop = tester.getTopLeft(find.byType(ChatList)).dy + AppSpace.sm;
      expect(find.byType(ToolRow), findsNothing, reason: '运行中已折成一行，没有可逐条点开的工具行');
      final anchoredBottom = tester.getBottomRight(reply).dy;
      final liveHeight = tester.getSize(find.byType(TurnProcess)).height;
      harness.controllers['s1']!.emit(state(running: false, steps: steps));
      await tester.pump();
      var previousBottom = tester.getBottomRight(reply).dy;
      expect(previousBottom, lessThan(anchoredBottom), reason: '结束后最后一段思考收进摘要');
      for (var frame = 0; frame < 30; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        final p = position(tester);
        final bottom = tester.getBottomRight(reply).dy;
        expect(bottom, greaterThanOrEqualTo(previousBottom - .5), reason: 'frame $frame must not reverse');
        expect(tester.getTopLeft(find.byKey(const ValueKey('u2'))).dy, closeTo(expectedTop, .5));
        expect(p.minScrollExtent, closeTo(p.maxScrollExtent, .01));
        expect(p.pixels, closeTo(p.minScrollExtent, .01));
        expect(tester.takeException(), isNull, reason: 'frame $frame');
        previousBottom = bottom;
      }
      expect(previousBottom, closeTo(anchoredBottom - (liveHeight - 32), .5));
      expect(tester.getSize(find.byType(TurnProcess)).height, 32);
      expect(find.byType(ToolRow), findsNothing);
    });
  }
  testWidgets('a running fold says how many earlier steps are hidden and opens them with a current divider', (
    tester,
  ) async {
    await mount(tester, steps: 2);
    expect(find.text('展开之前 3 步'), findsOneWidget);
    expect(find.text('思考 1 · 运行 2'), findsOneWidget);
    expect(find.text('以下为当前'), findsNothing);
    expect(find.byType(ToolRow), findsNothing, reason: '运行中的过程默认只留展开条和最新一步');
    await tester.tap(find.byType(TurnProcess));
    await pumpFrames(tester, 30);
    expect(find.text('收起之前 3 步'), findsWidgets);
    expect(find.text('以下为当前'), findsOneWidget);
    expect(find.byType(ToolRow), findsNWidgets(2));
  });
  testWidgets('a live fold still closes as soon as the turn ends while the list is scrolled up', (tester) async {
    final harness = await mount(tester, longHistory: true);
    position(tester).jumpTo(position(tester).maxScrollExtent - 50);
    await pumpFrames(tester, 5);
    final p = position(tester);
    expect(p.pixels, lessThan(p.maxScrollExtent - 10), reason: '往上翻过了，不再贴底');
    expect(find.byType(TurnProcess), findsOneWidget);
    expect(find.byType(ToolRow), findsNothing);
    final at = p.pixels;
    harness.controllers['s1']!.emit(state(running: false, longHistory: true));
    await pumpFrames(tester, 10);
    expect(find.byType(TurnProcess), findsOneWidget);
    expect(find.byType(ToolRow), findsNothing);
    expect(position(tester).pixels, closeTo(at, .5), reason: '收尾不打断正在看的位置');
  });
  testWidgets('a tool detail opened during the turn closes when the turn folds', (tester) async {
    final harness = await mount(tester);
    await tester.tap(find.byType(TurnProcess));
    await pumpFrames(tester, 30);
    final position = tester.state<ScrollableState>(
      find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
    ).position;
    if (position.pixels < position.maxScrollExtent - 1) {
      position.jumpTo(position.maxScrollExtent);
      await pumpFrames(tester, 5);
    }
    final last = find.byWidgetPredicate((w) => w is ToolRow && w.item.callId == 't14');
    expect(last, findsOneWidget, reason: '展开后能看到折进去的步骤');
    await tester.tap(find.descendant(of: last, matching: find.text('运行')));
    await pumpFrames(tester, 5);
    expect(find.byType(ToolDetail), findsOneWidget);
    harness.controllers['s1']!.emit(state(running: false));
    await pumpFrames(tester, 25);
    expect(find.byType(TurnProcess), findsOneWidget);
    expect(find.byType(ToolDetail), findsNothing);
    expect(tester.getSize(find.byType(TurnProcess)).height, 32, reason: '轮结束后手动展开的过程也收起');
  });
  testWidgets('an expanded live process floats a collapse capsule once its header is out of view', (tester) async {
    await mount(tester, steps: 15);
    bool shown() {
      final cue = find.byKey(const ValueKey('fold-cue'));
      if (cue.evaluate().isEmpty) return false;
      return tester.widget<AnimatedOpacity>(find.descendant(of: cue, matching: find.byType(AnimatedOpacity)).first).opacity ==
          1;
    }

    expect(find.byKey(const ValueKey('fold-cue')), findsNothing);
    await tester.tap(find.byType(TurnProcess));
    await pumpFrames(tester, 30);
    expect(find.textContaining('收起之前'), findsWidgets);
    expect(shown(), isFalse, reason: '摘要条还在屏上:点顶上那条就够了');
    position(tester).jumpTo(position(tester).maxScrollExtent);
    await pumpFrames(tester, 5);
    expect(shown(), isTrue, reason: '摘要在屏顶之外了:底部浮出「收起」');
    await tester.tap(find.byKey(const ValueKey('fold-cue')));
    await pumpFrames(tester, 30);
    expect(find.textContaining('展开之前'), findsOneWidget);
    expect(find.byKey(const ValueKey('fold-cue')), findsNothing);
    expect(find.byType(ToolRow), findsNothing);
  });
  testWidgets('the floating collapse capsule hides again when the header scrolls back into view', (tester) async {
    await mount(tester, steps: 15);
    await tester.tap(find.byType(TurnProcess));
    await pumpFrames(tester, 30);
    final p = position(tester);
    p.jumpTo(p.maxScrollExtent);
    await pumpFrames(tester, 5);
    final cue = find.byKey(const ValueKey('fold-cue'));
    expect(
      tester.widget<AnimatedOpacity>(find.descendant(of: cue, matching: find.byType(AnimatedOpacity)).first).opacity,
      1,
    );
    p.jumpTo(0);
    await pumpFrames(tester, 5);
    expect(
      tester.widget<AnimatedOpacity>(find.descendant(of: cue, matching: find.byType(AnimatedOpacity)).first).opacity,
      0,
      reason: '滚回摘要条可见时,底部胶囊收起来',
    );
  });
  testWidgets('reduced motion settles immediately without a residual animation', (tester) async {
    final harness = await mount(tester, reduced: true);
    harness.controllers['s1']!.emit(state(running: false));
    await tester.pump();
    expect(tester.getSize(find.byType(TurnProcess)).height, 32);
    expect(find.byType(ToolRow), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expect(tester.binding.transientCallbackCount, 0);
  });
}
