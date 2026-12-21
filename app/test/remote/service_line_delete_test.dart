// Deleting a service-line host from the Remote screen: the trash button is
// only on service-line rows, and the confirmation removes this phone's host
// record and service cookie without touching SSH hosts.

import 'dart:convert';

import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/remote_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support/fake_relay.dart';
import 'support/fake_ssh.dart';

final _service = SshHostConfig.fromJson({
  ...sampleSsh.toJson(),
  'id': 'ssh-zero',
  'name': 'Mac 的 DSH',
  'host': '249bbfd8bdef4ad6a4d839f81d882640.hn.takin.cc',
  'serviceUrl': 'https://249bbfd8bdef4ad6a4d839f81d882640.hn.takin.cc',
})!;

const _ssh = SshHostConfig(id: 'ssh-lab', name: '实验室服务器', host: 'lab.example.com', user: 'root');

void main() {
  testWidgets('delete a service line after confirmation, keeping SSH hosts', (tester) async {
    SharedPreferences.setMockInitialValues({
      HostsController.prefsKey: jsonEncode([_service.toJson(), _ssh.toJson()]),
    });
    final secrets = MemorySecretStore({SshSecrets.serviceCookieKey(_service.id): '{"name":"session"}'});
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: const RemoteScreen(),
        brightness: Brightness.light,
        overrides: [
          secretStoreProvider.overrideWithValue(secrets),
          networkKicksProvider.overrideWithValue(const Stream.empty()),
          relayBackendProvider.overrideWithValue(FakeRelayBackend(user: sampleRelayUser)),
          hostLinkStatusProvider.overrideWith((ref, host) => Stream.value(HostLinkStatus.idle)),
          localRuntimeProvider.overrideWith(
            () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
          ),
        ],
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final c = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    expect(c.read(hostsProvider).ssh, hasLength(2));

    final delete = find.byTooltip('删除线路');
    await tester.scrollUntilVisible(delete, 300);
    await tester.pump();
    expect(delete, findsOneWidget);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.text('删除「Mac 的 DSH · ZeroNews」线路？'), findsOneWidget);

    // Cancelling leaves everything as it was.
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(c.read(hostsProvider).ssh, hasLength(2));

    await tester.tap(find.byTooltip('删除线路'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(c.read(hostsProvider).ssh.map((h) => h.id), [_ssh.id]);
    expect(secrets.values[SshSecrets.serviceCookieKey(_service.id)], isNull);
    expect(find.text('已删除 ZeroNews 线路'), findsOneWidget);
    expect(find.byTooltip('删除线路'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
