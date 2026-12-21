import 'package:dsh_app/state/workspaces_state.dart';
import 'package:dsh_app/ui/chat/chat_header.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/harness.dart';

class _FixedWorkspacePrefs extends WorkspacePrefsController {
  _FixedWorkspacePrefs(this.value);

  final WorkspacePrefs value;

  @override
  WorkspacePrefs build() => value;
}

const _alpha = Workspace(
  workspaceId: 'w1',
  path: '/Users/test/alpha',
  title: 'Alpha 项目',
  sessionIds: ['a'],
);

const _beta = Workspace(
  workspaceId: 'w2',
  path: '/Users/test/beta',
  title: 'Beta 设计',
  sessionIds: ['b'],
);

Future<void> _pump(
  WidgetTester tester, {
  required List<Workspace> workspaces,
  String? session = 'a',
  WorkspacePrefs prefs = const WorkspacePrefs(loaded: true),
}) async {
  usePhoneView(tester);
  mockClipboard(tester);
  final harness = ChatHarness(
    session: session,
    workspaces: WorkspacesState(status: WorkspacesStatus.ready, workspaces: workspaces),
  );
  await tester.pumpWidget(
    testApp(
      const ChatScreen(),
      overrides: [
        ...harness.overrides,
        workspacePrefsProvider.overrideWith(() => _FixedWorkspacePrefs(prefs)),
      ],
    ),
  );
  await pumpFrames(tester);
}

ChatHeader _header(WidgetTester tester) => tester.widget<ChatHeader>(find.byType(ChatHeader));

Finder _headerText(String text) =>
    find.descendant(of: find.byType(ChatHeader), matching: find.text(text));

void main() {
  testWidgets('several workspaces name this conversation workspace under the title', (tester) async {
    await _pump(tester, workspaces: const [_alpha, _beta]);
    expect(_header(tester).workspace, 'Alpha 项目');
    expect(_headerText('Alpha 项目'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a single workspace keeps the status line', (tester) async {
    await _pump(tester, workspaces: const [_alpha]);
    expect(_header(tester).workspace, isNull);
    expect(_headerText('Alpha 项目'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a session outside every workspace keeps the status line', (tester) async {
    await _pump(
      tester,
      workspaces: const [
        Workspace(workspaceId: 'w1', path: '/Users/test/alpha', title: 'Alpha 项目', sessionIds: ['b']),
        Workspace(workspaceId: 'w2', path: '/Users/test/beta', title: 'Beta 设计', sessionIds: ['c']),
      ],
    );
    expect(_header(tester).workspace, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a new chat shows the selected workspace among several', (tester) async {
    await _pump(
      tester,
      session: null,
      workspaces: const [_alpha, _beta],
      prefs: const WorkspacePrefs(loaded: true, selected: 'w2'),
    );
    expect(_header(tester).workspace, 'Beta 设计');
    expect(_headerText('Beta 设计'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
