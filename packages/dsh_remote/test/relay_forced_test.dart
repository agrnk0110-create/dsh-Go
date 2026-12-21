// The service-line relay candidate must use only the Relay data plane even
// when WebRTC direct transport is available. The Server allows one connection
// per client device, so a timing probe refuses to replace a live connection.
import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:dsh_remote/dsh_remote.dart';
import 'package:test/test.dart';

import 'support/fake_remote.dart';
import 'support/fake_rtc.dart';

void main() {
  late FakeRemoteServer server;
  late FakeRemoteHost host;
  late FakeRtcNetwork network;
  late RemoteAccount account;

  setUp(() async {
    server = await FakeRemoteServer.start();
    server.webrtc = true;
    server.relayAttach = true;
    network = FakeRtcNetwork();
    host = await FakeRemoteHost.start(server, name: 'Mac 的 DSH')
      ..webrtc = true
      ..rtcNetwork = network;
    await host.goOffline();
    await host.goOnline();
    account = RemoteAccount(secrets: MemorySecretStore(), serverUrl: server.url, peerConnector: network.connector);
    await account.loginWithPassword(FakeRemoteServer.account, FakeRemoteServer.password);
  });

  tearDown(() async {
    expect(server.protocolErrors, isEmpty);
    await account.close();
    await host.close();
    await server.close();
  });

  test('relayOnly stays on the Relay data plane and skips WebRTC', () async {
    final client = await account.connectHost(
      (await account.listHosts()).single,
      relayOnly: true,
      timeout: const Duration(seconds: 8),
    );
    addTearDown(client.close);

    expect(client.remoteCarrier!.state!.transport, 'relay');
    expect(network.clients, isEmpty);
    expect(client.mux.state, DshConnectionState.connected);
  });

  test('probeHostRelayOnly opens a Relay session and closes it again', () async {
    final target = (await account.listHosts()).single;
    final before = host.connections.length;

    final elapsed = await account.probeHostRelayOnly(target, timeout: const Duration(seconds: 8));
    expect(elapsed, greaterThanOrEqualTo(Duration.zero));
    expect(account.activeClient, isNull);
    expect(network.clients, isEmpty);

    await _eventually(() => host.connections.length == before);
  });

  test('probeHostRelayOnly refuses while a connection is active', () async {
    final target = (await account.listHosts()).single;
    final live = await account.connectHost(target, timeout: const Duration(seconds: 8));
    final active = account.activeClient;
    final connectionsBefore = host.connections.length;

    await expectLater(
      account.probeHostRelayOnly(target, timeout: const Duration(seconds: 8)),
      throwsA(isA<RemoteConnectException>().having((e) => e.code, 'code', 'CONNECTION_IN_USE')),
    );
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(account.activeClient, same(active));
    expect(active, same(live));
    expect(live.mux.state, DshConnectionState.connected);
    expect(host.connections.length, connectionsBefore);
  });
}

Future<void> _eventually(bool Function() predicate) async {
  final deadline = DateTime.now().add(const Duration(seconds: 2));
  while (!predicate() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(predicate(), isTrue);
}
