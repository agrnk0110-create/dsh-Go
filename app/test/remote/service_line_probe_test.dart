// The network-details sheet's one-tap probe shares one active DSH Remote
// connection. A relay probe that is refused because that connection is busy
// must show 正在使用, not a false 连不上 result.

import 'dart:convert';

import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/remote/relay/dsh_remote_backend.dart';
import 'package:dsh_app/remote/relay/relay_backend.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/ui/remote/network_details_sheet.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart' as remote;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support/fake_relay.dart';
import 'support/fake_ssh.dart';

class _BusyRelay extends FakeRelayBackend implements RelayForcedBackend {
  _BusyRelay() : super(user: sampleRelayUser);

  @override
  Future<DshClient> connectHostRelayOnly(RelayHost host, {RelayStateCallback? onState}) => throw UnimplementedError();

  @override
  Future<Duration> probeHostRelayOnly(RelayHost host, {Duration timeout = const Duration(seconds: 12)}) async {
    throw DshRemoteRelayBackend.describe(
      const remote.RemoteFailure('CONNECTION_IN_USE', 'A remote connection is already active.', retryable: false),
      host.name,
    );
  }
}

class _SignedInAccount extends RelayAccountController {
  @override
  Future<RelayAccountState> build() async => RelayAccountState(
    available: true,
    server: 'https://relay.example',
    user: sampleRelayUser,
    hosts: sampleRelayHosts,
  );
}

void main() {
  testWidgets('a busy relay probe reports 正在使用 instead of 连不上', (tester) async {
    final service = sampleSsh.copyWith(serviceUrl: 'https://svc.example', relayHostId: () => 'mac');
    SharedPreferences.setMockInitialValues({
      HostsController.prefsKey: jsonEncode([service.toJson()]),
    });
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: const Scaffold(body: RemoteNetworkDetailsSheet(host: HostRef.ssh('ssh-test'))),
        brightness: Brightness.light,
        overrides: [
          secretStoreProvider.overrideWithValue(MemorySecretStore()),
          networkKicksProvider.overrideWithValue(const Stream.empty()),
          relayBackendProvider.overrideWithValue(_BusyRelay()),
          relayAccountProvider.overrideWith(_SignedInAccount.new),
          hostLinkProvider.overrideWith((ref, host) => null),
          localRuntimeProvider.overrideWith(
            () => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus)),
          ),
        ],
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final container = ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
    await container.read(hostsProvider.notifier).ready;
    await tester.pump();

    expect(find.text('线路'), findsOneWidget);
    final probeButton = find.byKey(const ValueKey('network-route-probe'));
    await tester.ensureVisible(probeButton);
    await tester.tap(probeButton);
    await tester.pump();
    await tester.pump();

    expect(find.text('正在使用'), findsOneWidget);
    expect(find.text('连不上'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('connection-in-use survives the backend error adapter', () {
    final error = DshRemoteRelayBackend.describe(
      const remote.RemoteFailure('CONNECTION_IN_USE', 'A remote connection is already active.', retryable: false),
    );
    expect(error, isA<HostLinkError>());
    expect(error.diagnosticCode, HostLinkDiagnosticCode.remoteConnectionInUse);
  });
}
