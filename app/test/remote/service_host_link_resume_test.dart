// A service line (HTTPS / relay) reports "connected" even when the socket
// died while the app was in the background. Coming back to the app probes the
// live carrier once instead of trusting the stale state, and a dead one
// reconnects right away instead of waiting for the mux's backoff.

import 'dart:async';

import 'package:dsh_app/remote/link_status.dart';
import 'package:dsh_app/remote/network_watch.dart';
import 'package:dsh_app/remote/relay/relay_backend.dart';
import 'package:dsh_app/remote/service/service_host_link.dart';
import 'package:dsh_app/remote/ssh/ssh_host_config.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_relay.dart';
import 'support/fake_ssh.dart';

class _Link implements DshMuxLink {
  _Link(this.clientId);

  final String clientId;
  DshMuxFrameHandler? _onFrame;

  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) {
    _onFrame = onFrame;
  }

  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) {
    if (endpoint != r'$events') return;
    scheduleMicrotask(() {
      _onFrame?.call({
        'type': 'item',
        'streamId': streamId,
        'value': {
          'type': 'ready',
          'clientId': clientId,
          'host': {'home': '/h'},
        },
      });
    });
  }

  @override
  void sendItem(String streamId, Object? value) {}

  @override
  void endUplink(String streamId) {}

  @override
  void cancel(String streamId) {}

  @override
  Future<void> close(int code, String reason) async {}
}

class _Carrier extends DshCarrier {
  int opens = 0;

  /// The next [openLink] fails (the connection attempt after a dead probe).
  bool failNextOpens = false;

  @override
  String get kind => 'resume-probe-test';

  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    throw const DshTransportException('offline');
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async {
    opens++;
    if (failNextOpens) throw const DshTransportException('offline');
    return _Link('resume-$opens');
  }

  @override
  Future<void> close() async {}
}

class _ForcedRelay extends FakeRelayBackend implements RelayForcedBackend {
  _ForcedRelay() : super(user: sampleRelayUser);

  final carriers = <_Carrier>[];
  final clients = <DshClient>[];

  @override
  Future<DshClient> connectHostRelayOnly(RelayHost host, {RelayStateCallback? onState}) async {
    final carrier = _Carrier();
    final client = DshClient.withCarrier(carrier);
    carriers.add(carrier);
    clients.add(client);
    await client.mux.ready(timeout: const Duration(seconds: 2));
    return client;
  }

  @override
  Future<Duration> probeHostRelayOnly(RelayHost host, {Duration timeout = const Duration(seconds: 12)}) async {
    throw UnimplementedError();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _ForcedRelay relay;
  late StreamController<NetworkKick> kicks;
  late ServiceHostLink link;

  Future<ServiceHostLink> connected({required Future<bool> Function(DshClient) probe}) async {
    final line = ServiceHostLink(
      config: sampleSsh.copyWith(serviceUrl: 'https://svc.example', relayHostId: () => 'mac'),
      loadSecrets: () async => const SshSecrets(),
      saveCookie: (_) async {},
      relayBackend: relay,
      kicks: kicks.stream,
      probe: probe,
    );
    await line.open();
    expect(line.status.phase, HostLinkPhase.connected);
    return line;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    relay = _ForcedRelay();
    kicks = StreamController<NetworkKick>.broadcast();
    addTearDown(kicks.close);
    addTearDown(() async {
      for (final client in relay.clients) {
        await client.close();
      }
    });
  });

  test('resume probes a connected service line once and keeps a healthy link', () async {
    var probes = 0;
    link = await connected(
      probe: (client) async {
        probes++;
        return true;
      },
    );
    addTearDown(link.close);

    kicks.add(NetworkKick.resumed);
    await pumpEventQueue();

    expect(probes, 1);
    expect(relay.carriers.single.opens, 1);
    expect(link.status.phase, HostLinkPhase.connected);
  });

  test('a dead service line reconnects right after the failed resume probe', () async {
    link = await connected(probe: (client) async => false);
    addTearDown(link.close);

    kicks.add(NetworkKick.resumed);
    await pumpEventQueue();

    // The initial connection plus the reconnect the failed probe triggered.
    expect(relay.carriers.single.opens, 2);
    expect(link.status.phase, HostLinkPhase.connected);
  });

  test('a resume while reconnecting skips the mux backoff', () async {
    link = await connected(probe: (client) async => false);
    addTearDown(link.close);
    relay.carriers.single.failNextOpens = true;

    kicks.add(NetworkKick.resumed);
    await pumpEventQueue();
    final afterProbe = relay.carriers.single.opens;
    expect(afterProbe, 2);
    expect(link.status.phase, HostLinkPhase.reconnecting);

    kicks.add(NetworkKick.resumed);
    await pumpEventQueue();
    expect(relay.carriers.single.opens, afterProbe + 1);
  });

  test('a second resume while the probe is in flight does not probe again', () async {
    final gate = Completer<bool>();
    var probes = 0;
    link = await connected(
      probe: (client) {
        probes++;
        return gate.future;
      },
    );
    addTearDown(link.close);

    kicks.add(NetworkKick.resumed);
    await pumpEventQueue();
    kicks.add(NetworkKick.resumed);
    await pumpEventQueue();
    expect(probes, 1);

    gate.complete(true);
    await pumpEventQueue();
    expect(relay.carriers.single.opens, 1);
  });
}
