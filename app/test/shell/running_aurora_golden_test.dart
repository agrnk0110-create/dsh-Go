// 「双彗星巡边」的定格：轻量档默认 20 Hz 步进，1.4 s 时粉弧在右上、蓝弧在左下，
// 两条尾巴都渐隐，底环只留一圈淡白。
//
//   flutter test --update-goldens test/shell/running_aurora_golden_test.dart

import 'package:dsh_app/performance/performance_state.dart';
import 'package:dsh_app/state/agent_backend_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/ui/shell/running_aurora.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show FakeChatController, testTheme, usePhoneView;

const String _session = 's1';

class _Current extends CurrentSessionController {
  _Current(this.id);

  final String? id;

  @override
  String? build() => id;
}

void main() {
  testWidgets('aurora at 1.4 s, light tier, phone view', (tester) async {
    usePhoneView(tester);
    final chat = FakeChatController(_session, const ChatState(running: true));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          activeAgentBackendProvider.overrideWithValue(null),
          currentSessionProvider.overrideWith(() => _Current(_session)),
          chatProvider.overrideWith2((id) => chat),
          performanceDefaultsProvider.overrideWithValue(
            const PerformanceDefaults(
              lightweight: true,
              blur: false,
              reduceMotion: true,
              fluidMotion: false,
              petEnabled: false,
              autoStartLocal: false,
              recommendRemote: false,
            ),
          ),
        ],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: testTheme(Brightness.light),
          home: const RepaintBoundary(
            key: ValueKey('shot'),
            child: Scaffold(
              backgroundColor: Color(0xFFEEF2FB),
              body: Stack(children: [Positioned.fill(child: RunningAurora())]),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1400));
    await expectLater(find.byKey(const ValueKey('shot')), matchesGoldenFile('goldens/running_aurora_light_1_4s.png'));
  });
}
