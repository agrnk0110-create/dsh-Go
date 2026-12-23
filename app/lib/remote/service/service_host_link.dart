import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';

import '../../state/service_line_route.dart';
import '../link_status.dart';
import '../network_watch.dart';
import '../relay/relay_backend.dart';
import '../relay/network_route.dart';
import '../ssh/ssh_host_config.dart';

/// The order in which a service line tries its candidates.
///
/// LAN is only usable on the local network. The DSH Remote relay comes right
/// after it, then the old IPv6/HTTPS/ZeroNews fallbacks. An explicit mode
/// attempts only that mode.
List<ServiceLineRouteMode> serviceLineRouteOrder({
  required ServiceLineRouteMode mode,
  required bool local,
  required bool hasLan,
  required bool hasIpv6,
  required bool hasZeroNews,
  required bool relayAvailable,
}) {
  if (mode != ServiceLineRouteMode.auto) return [mode];
  return [
    if (local && hasLan) ServiceLineRouteMode.lan,
    if (relayAvailable) ServiceLineRouteMode.relay,
    if (hasIpv6) ServiceLineRouteMode.ipv6,
    ServiceLineRouteMode.https,
    if (hasZeroNews) ServiceLineRouteMode.zeroNews,
  ];
}

/// 服务商线路：不走 SSH / WebRTC，直接经 HTTPS 连到 DSH Web 的 HTTP API
/// （例如 ZeroNews 内网穿透隧道）。
///
/// 第一次用 `dsh web` 启动链接里的 token 登录，之后的 30 天会话 cookie
/// 存到 SecretStore。断线由 DshMux 的自动重连处理。
class ServiceHostLink implements HostLink {
  ServiceHostLink({
    required SshHostConfig config,
    required Future<SshSecrets> Function() loadSecrets,
    required Future<void> Function(String cookieJson) saveCookie,
    Future<void> Function(ServiceLineSync sync)? onServiceLineSync,
    RelayBackend? relayBackend,
    Stream<NetworkKick>? kicks,
    Future<bool> Function(DshClient client)? probe,
  }) : _config = config,
       _loadSecrets = loadSecrets,
       _saveCookie = saveCookie,
       _onServiceLineSync = onServiceLineSync,
       _relayBackend = relayBackend,
       _probe = probe {
    _kickSub = kicks?.listen(_onKick);
  }

  SshHostConfig _config;
  final Future<SshSecrets> Function() _loadSecrets;
  final Future<void> Function(String cookieJson) _saveCookie;
  final Future<void> Function(ServiceLineSync sync)? _onServiceLineSync;
  final RelayBackend? _relayBackend;
  final Future<bool> Function(DshClient client)? _probe;
  StreamSubscription<NetworkKick>? _kickSub;
  StreamSubscription<DshConnectionState>? _muxSub;
  final _statuses = StreamController<HostLinkStatus>.broadcast(sync: true);
  final _clients = StreamController<DshClient>.broadcast();
  HostLinkStatus _status = HostLinkStatus.idle;
  DshClient? _client;
  Future<DshClient>? _opening;
  bool _closed = false;
  String? _route;
  ServiceLineRouteMode? _connectedMode;
  Future<void>? _kickRun;
  Future<void>? _resumeProbe;

  SshHostConfig get config => _config;

  void updateConfig(SshHostConfig next) {
    // Callers only update us while connectionKey matches, so a new linked
    // DSH Remote host ID or label is safe to pick up without reconnecting.
    _config = next;
  }

  @override
  HostLinkStatus get status => _status;

  @override
  DshClient? get currentClient => _status.isConnected ? _client : null;

  @override
  Stream<HostLinkStatus> get statuses => _statuses.stream;

  @override
  Stream<DshClient> get clients => _clients.stream;

  void _emit(HostLinkStatus next) {
    if (_closed && next.phase != HostLinkPhase.idle) return;
    _status = next;
    _statuses.add(next);
  }

  @override
  Future<DshClient> open() {
    if (_closed) return Future.error(StateError('link closed'));
    final client = _client;
    if (client != null && _status.isConnected) return Future.value(client);
    return _opening ??= _connect().whenComplete(() => _opening = null);
  }

  Future<DshClient> _connect() async {
    _emit(const HostLinkStatus(HostLinkPhase.connecting, step: HostLinkStep.connect));
    final raw = _config.serviceUrl?.trim() ?? '';
    final parsed = Uri.tryParse(raw);
    if (parsed == null || parsed.host.isEmpty || (parsed.scheme != 'https' && parsed.scheme != 'http')) {
      final error = HostLinkError(HostLinkErrorKind.unreachable, '服务商线路地址无效', detail: raw, retryable: false);
      _emit(HostLinkStatus(HostLinkPhase.failed, error: error));
      throw error;
    }
    // DshConnection.resolve 会保留 baseUri.path；末尾带 / 会变出 //api。
    var uri = parsed;
    if (uri.path.endsWith('/')) uri = uri.replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''));

    SshSecrets secrets;
    try {
      secrets = await _loadSecrets();
    } catch (e) {
      final error = HostLinkError(HostLinkErrorKind.other, '读取线路凭据失败', detail: '$e', retryable: true);
      _emit(HostLinkStatus(HostLinkPhase.failed, error: error));
      throw error;
    }
    final DshCookie? cookie = _decodeCookie(secrets.serviceCookie);
    final String? token = secrets.attachToken?.trim();
    final lanUri = _parseLanUri(_config.serviceLanUrl);
    final ipv6Uri = _parseLanUri(_config.serviceIpv6Url);
    final zeroNewsUri = _parseLanUri(_config.serviceZeroNewsUrl);
    final relayId = _config.relayHostId?.trim() ?? '';
    final relayBackend = _relayBackend;
    final canRelay =
        relayId.isNotEmpty && relayBackend != null && relayBackend.available && relayBackend is RelayForcedBackend;
    final candidates = <ServiceLineRouteMode, Uri>{
      if (lanUri != null) ServiceLineRouteMode.lan: lanUri,
      if (ipv6Uri != null) ServiceLineRouteMode.ipv6: ipv6Uri,
      if (zeroNewsUri != null) ServiceLineRouteMode.zeroNews: zeroNewsUri,
      ServiceLineRouteMode.https: uri,
    };
    final mode = await readServiceLineRouteMode();
    final local = mode == ServiceLineRouteMode.auto && await resolveRemoteNetworkRoute() == RemoteNetworkRoute.local;
    // ZeroNews 是免费限流线路（单隧道 5 并发），不能因为握手快就压过局域网。
    final order = serviceLineRouteOrder(
      mode: mode,
      local: local,
      hasLan: candidates.containsKey(ServiceLineRouteMode.lan),
      hasIpv6: candidates.containsKey(ServiceLineRouteMode.ipv6),
      hasZeroNews: candidates.containsKey(ServiceLineRouteMode.zeroNews),
      relayAvailable: canRelay,
    );

    Object? lastError;
    for (final kind in order) {
      try {
        if (kind == ServiceLineRouteMode.relay) {
          // Connect through the logged-in DSH Remote account's relay only —
          // no LAN/P2P/TURN detour. A missing account/host or an offline host
          // throws and the next candidate takes over.
          return await _connectRelay();
        }
        final target = candidates[kind];
        if (target == null) continue;
        if (kind == ServiceLineRouteMode.https || kind == ServiceLineRouteMode.zeroNews) {
          final client = await _connectHttps(target, cookie: cookie, token: token);
          _connected(client, target, kind: kind);
          return client;
        }
        final client = await _connectLan(target, uri, cookie: cookie, token: token);
        _connected(client, target, kind: kind, route: kind == ServiceLineRouteMode.lan ? '局域网直连' : 'IPv6 直连');
        return client;
      } catch (e) {
        lastError = e;
      }
    }

    final error = HostLinkError(
      HostLinkErrorKind.loginFailed,
      mode == ServiceLineRouteMode.auto ? '服务商线路登录失败' : '所选线路不可用',
      detail: lastError == null ? '这条线路没有可用地址' : '$lastError',
      retryable: false,
    );
    _emit(HostLinkStatus(HostLinkPhase.failed, step: HostLinkStep.login, error: error));
    throw error;
  }

  Future<DshClient> _connectRelay() async {
    final backend = _relayBackend;
    final id = _config.relayHostId?.trim() ?? '';
    if (backend == null || backend is! RelayForcedBackend || !backend.available) {
      throw HostLinkError(HostLinkErrorKind.unavailable, '这台电脑还没关联可用的 DSH Remote 主机');
    }
    if (id.isEmpty) {
      throw HostLinkError(HostLinkErrorKind.unavailable, '这台电脑还没关联 DSH Remote 主机');
    }
    final hosts = await backend.listHosts(refresh: true);
    RelayHost? host;
    for (final h in hosts) {
      if (h.id == id) {
        host = h;
        break;
      }
    }
    if (host == null) {
      throw HostLinkError(HostLinkErrorKind.notLoggedIn, 'DSH Remote 账号里找不到这台电脑');
    }
    if (!host.online) {
      throw HostLinkError(HostLinkErrorKind.unreachable, 'DSH Remote 主机不在线');
    }
    final client = await (backend as RelayForcedBackend).connectHostRelayOnly(host);
    _connected(client, Uri(), detail: backend.serverLabel, route: 'DSH Remote 中继', kind: ServiceLineRouteMode.relay);
    return client;
  }

  Future<DshClient> _connectHttps(Uri uri, {DshCookie? cookie, String? token}) async {
    Object? lastError;
    if (cookie != null) {
      try {
        return await DshClient.connect(baseUri: uri, cookie: cookie);
      } catch (e) {
        lastError = e;
      }
    }
    if (token != null && token.isNotEmpty) {
      try {
        final client = await DshClient.connect(baseUri: uri, token: token);
        final minted = client.connection.cookie;
        if (minted != null) {
          try {
            await _saveCookie(jsonEncode(minted.toJson()));
          } catch (_) {
            // 登录本身成功；cookie 没存下来只意味着下次还要 token。
          }
        }
        return client;
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? StateError('没有可用的登录 cookie 或 token');
  }

  void _connected(DshClient client, Uri uri, {String? route, ServiceLineRouteMode? kind, String? detail}) {
    _client = client;
    _connectedMode = kind;
    _route = route ?? _providerLabel(uri);
    _clients.add(client);
    _muxSub?.cancel();
    _muxSub = client.mux.states.listen(_onMuxState);
    _emit(
      HostLinkStatus(
        HostLinkPhase.connected,
        step: HostLinkStep.login,
        completed: HostLinkStep.values.toSet(),
        detail: detail ?? uri.host,
        route: _route,
      ),
    );
    // 连上之后顺手向主机要一次最新的线路配置（地址与重启后轮换的 token）。
    // Relay 连接不是 HTTP carrier，不能走这条接口。
    if (kind != ServiceLineRouteMode.relay) unawaited(_refreshServiceLine(client));
  }

  bool _syncing = false;

  /// 连上后从主机拉一次最新线路配置，交给 [onServiceLineSync] 落到本机
  /// 主机记录。尽力而为：老主机没有这个接口（404）不影响刚建立的连接。
  Future<void> _refreshServiceLine(DshClient client) async {
    final onSync = _onServiceLineSync;
    if (onSync == null || _syncing || _closed) return;
    _syncing = true;
    try {
      final latest = await client.fetchServiceLine();
      if (_closed || !identical(_client, client) || latest == null) return;
      await onSync(latest);
    } catch (_) {
      // 同步失败不影响连接。
    } finally {
      _syncing = false;
    }
  }

  void _onMuxState(DshConnectionState state) {
    if (_closed) return;
    switch (state) {
      case DshConnectionState.connected:
        if (!_status.isConnected) {
          _emit(HostLinkStatus(HostLinkPhase.connected, step: HostLinkStep.login, route: _route));
        }
        break;
      case DshConnectionState.reconnecting:
        if (_status.phase != HostLinkPhase.reconnecting) {
          _emit(const HostLinkStatus(HostLinkPhase.reconnecting, attempt: 1, step: HostLinkStep.login));
        }
        break;
      case DshConnectionState.unauthorized:
        _muxSub?.cancel();
        _muxSub = null;
        final old = _client;
        _client = null;
        if (old != null) unawaited(old.close());
        _emit(
          HostLinkStatus(
            HostLinkPhase.failed,
            step: HostLinkStep.login,
            error: HostLinkError(HostLinkErrorKind.loginFailed, '服务商线路登录已失效，请重新扫描电脑上的二维码', retryable: false),
          ),
        );
        break;
      case DshConnectionState.closed:
        _muxSub?.cancel();
        _muxSub = null;
        final old = _client;
        _client = null;
        if (old != null) unawaited(old.close());
        _emit(
          const HostLinkStatus(
            HostLinkPhase.failed,
            step: HostLinkStep.login,
            error: HostLinkError(HostLinkErrorKind.unreachable, '服务商线路已断开', retryable: true),
          ),
        );
        break;
      case DshConnectionState.idle:
      case DshConnectionState.connecting:
        break;
    }
  }

  Uri? _parseLanUri(String? raw) {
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

  /// The public connection's cookie is bound to its Host authority; send the
  /// same Host header on the LAN socket so it stays accepted by DSH Web.
  Future<DshClient> _connectLan(Uri lan, Uri publicUri, {DshCookie? cookie, String? token}) async {
    final authority = publicUri.authority;
    const ready = Duration(seconds: 12);
    Object? lastError;
    if (cookie != null) {
      try {
        return await DshClient.connect(baseUri: lan, cookie: cookie, hostHeader: authority, readyTimeout: ready);
      } catch (e) {
        lastError = e;
      }
    }
    if (token != null && token.isNotEmpty) {
      try {
        final client = await DshClient.connect(baseUri: lan, token: token, hostHeader: authority, readyTimeout: ready);
        final minted = client.connection.cookie;
        if (minted != null) {
          try {
            await _saveCookie(jsonEncode(minted.toJson()));
          } catch (_) {}
        }
        return client;
      } catch (e) {
        lastError = e;
      }
    }
    throw lastError ?? StateError('服务商线路没有可用的局域网凭据');
  }

  /// Name shown in the route badge for a service-line URL.
  String _providerLabel(Uri uri) {
    final host = uri.host.toLowerCase();
    if (host.endsWith('ts.net')) return 'Tailscale 隧道';
    if (host.endsWith('takin.cc')) return 'ZeroNews';
    if (host.endsWith('trycloudflare.com')) return 'Cloudflare';
    if (host.endsWith('cfargotunnel.com')) return 'Cloudflare Tunnel';
    return host;
  }

  DshCookie? _decodeCookie(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return DshCookie.fromJson(decoded.cast<String, Object?>());
    } catch (_) {}
    return null;
  }

  @override
  void kick() {
    _kickRun ??= _kick().whenComplete(() => _kickRun = null);
  }

  void _onKick(NetworkKick reason) {
    if (reason == NetworkKick.resumed) {
      if (_status.phase == HostLinkPhase.failed) {
        retry();
      } else if (_status.phase == HostLinkPhase.connected) {
        _probeAfterResume();
      } else if (_status.phase == HostLinkPhase.reconnecting) {
        // Skip the mux's backoff: a fresh socket can succeed right now.
        _client?.mux.reconnect();
      }
      return;
    }
    kick();
  }

  /// Back on screen with a "connected" socket that may have been frozen while
  /// the process was suspended. Ask the host over the live carrier once; only
  /// a failed probe drops the socket. The visible state stays connected until
  /// the mux itself reports the loss.
  void _probeAfterResume() {
    final probe = _probe;
    final client = _client;
    if (probe == null || client == null || _resumeProbe != null) return;
    _resumeProbe = () async {
      var alive = false;
      try {
        alive = await probe(client);
      } catch (_) {}
      if (_closed || !identical(_client, client)) return;
      if (!alive) client.mux.reconnect();
    }().whenComplete(() => _resumeProbe = null);
  }

  /// A network change (Wi‑Fi ↔ 5G) or an app resume calls [kick]. In auto
  /// mode the first choice depends on the current network, so if the live
  /// route no longer matches what auto would pick, redial through it.
  Future<void> _kick() async {
    if (_closed) return;
    if (_status.phase == HostLinkPhase.failed) {
      retry();
      return;
    }
    if (_status.phase != HostLinkPhase.connected) return;
    if (await readServiceLineRouteMode() != ServiceLineRouteMode.auto) return;
    if (_closed || _status.phase != HostLinkPhase.connected) return;
    final local = await resolveRemoteNetworkRoute() == RemoteNetworkRoute.local;
    final hasLan = _parseLanUri(_config.serviceLanUrl) != null;
    final hasIpv6 = _parseLanUri(_config.serviceIpv6Url) != null;
    final ServiceLineRouteMode expected;
    if (local && hasLan) {
      expected = ServiceLineRouteMode.lan;
    } else if (await _relayHostOnline()) {
      expected = ServiceLineRouteMode.relay;
    } else if (hasIpv6) {
      expected = ServiceLineRouteMode.ipv6;
    } else {
      expected = ServiceLineRouteMode.https;
    }
    if (expected == _connectedMode) return;
    await _restart();
  }

  Future<bool> _relayHostOnline() async {
    final backend = _relayBackend;
    final id = _config.relayHostId?.trim() ?? '';
    if (backend == null || backend is! RelayForcedBackend || !backend.available || id.isEmpty) {
      return false;
    }
    try {
      final hosts = await backend.listHosts(refresh: true);
      return hosts.any((h) => h.id == id && h.online);
    } catch (_) {
      return false;
    }
  }

  Future<void> _restart() async {
    await _muxSub?.cancel();
    _muxSub = null;
    final old = _client;
    _client = null;
    if (old != null) {
      try {
        await old.close();
      } catch (_) {}
    }
    if (_closed) return;
    unawaited(open().then<void>((_) {}, onError: (_, __) {}));
  }

  @override
  void retry() {
    if (_closed || _status.isBusy) return;
    unawaited(open().then<void>((_) {}, onError: (_, __) {}));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _kickSub?.cancel();
    await _muxSub?.cancel();
    await _client?.close();
    await _statuses.close();
    await _clients.close();
  }
}
