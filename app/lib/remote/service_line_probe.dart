// One-tap reachability probe for a service-line host's transports. It only
// reads latency: nothing here switches the connection currently in use.

import 'dart:async';
import 'dart:io';

import 'package:dsh_remote/dsh_remote.dart' show RemoteConnectException;
import 'package:flutter/foundation.dart' show debugPrint;

import '../state/hosts_state.dart' show RelayAccountState, SshHostConfig;
import '../state/service_line_route.dart';
import 'link_status.dart';
import 'relay/relay_backend.dart';

class ServiceLineProbeResult {
  const ServiceLineProbeResult(this.ok, this.text, {this.milliseconds});

  final bool ok;
  final String text;

  /// First-byte latency when [ok]: the number shown next to the route.
  final int? milliseconds;
}

/// The trimmed, trailing-slash-free entry for a service line, or null when the
/// host has no usable http(s) address there.
Uri? parseServiceLineUri(String? raw) {
  final text = raw?.trim();
  if (text == null || text.isEmpty) return null;
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  return Uri(scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null, path: path);
}

/// The routes this host has an address for, in the order the route list shows
/// them. The relay only needs its host id; whether the account can reach it is
/// a live state, not a configuration.
List<ServiceLineRouteMode> configuredServiceLineRoutes(SshHostConfig host) => [
  for (final mode in ServiceLineRouteMode.values)
    if (mode != ServiceLineRouteMode.auto && serviceLineRouteConfigured(host, mode)) mode,
];

bool serviceLineRouteConfigured(SshHostConfig host, ServiceLineRouteMode mode) => switch (mode) {
  ServiceLineRouteMode.auto => true,
  ServiceLineRouteMode.lan => parseServiceLineUri(host.serviceLanUrl) != null,
  ServiceLineRouteMode.ipv6 => parseServiceLineUri(host.serviceIpv6Url) != null,
  ServiceLineRouteMode.https => parseServiceLineUri(host.serviceUrl) != null,
  ServiceLineRouteMode.zeroNews => parseServiceLineUri(host.serviceZeroNewsUrl) != null,
  ServiceLineRouteMode.relay => (host.relayHostId?.trim() ?? '').isNotEmpty,
};

Future<ServiceLineProbeResult> probeServiceLineUri(Uri? uri, {String? hostHeader}) async {
  if (uri == null) return const ServiceLineProbeResult(false, '未配置');
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 2)
    ..idleTimeout = const Duration(seconds: 2);
  final watch = Stopwatch()..start();
  try {
    final request = await client.getUrl(uri).timeout(const Duration(seconds: 3));
    if (hostHeader != null && hostHeader.isNotEmpty) {
      request.headers.set(HttpHeaders.hostHeader, hostHeader);
    }
    final response = await request.close().timeout(const Duration(seconds: 3));
    await response.drain<void>();
    watch.stop();
    if (response.statusCode == 403) return const ServiceLineProbeResult(false, '入口被拒 403');
    if (response.statusCode >= 500) {
      return ServiceLineProbeResult(false, '服务异常 ${response.statusCode}');
    }
    return ServiceLineProbeResult(true, '${watch.elapsedMilliseconds} ms', milliseconds: watch.elapsedMilliseconds);
  } on TimeoutException {
    return const ServiceLineProbeResult(false, '超时');
  } on SocketException {
    return const ServiceLineProbeResult(false, '连不上');
  } on HttpException {
    return const ServiceLineProbeResult(false, '连不上');
  } catch (e) {
    debugPrint('service-line probe $uri failed: $e');
    return const ServiceLineProbeResult(false, '连不上');
  } finally {
    client.close(force: true);
  }
}

Future<ServiceLineProbeResult> probeServiceLineRelay(
  SshHostConfig host, {
  required RelayAccountState? account,
  required RelayBackend backend,
}) async {
  final id = host.relayHostId?.trim() ?? '';
  if (id.isEmpty) return const ServiceLineProbeResult(false, '未关联');
  if (account == null || !account.signedIn) return const ServiceLineProbeResult(false, '未登录 DSH Remote');
  final relayHost = account.hostById(id);
  if (relayHost == null) return const ServiceLineProbeResult(false, '账号里没有这台电脑');
  if (!relayHost.online) return const ServiceLineProbeResult(false, '电脑不在线');
  if (backend is! RelayForcedBackend) return const ServiceLineProbeResult(false, '不可用');
  final forced = backend as RelayForcedBackend;
  try {
    final elapsed = await forced.probeHostRelayOnly(relayHost, timeout: const Duration(seconds: 12));
    return ServiceLineProbeResult(true, '${elapsed.inMilliseconds} ms', milliseconds: elapsed.inMilliseconds);
  } on TimeoutException {
    return const ServiceLineProbeResult(false, '超时');
  } catch (e) {
    // The backend adapter maps RemoteConnectException through HostLinkError.
    // Keep both the typed diagnostic and the direct dsh_remote error useful to
    // callers such as tests.
    if (e is HostLinkError && e.diagnosticCode == HostLinkDiagnosticCode.remoteConnectionInUse ||
        e is RemoteConnectException && e.code == 'CONNECTION_IN_USE') {
      return const ServiceLineProbeResult(true, '正在使用');
    }
    debugPrint('service-line relay probe failed: $e');
    return const ServiceLineProbeResult(false, '连不上');
  }
}

/// Probes all five routes at once. The relay shares the active connection, so
/// that one may answer 正在使用 instead of a latency.
Future<Map<ServiceLineRouteMode, ServiceLineProbeResult>> probeServiceLineRoutes(
  SshHostConfig host, {
  required RelayAccountState? account,
  required RelayBackend backend,
}) async {
  final publicUri = parseServiceLineUri(host.serviceUrl);
  final authority = publicUri?.authority ?? '';
  final results = await Future.wait([
    probeServiceLineUri(parseServiceLineUri(host.serviceLanUrl), hostHeader: authority),
    probeServiceLineUri(parseServiceLineUri(host.serviceIpv6Url), hostHeader: authority),
    probeServiceLineUri(publicUri),
    probeServiceLineUri(parseServiceLineUri(host.serviceZeroNewsUrl)),
    probeServiceLineRelay(host, account: account, backend: backend),
  ]);
  return {
    ServiceLineRouteMode.lan: results[0],
    ServiceLineRouteMode.ipv6: results[1],
    ServiceLineRouteMode.https: results[2],
    ServiceLineRouteMode.zeroNews: results[3],
    ServiceLineRouteMode.relay: results[4],
  };
}
