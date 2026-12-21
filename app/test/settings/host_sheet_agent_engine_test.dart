// The 「切换主机」 sheet's Agent engine group is opt-in: its switch lives in
// 设置 › 界面 and persists the choice.

import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/plugins_state.dart';
import 'package:dsh_app/state/read_list_identity.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/settings/interface_page.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engine_settings/support.dart' as engine;

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });

  testWidgets('the interface switch persists the Agent engine choice', (tester) async {
    final client = DshClient.withCarrier(engine.FakeSettingsHost());
    await engine.pumpPage(
      tester,
      const InterfacePage(),
      overrides: [
        activeConnectionProvider.overrideWithValue(AsyncData(engine.fakeConnection(client))),
        localSafeModeProvider.overrideWithValue(false),
        readListIdentityProvider.overrideWithValue(null),
      ],
      height: 1500,
    );
    final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    expect(container.read(settingsProvider).loaded, isTrue);
    expect(container.read(settingsProvider).hostSheetAgentEngine, isFalse);

    final sw = find.byKey(const ValueKey('host-sheet-agent-engine'));
    await tester.scrollUntilVisible(sw, 200);
    await tester.pump();
    await tester.tap(sw);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(container.read(settingsProvider).hostSheetAgentEngine, isTrue);
    expect((await SharedPreferences.getInstance()).getBool('host_sheet_agent_engine'), isTrue);
  });
}
