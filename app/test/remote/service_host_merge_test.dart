// One computer can have a service-line record and a DSH Remote record. The
// hostId synced by the desktop links them, and the Host-local preferences move
// from the relay record to the merged service-line record.

import 'dart:convert';

import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/remote/service/service_host_link.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/service_line_route.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_relay.dart';
import 'support/fake_ssh.dart';

class _NoLocal extends LocalConnectionController {
  @override
  Future<HostConnection?> build() async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MemorySecretStore secrets;

  ProviderContainer container({FakeRelayBackend? relay}) {
    final c = ProviderContainer(
      overrides: [
        secretStoreProvider.overrideWithValue(secrets),
        localConnectionProvider.overrideWith(_NoLocal.new),
        networkKicksProvider.overrideWithValue(const Stream.empty()),
        relayBackendProvider.overrideWithValue(relay ?? FakeRelayBackend()),
      ],
    );
    addTearDown(c.dispose);
    return c;
  }

  Future<void> loaded(ProviderContainer c) async {
    await c.read(hostsProvider.notifier).ready;
    await Future<void>.delayed(Duration.zero);
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    secrets = MemorySecretStore();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dsh/runtime'),
      (_) async => null,
    );
  });

  group('serviceLineRouteOrder', () {
    test('manual modes try exactly the chosen route', () {
      for (final mode in ServiceLineRouteMode.values.where((m) => m != ServiceLineRouteMode.auto)) {
        expect(
          serviceLineRouteOrder(
            mode: mode,
            local: true,
            hasLan: true,
            hasIpv6: true,
            hasZeroNews: true,
            relayAvailable: true,
          ),
          [mode],
        );
      }
    });

    test('auto on Wi-Fi tries LAN, DSH Remote relay, IPv6, HTTPS, ZeroNews', () {
      expect(
        serviceLineRouteOrder(
          mode: ServiceLineRouteMode.auto,
          local: true,
          hasLan: true,
          hasIpv6: true,
          hasZeroNews: true,
          relayAvailable: true,
        ),
        [
          ServiceLineRouteMode.lan,
          ServiceLineRouteMode.relay,
          ServiceLineRouteMode.ipv6,
          ServiceLineRouteMode.https,
          ServiceLineRouteMode.zeroNews,
        ],
      );
    });

    test('auto without LAN or a signed-in DSH Remote host skips those candidates', () {
      expect(
        serviceLineRouteOrder(
          mode: ServiceLineRouteMode.auto,
          local: true,
          hasLan: true,
          hasIpv6: true,
          hasZeroNews: false,
          relayAvailable: false,
        ),
        [ServiceLineRouteMode.lan, ServiceLineRouteMode.ipv6, ServiceLineRouteMode.https],
      );
      expect(
        serviceLineRouteOrder(
          mode: ServiceLineRouteMode.auto,
          local: true,
          hasLan: false,
          hasIpv6: false,
          hasZeroNews: true,
          relayAvailable: true,
        ),
        [ServiceLineRouteMode.relay, ServiceLineRouteMode.https, ServiceLineRouteMode.zeroNews],
      );
    });
  });

  group('service-line / DSH Remote host merge', () {
    test('a synced hostId links the records and survives a later partial sync', () async {
      final c = container();
      await loaded(c);
      final hosts = c.read(hostsProvider.notifier);
      await hosts.saveSsh(sampleSsh.copyWith(serviceUrl: 'https://svc.example'));
      await hosts.applyServiceLineSync(sampleSsh.id, const ServiceLineSync(hostId: 'mac'));

      final merged = c.read(hostsProvider).ssh.single;
      expect(merged.relayHostId, 'mac');
      expect(serviceRelayHostId(merged), 'mac');
      expect(linkedRelayHostIds([merged]), {'mac'});
      expect(linkedServiceHost([merged], 'mac')?.id, sampleSsh.id);

      await hosts.applyServiceLineSync(sampleSsh.id, const ServiceLineSync(url: 'https://new.example'));
      expect(c.read(hostsProvider).ssh.single.relayHostId, 'mac');
      expect(c.read(hostsProvider).ssh.single.serviceUrl, 'https://new.example');
    });

    test('unlink only drops the DSH Remote id', () async {
      final c = container();
      await loaded(c);
      final hosts = c.read(hostsProvider.notifier);
      await hosts.saveSsh(sampleSsh.copyWith(serviceUrl: 'https://svc.example'));
      await hosts.applyServiceLineSync(sampleSsh.id, const ServiceLineSync(hostId: 'mac'));

      expect(await hosts.unlinkRelayHost(sampleSsh.id), isTrue);
      final host = c.read(hostsProvider).ssh.single;
      expect(host.relayHostId, isNull);
      expect(host.serviceUrl, 'https://svc.example');
    });

    test('running on the relay record adopts the merged record without clearing the session', () async {
      final c = container();
      await loaded(c);
      final hosts = c.read(hostsProvider.notifier);
      await hosts.saveSsh(sampleSsh.copyWith(serviceUrl: 'https://svc.example'));
      c.read(activeHostProvider.notifier).select(const HostRef.relay('mac', name: 'AL.local'));
      c.read(currentSessionProvider.notifier).select('s2');
      await Future<void>.delayed(Duration.zero);

      await hosts.applyServiceLineSync(sampleSsh.id, const ServiceLineSync(hostId: 'mac'));
      expect(c.read(activeHostProvider), HostRef.ssh(sampleSsh.id));
      expect(c.read(currentSessionProvider), 's2');

      final prefs = await SharedPreferences.getInstance();
      final selection = jsonDecode(prefs.getString('last_session_selection')!) as Map<String, dynamic>;
      expect(selection['host'], 'ssh:${sampleSsh.id}');
      expect(selection['sessionId'], 's2');
    });

    test('restoring a saved relay host migrates to an already-linked service-line record', () async {
      final merged = sampleSsh.copyWith(serviceUrl: 'https://svc.example', relayHostId: () => 'mac');
      SharedPreferences.setMockInitialValues({
        HostsController.prefsKey: jsonEncode([merged.toJson()]),
        ActiveHostController.prefsKey: const HostRef.relay('mac', name: 'AL.local').encode(),
        'last_session_selection': jsonEncode({'host': 'relay:mac', 'sessionId': 's1'}),
        'workspaces.relay.mac': '["w1"]',
      });
      final c = container();
      c.read(activeHostProvider);
      await c.read(activeHostProvider.notifier).ready;

      expect(c.read(activeHostProvider), HostRef.ssh(sampleSsh.id));
      final prefs = await SharedPreferences.getInstance();
      final selection = jsonDecode(prefs.getString('last_session_selection')!) as Map<String, dynamic>;
      expect(selection['host'], 'ssh:${sampleSsh.id}');
      expect(prefs.getString('workspaces.ssh.${sampleSsh.id}'), '["w1"]');
      expect(prefs.containsKey('workspaces.relay.mac'), isFalse);
    });
  });
}
