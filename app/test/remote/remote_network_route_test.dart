import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dsh_remote/dsh_remote.dart';
import 'package:dsh_app/remote/relay/network_route.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Wi-Fi and Ethernet use LAN only', () {
    for (final type in [ConnectivityResult.wifi, ConnectivityResult.ethernet]) {
      expect(remoteNetworkRoute([type]), RemoteNetworkRoute.local);
      expect(transportsForRemoteRoute(remoteNetworkRoute([type])), [RemoteTransportMode.lan]);
    }
  });
  test('confirmed cellular uses relay only', () {
    expect(remoteNetworkRoute([ConnectivityResult.mobile, ConnectivityResult.vpn]), RemoteNetworkRoute.remote);
    expect(transportsForRemoteRoute(remoteNetworkRoute([ConnectivityResult.mobile])), [RemoteTransportMode.relay]);
  });
  test('unknown, offline and VPN hints keep all transports', () {
    for (final interfaces in <List<ConnectivityResult>>[
      [],
      [ConnectivityResult.none],
      [ConnectivityResult.vpn],
      [ConnectivityResult.other],
    ]) {
      expect(transportsForRemoteRoute(remoteNetworkRoute(interfaces)), RemoteTransportMode.values);
    }
  });
}
