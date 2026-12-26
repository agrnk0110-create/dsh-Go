// With a schedule, the clock key sits at the tail of the 23pt single-row
// phone header, right beside the model chip and two points before the
// 新对话 key: a 36pt round key whose touch area spans the bar's height. It
// takes the room from the title, never from the mirror (≡ and + equal, 6 from
// the edges, every piece centred on one line).

import 'package:dsh_app/plugins/native/native_state.dart' show nativeBridgeProvider;
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/header_schedule_state.dart';
import 'package:dsh_app/state/models_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/chat/chat_header.dart';
import 'package:dsh_app/ui/chat/header_schedule.dart';
import 'package:dsh_app/ui/chat/model_sheet.dart';
import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

final _now = DateTime(2026, 10, 24, 15, 30);

final _task = ScheduleTask(
  id: 'sch-1',
  sessionId: 's1',
  kind: 'every',
  title: '检查夜间构建',
  prompt: '看一眼构建',
  active: true,
  record: const {'id': 'sch-1', 'kind': 'every'},
  everySeconds: 7200,
  scheduledAt: DateTime(2026, 10, 24, 21, 30),
);

/// Whether the conversation has the task; flip it and invalidate the source.
class _Scheduled {
  _Scheduled(this.on);
  bool on;
}

Future<void> _pump(
  WidgetTester tester, {
  required double width,
  required double scale,
  required _Scheduled scheduled,
  String status = '连接已断开',
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    testApp(
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ChatHeader(
                title: '修复登录重复提交',
                status: HeaderStatus(StatusTone.error, status),
                trailing: ModelChip(selection: testCatalog.defaultSelection, onSelected: (_) {}, grouped: true),
                onOpenDrawer: () {},
                onTitleTap: () {},
                onNewChat: () {},
              ),
            ),
          ),
        ),
      ),
      overrides: [
        activeConnectionProvider.overrideWithValue(AsyncData<HostConnection?>(fakeConnection)),
        nativeBridgeProvider.overrideWithValue(null),
        sessionsProvider.overrideWith(FakeSessions.new),
        currentSessionProvider.overrideWith(() => FixedSession('s1')),
        modelCatalogProvider.overrideWith((ref) async => testCatalog),
        sessionSchedulesProvider.overrideWith((ref, id) async => scheduled.on ? [_task] : const <ScheduleTask>[]),
        scheduleClockProvider.overrideWithValue(() => _now),
      ],
    ),
  );
  await pumpFrames(tester);
}

Rect _rect(WidgetTester tester, String key) => tester.getRect(find.byKey(ValueKey(key)));

/// How many of [text]'s characters are on screen (before the ellipsis).
int _titleChars(WidgetTester tester, String text) {
  final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
  if (!paragraph.didExceedMaxLines) return text.length;
  final ellipsis = TextPainter(
    text: TextSpan(text: '\u2026', style: paragraph.text.style),
    textScaler: paragraph.textScaler,
    textDirection: TextDirection.ltr,
  )..layout();
  final em = paragraph.textScaler.scale(paragraph.text.style!.fontSize!);
  final chars = ((paragraph.size.width - ellipsis.width) / em + 0.01).floor();
  ellipsis.dispose();
  return chars;
}

void main() {
  for (final width in [360.0, 390.0, 412.0]) {
    for (final scale in [1.0, 1.3, 1.5, 2.0]) {
      testWidgets('clock beside the title at $width and $scale', (tester) async {
        final semantics = tester.ensureSemantics();
        await _pump(tester, width: width, scale: scale, scheduled: _Scheduled(true));
        expect(tester.takeException(), isNull);
        final bar = _rect(tester, 'chat-header-bar');
        final pill = _rect(tester, 'chat-title-pill');
        final menu = _rect(tester, 'chat-menu');
        final fresh = _rect(tester, 'chat-new-chat');
        final chip = tester.getRect(find.byType(ModelChip));
        final title = tester.getRect(find.text('修复登录重复提交'));
        final status = tester.getRect(find.text('连接已断开'));

        // The mirror holds and the phone gaps are 6 outside and 2 between.
        expect(pill.top - bar.top, closeTo(bar.bottom - pill.bottom, 0.1));
        expect(menu.size, const Size.square(44));
        expect(fresh.size, menu.size);
        expect(menu.left, 6);
        expect(width - fresh.right, 6);
        expect(pill.left - menu.right, closeTo(2, 0.01));
        for (final piece in [menu, fresh, chip]) {
          expect(piece.center.dy, closeTo(pill.center.dy, 0.1));
        }
        expect(title.left - pill.left, moreOrLessEquals(3, epsilon: 0.5));
        expect(title.right, lessThanOrEqualTo(pill.right + 0.5));
        expect(status.top, greaterThanOrEqualTo(pill.top));
        expect(status.bottom, lessThanOrEqualTo(pill.bottom));
        // At default and moderately larger text the five-character status fits.
        if (scale <= 1.3) {
          expect(
            tester.renderObject<RenderParagraph>(find.text('连接已断开')).didExceedMaxLines,
            isFalse,
            reason: 'five characters of status fit',
          );
        }
        // 23pt glyphs: the 107px title floor is just over three of them.
        if (scale == 1) expect(_titleChars(tester, '修复登录重复提交'), greaterThanOrEqualTo(3), reason: 'title floor');

        final clock = find.byKey(const ValueKey('chat-schedule'));
        expect(clock.hitTestable(), findsOneWidget);
        expect(find.bySemanticsLabel(RegExp('^自动化任务')), findsOneWidget);
        final key = _rect(tester, 'chat-schedule-key');
        final hit = _rect(tester, 'chat-schedule');

        // A 36pt round key whose touch area is at least 44pt and spans the bar.
        expect(key.size, const Size.square(HeaderScheduleCap.size));
        expect(hit.height, greaterThanOrEqualTo(44));
        expect(hit.top, greaterThanOrEqualTo(bar.top));
        expect(hit.bottom, lessThanOrEqualTo(bar.bottom));
        expect(key.center.dy, closeTo(pill.center.dy, 0.5));
        expect(hit.center.dy, closeTo(pill.center.dy, 0.5));

        // It closes the tail: flush against the model chip and two points
        // before the new-chat key, with its 8pt lead-in before the circle.
        expect(hit.left, closeTo(chip.right, 0.5));
        expect(hit.right, closeTo(fresh.left - 2, 0.5));
        expect(key.left - hit.left, moreOrLessEquals(HeaderScheduleCap.gap, epsilon: 0.5));
        semantics.dispose();
      });
    }
  }

  testWidgets('the clock takes the room from the title, not from the mirror', (tester) async {
    final scheduled = _Scheduled(false);
    // The narrowest phone: with real glyphs a 390 bar has room to spare.
    await _pump(tester, width: 320, scale: 1, scheduled: scheduled);
    final plainChip = tester.getRect(find.byType(ModelChip));
    final plainPill = _rect(tester, 'chat-title-pill');
    final menu = _rect(tester, 'chat-menu');
    final fresh = _rect(tester, 'chat-new-chat');
    expect(find.byKey(const ValueKey('chat-schedule')), findsNothing);

    scheduled.on = true;
    ProviderScope.containerOf(tester.element(find.byType(ChatHeader))).invalidate(sessionSchedulesProvider('s1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-schedule')), findsOneWidget);
    // The clock fits by narrowing the title; the model's name is untouched.
    expect(tester.getRect(find.byType(ModelChip)).width, closeTo(plainChip.width, 0.5));
    final pill = _rect(tester, 'chat-title-pill');
    expect(pill.width, lessThan(plainPill.width));
    // The clock comes without moving the mirror or the pill's line.
    expect(_rect(tester, 'chat-menu'), menu);
    expect(_rect(tester, 'chat-new-chat'), fresh);
    expect(pill.left, plainPill.left);
    expect(pill.top, plainPill.top);
    expect(pill.height, plainPill.height);

    // And goes back to the plain pill.
    scheduled.on = false;
    ProviderScope.containerOf(tester.element(find.byType(ChatHeader))).invalidate(sessionSchedulesProvider('s1'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('chat-schedule')), findsNothing);
    expect(_rect(tester, 'chat-title-pill'), plainPill);
    expect(tester.getRect(find.byType(ModelChip)), plainChip);
  });
}
