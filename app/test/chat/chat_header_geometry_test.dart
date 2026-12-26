// The chat header at phone widths: a 23pt title, plain 44pt keys mirrored at
// both ends, the model chip as text, and a 6/2 gap rhythm. When the bar is
// crowded (a long title, the agents capsule, large text) the title cuts to
// its box with an ellipsis and nothing overflows. Measured with real fonts.

import 'package:dsh_app/state/agents_state.dart';
import 'package:dsh_app/ui/agents/header_agents.dart';
import 'package:dsh_app/ui/chat/chat_header.dart';
import 'package:dsh_app/ui/chat/model_sheet.dart';
import 'package:dsh_app/ui/common/status_dot.dart';
import 'package:dsh_app/ui/theme/theme.dart' show GlassSurface;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

Future<void> _pump(
  WidgetTester tester, {
  required double width,
  required double scale,
  String title = '修复登录重复提交',
  String status = '连接已断开',
  String? detail,
  String? workspace,
  HeaderStatus? sessionStatus,
  StatusTone statusTone = StatusTone.ok,
  bool chip = true,
  bool agents = false,
  bool disableAnimations = false,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 800);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    testApp(
      Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale), disableAnimations: disableAnimations),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topCenter,
              child: ChatHeader(
                title: title,
                status: HeaderStatus(statusTone, status),
                sessionStatus: sessionStatus,
                detail: detail,
                workspace: workspace,
                trailing: chip
                    ? ModelChip(selection: testCatalog.defaultSelection, onSelected: (_) {}, grouped: true)
                    : null,
                onOpenDrawer: () {},
                onNewChat: () {},
              ),
            ),
          ),
        ),
      ),
      overrides: [
        ...ChatHarness(session: agents ? 's1' : null).overrides,
        if (agents) headerAgentsProvider.overrideWith((ref, id) => const HeaderAgents(children: 3, running: 1)),
      ],
    ),
  );
  await pumpFrames(tester);
}

Rect _rect(WidgetTester tester, String key) => tester.getRect(find.byKey(ValueKey(key)));

/// The model chip's words on screen; null when only ✦ ⌄ are left.
RenderParagraph? _chipWords(WidgetTester tester) {
  final words = find.descendant(of: find.byType(ModelChip), matching: find.byWidgetPredicate((w) => w is Text));
  if (words.evaluate().isEmpty) return null;
  return tester.renderObject<RenderParagraph>(words);
}

RenderParagraph _paragraph(WidgetTester tester, String text) =>
    tester.renderObject<RenderParagraph>(find.descendant(of: find.byType(ChatHeader), matching: find.text(text)));

void main() {
  group('the line under the title', () {
    bool cut(WidgetTester tester, Pattern text) =>
        tester.renderObject<RenderParagraph>(find.textContaining(text).first).didExceedMaxLines;

    testWidgets('a long workspace shortens, the status does not', (tester) async {
      await _pump(tester, width: 360, scale: 1, chip: false, detail: '一个名字特别特别特别特别特别特别特别特别特别长的工作区');
      expect(cut(tester, '连接已断开'), isFalse);
      expect(cut(tester, '工作区'), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a short workspace leaves the status all the room', (tester) async {
      await _pump(tester, width: 360, scale: 1, chip: false, status: '正在重新连接到远程主机', detail: 'dsh');
      expect(cut(tester, '正在重新连接到远程主机'), isFalse);
      expect(cut(tester, 'dsh'), isFalse);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a status wider than the bar shortens itself, nothing overflows', (tester) async {
      await _pump(tester, width: 320, scale: 1, chip: false, status: '正在重新连接' * 10, detail: 'dsh');
      expect(cut(tester, '正在重新连接'), isTrue);
      expect(tester.takeException(), isNull);
    });
  });

  group('the workspace line', () {
    testWidgets('a workspace shares the line with the connection dot', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(
        tester,
        width: 390,
        scale: 1,
        chip: false,
        title: '增加一个新需求',
        status: '已连接',
        detail: 'DSH Remote 中继',
        sessionStatus: const HeaderStatus(StatusTone.ok, '生成中'),
        workspace: 'DSHgo',
      );
      expect(find.text('DSHgo'), findsOneWidget);
      expect(find.text('已连接'), findsNothing);
      expect(find.textContaining('DSH Remote'), findsNothing);
      expect(find.textContaining('生成中'), findsNothing);
      final text = tester.widget<Text>(find.text('DSHgo'));
      expect(text.style?.fontSize, lessThan(15));
      expect(text.style?.fontSize, 11.5);
      expect(text.style?.color?.a, closeTo(0.55, 0.001));
      final dotFinder = find.descendant(of: find.byType(ChatHeader), matching: find.byType(StatusDot));
      expect(dotFinder, findsOneWidget);
      final dot = tester.widget<StatusDot>(dotFinder);
      expect(dot.tone, StatusTone.ok);
      expect(dot.size, 5);
      expect(dot.alwaysBreathe, isTrue);
      expect(dot.breatheFor, isNull);
      expect(dot.breatheHalfPeriod, const Duration(milliseconds: 2400));
      expect(dot.breatheMinOpacity, 0.55);
      expect(dot.breatheStep, const Duration(milliseconds: 100));
      expect(dot.breatheInLightMode, isTrue);
      expect(find.bySemanticsLabel('已连接'), findsOneWidget);
      final title = tester.getRect(find.text('增加一个新需求'));
      final line = tester.getRect(find.text('DSHgo'));
      final dotRect = tester.getRect(dotFinder);
      final pill = _rect(tester, 'chat-title-pill');
      expect(line.top, greaterThanOrEqualTo(title.bottom - 0.5));
      expect(line.bottom, lessThanOrEqualTo(pill.bottom));
      expect(dotRect.left, greaterThan(line.right));
      expect(dotRect.right, lessThanOrEqualTo(pill.right));
      expect(dotRect.center.dy, closeTo(line.center.dy, 1));
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('a running turn still shows the workspace', (tester) async {
      await _pump(
        tester,
        width: 390,
        scale: 1,
        chip: false,
        status: '已连接',
        detail: 'DSH Remote 中继',
        sessionStatus: const HeaderStatus(StatusTone.busy, '生成中'),
        workspace: 'DSHgo',
      );
      expect(find.text('DSHgo'), findsOneWidget);
      expect(find.textContaining('生成中'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a connection warning keeps the workspace and its breathing dot', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(
        tester,
        width: 390,
        scale: 1,
        chip: false,
        status: '连接已断开',
        statusTone: StatusTone.warn,
        workspace: 'DSHgo',
      );
      expect(find.text('连接已断开'), findsNothing);
      expect(find.text('DSHgo'), findsOneWidget);
      expect(find.bySemanticsLabel('连接已断开'), findsOneWidget);
      final dot = tester.widget<StatusDot>(
        find.descendant(of: find.byType(ChatHeader), matching: find.byType(StatusDot)),
      );
      expect(dot.tone, StatusTone.warn);
      expect(dot.alwaysBreathe, isTrue);
      expect(dot.breatheFor, isNull);
      expect(dot.breatheHalfPeriod, const Duration(milliseconds: 1200));
      expect(dot.breatheMinOpacity, 0.40);
      expect(dot.breatheStep, const Duration(milliseconds: 100));
      expect(dot.breatheInLightMode, isTrue);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });

    testWidgets('a session warning keeps the status line', (tester) async {
      await _pump(
        tester,
        width: 390,
        scale: 1,
        chip: false,
        status: '已连接',
        detail: 'DSH Remote 中继',
        sessionStatus: const HeaderStatus(StatusTone.warn, '等待批准'),
        workspace: 'DSHgo',
      );
      expect(find.textContaining('等待批准'), findsOneWidget);
      expect(find.text('DSHgo'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the connection dot holds still when the system asks for less motion', (tester) async {
      await _pump(
        tester,
        width: 390,
        scale: 1,
        chip: false,
        status: '已连接',
        workspace: 'DSHgo',
        disableAnimations: true,
      );
      expect(find.text('已连接'), findsNothing);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    for (final width in [360.0, 390.0]) {
      for (final scale in [1.0, 1.5, 2.0]) {
        testWidgets('a long workspace shortens at $width × $scale', (tester) async {
          await _pump(
            tester,
            width: width,
            scale: scale,
            chip: false,
            status: '连接已断开',
            workspace: '一个名字特别特别特别特别特别特别特别特别特别特别长的工作区',
          );
          final paragraph = tester.renderObject<RenderParagraph>(find.textContaining('工作区').first);
          expect(paragraph.didExceedMaxLines, isTrue);
          expect(tester.takeException(), isNull);
          final pill = _rect(tester, 'chat-title-pill');
          final line = tester.getRect(find.textContaining('工作区').first);
          expect(line.left, greaterThanOrEqualTo(pill.left));
          expect(line.right, lessThanOrEqualTo(pill.right));
        });
      }
    }
  });

  setUpAll(loadTestFonts);

  for (final width in [360.0, 390.0]) {
    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('header geometry at $width and $scale', (tester) async {
        final semantics = tester.ensureSemantics();
        await _pump(tester, width: width, scale: scale);
        expect(tester.takeException(), isNull);
        final bar = _rect(tester, 'chat-header-bar');
        final pill = _rect(tester, 'chat-title-pill');
        final menu = _rect(tester, 'chat-menu');
        final fresh = _rect(tester, 'chat-new-chat');
        final status = tester.getRect(find.text('连接已断开'));
        expect(pill.top - bar.top, closeTo(bar.bottom - pill.bottom, 0.1));
        expect(menu.size, const Size.square(44));
        expect(fresh.size, menu.size);
        expect(menu.left, 6);
        expect(width - fresh.right, 6);
        expect(pill.left - menu.right, closeTo(2, 0.01));
        expect(menu.center.dy, closeTo(pill.center.dy, 0.1));
        expect(fresh.center.dy, closeTo(pill.center.dy, 0.1));
        expect(tester.getRect(find.byType(ModelChip)).center.dy, closeTo(pill.center.dy, 0.1));
        expect(status.top, greaterThanOrEqualTo(pill.top));
        expect(status.bottom, lessThanOrEqualTo(pill.bottom));
        // At the largest text setting on the narrowest phone the 23pt title
        // leaves the subline cut; every box still holds.
        if (!(width == 360 && scale == 2)) {
          expect(_paragraph(tester, '连接已断开').didExceedMaxLines, isFalse);
        }
        // No automation task: no clock.
        expect(find.byKey(const ValueKey('chat-schedule')), findsNothing);
        final title = tester.getRect(find.text('修复登录重复提交'));
        expect(title.left - pill.left, moreOrLessEquals(3, epsilon: 0.5));
        expect(title.right, lessThanOrEqualTo(pill.right + 0.1));
        expect(fresh.left - tester.getRect(find.byType(ModelChip)).right, closeTo(2, 0.01));
        if (scale == 1) expect(bar.height, 56);
        final live = find.byWidgetPredicate((w) => w is Semantics && w.properties.liveRegion == true);
        expect(tester.getSemantics(live).getSemanticsData().label, '连接已断开');
        expect(tester.getSemantics(live).getSemanticsData().flagsCollection.isLiveRegion, isTrue);
        await tester.pump(const Duration(seconds: 2));
        expect(tester.getSemantics(live).getSemanticsData().label, '连接已断开');
        semantics.dispose();
      });
    }
  }

  group('crowded', () {
    const long = '修复登录页重复提交并补上连点测试';
    for (final width in [360.0, 390.0]) {
      for (final scale in [1.0, 1.3, 1.5, 2.0]) {
        for (final agents in [false, true]) {
          for (final title in ['修复登录重复提交', long]) {
            final name =
                '$width × $scale${agents ? ', agents' : ''}'
                '${title == long ? ', long title' : ''}';
            testWidgets('gives way without overflow: $name', (tester) async {
              await _pump(tester, width: width, scale: scale, title: title, status: '本机', agents: agents);
              expect(tester.takeException(), isNull);
              final pill = _rect(tester, 'chat-title-pill');
              final menu = _rect(tester, 'chat-menu');
              final fresh = _rect(tester, 'chat-new-chat');
              final chip = tester.getRect(find.byType(ModelChip));

              // The mirror and the tightened phone gaps hold at every size.
              expect(menu.size, const Size.square(44));
              expect(fresh.size, menu.size);
              expect(menu.left, 6);
              expect(width - fresh.right, 6);
              expect(pill.left - menu.right, closeTo(2, 0.01));
              expect(fresh.left - chip.right, closeTo(2, 0.01));
              final next = agents
                  ? tester.getRect(
                      find.descendant(of: find.byType(HeaderAgentsKey), matching: find.byType(GlassSurface)).first,
                    )
                  : chip;
              if (agents) expect(chip.left - next.right, closeTo(8, 0.01));
              expect(next.left - pill.right, greaterThanOrEqualTo(8 - 0.01));
              for (final piece in [menu, fresh, chip, next]) {
                expect(piece.center.dy, closeTo(pill.center.dy, 0.1));
              }

              // The host stays whole, the title is cut to its box with an
              // ellipsis instead of pushing anything out, and the model's
              // name stays readable (only the depth goes when it is tight).
              if (!(width == 360 && scale == 2 && agents)) {
                expect(_paragraph(tester, '本机').didExceedMaxLines, isFalse);
              }
              final titleText = _paragraph(tester, title);
              expect(titleText.size.width, lessThanOrEqualTo(pill.width + 0.1));
              if (scale == 1) expect(titleText.size.width, greaterThanOrEqualTo(23 * 4 - 1));
              final words = _chipWords(tester);
              expect(words, isNotNull);
              expect(words!.didExceedMaxLines, isFalse);
              if (scale == 1 && width == 390 && !agents) {
                expect(words.text.toPlainText(), 'V4 Pro');
              }
            });
          }
        }
      }
    }

    testWidgets('a short title leaves the chip whole, depth included', (tester) async {
      await _pump(tester, width: 360, scale: 1, title: '新对话', status: '本机');
      final words = _chipWords(tester)!;
      expect(words.text.toPlainText(), 'V4 Pro · 高');
      expect(words.didExceedMaxLines, isFalse);
      expect(_paragraph(tester, '新对话').didExceedMaxLines, isFalse);
    });

    testWidgets('the depth is still read out when it is not shown', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(tester, width: 360, scale: 1, title: long, status: '本机');
      expect(find.text('V4 Pro · 高'), findsNothing);
      expect(find.text('V4 Pro'), findsOneWidget);
      expect(
        tester.getSemantics(find.bySemanticsLabel('模型：V4 Pro，思考深度高')),
        isSemantics(isButton: true, hasTapAction: true),
      );
      semantics.dispose();
    });
  });
}
