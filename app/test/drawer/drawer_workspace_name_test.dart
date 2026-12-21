// 全部对话 shows the workspace beside each title; a selected workspace does not.
//
//   flutter test test/drawer/drawer_workspace_name_test.dart

import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/session_attention_state.dart';
import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/common/capsule_chip.dart';
import 'package:dsh_app/ui/shell/drawer/session_tile.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import '../workspace/support.dart';
import 'support.dart';

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 450));
  await tester.pump(const Duration(milliseconds: 450));
}

Finder _tile(String title) => find.widgetWithText(SessionTile, title);
Finder _name(String title) => find.descendant(of: _tile(title), matching: find.byKey(const ValueKey('workspace-name')));

Future<(ProviderContainer, String)> _start(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final host = DrawerHost();
  final midnight = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);
  host.seedSession('s1', '修复登录按钮', midnight.add(const Duration(seconds: 3)), running: true);
  host.seedSession('s2', '深色模式', midnight.add(const Duration(seconds: 2)));
  host.seedSession('s3', 'proot 入门', midnight.add(const Duration(seconds: 1)));
  final dshgo = host.seedWorkspace('/root/dshgo', title: 'DSHgo', sessionIds: ['s1'])['workspaceId']! as String;
  host.seedWorkspace('/root/beth', title: 'BethL2AI', sessionIds: ['s2']);
  usePhoneSurface(tester);
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      home: HomeShell(chatBuilder: (_) => const SizedBox.expand(), initiallyOpen: true),
      overrides: [
        ...workspaceOverrides(host, prefs: const WorkspacePrefs(loaded: true), current: 's2'),
        pendingInteractionsProvider.overrideWith(() => FixedPending(const {'s3': PendingKind.approval})),
      ],
    ),
  );
  await _settle(tester);
  final container = ProviderScope.containerOf(tester.element(find.byType(HomeShell)));
  final client = container.read(activeConnectionProvider).value!.client;
  addTearDown(client.close);
  return (container, dshgo);
}

void main() {
  testWidgets('全部对话 labels each dated and filtered row with its workspace', (tester) async {
    final (container, dshgo) = await _start(tester);

    expect(find.descendant(of: _tile('修复登录按钮'), matching: find.text('DSHgo')), findsOneWidget);
    expect(find.descendant(of: _tile('深色模式'), matching: find.text('BethL2AI')), findsOneWidget);
    expect(_name('proot 入门'), findsNothing);
    expect(find.byKey(const ValueKey('workspace-name')), findsNWidgets(2));

    await tester.tap(find.widgetWithText(CapsuleChoiceChip, '运行中'));
    await _settle(tester);
    expect(_tile('深色模式'), findsNothing);
    expect(find.descendant(of: _tile('修复登录按钮'), matching: find.text('DSHgo')), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-name')), findsOneWidget);

    await container.read(workspacePrefsProvider.notifier).select(dshgo);
    await _settle(tester);
    expect(_tile('修复登录按钮'), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-name')), findsNothing);

    await container.read(workspacePrefsProvider.notifier).select(null);
    await _settle(tester);
    expect(find.descendant(of: _tile('修复登录按钮'), matching: find.text('DSHgo')), findsOneWidget);
  });

  testWidgets('the workspace name is read after the title', (tester) async {
    await _start(tester);
    final semantics = tester.ensureSemantics();
    await tester.pump();
    expect(tester.getSemantics(_tile('修复登录按钮')).getSemanticsData().label, contains('DSHgo'));
    semantics.dispose();
  });
}
