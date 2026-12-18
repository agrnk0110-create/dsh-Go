import 'dart:async';
import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';

import '../link_status.dart';
import '../ssh/ssh_host_config.dart';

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
    Stream<void>? kicks,
  }) : _config = config,
       _loadSecrets = loadSecrets,
       _saveCookie = saveCookie {
    _kickSub = kicks?.listen((_) => kick());
  }

  SshHostConfig _config;
  final Future<SshSecrets> Function() _loadSecrets;
  final Future<void> Function(String cookieJson) _saveCookie;
  StreamSubscription<void>? _kickSub;
  StreamSubscription<DshConnectionState>? _muxSub;
  final _statuses = StreamController<HostLinkStatus>.broadcast(sync: true);
  final _clients = StreamController<DshClient>.broadcast();
  HostLinkStatus _status = HostLinkStatus.idle;
  DshClient? _client;
  Future<DshClient>? _opening;
  bool _closed = false;

  SshHostConfig get config => _config;

  void updateConfig(SshHostConfig next) {
    _config = _config.copyWith(name: next.name);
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
    _emit(
      const HostLinkStatus(
        HostLinkPhase.connecting,
        step: HostLinkStep.connect,
      ),
    );
    final raw = _config.serviceUrl?.trim() ?? '';
    final parsed = Uri.tryParse(raw);
    if (parsed == null ||
        parsed.host.isEmpty ||
        (parsed.scheme != 'https' && parsed.scheme != 'http')) {
      final error = HostLinkError(
        HostLinkErrorKind.unreachable,
        '服务商线路地址无效',
        detail: raw,
        retryable: false,
      );
      _emit(HostLinkStatus(HostLinkPhase.failed, error: error));
      throw error;
    }
    // DshConnection.resolve 会保留 baseUri.path；末尾带 / 会变出 //api。
    var uri = parsed;
    if (uri.path.endsWith('/'))
      uri = uri.replace(path: uri.path.replaceFirst(RegExp(r'/+$'), ''));

    SshSecrets secrets;
    try {
      secrets = await _loadSecrets();
    } catch (e) {
      final error = HostLinkError(
        HostLinkErrorKind.other,
        '读取线路凭据失败',
        detail: '$e',
        retryable: true,
      );
      _emit(HostLinkStatus(HostLinkPhase.failed, error: error));
      throw error;
    }
    final DshCookie? cookie = _decodeCookie(secrets.serviceCookie);
    final String? token = secrets.attachToken?.trim();
    Object? lastError;

    if (cookie != null) {
      try {
        final client = await DshClient.connect(baseUri: uri, cookie: cookie);
        _connected(client, uri);
        return client;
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
        _connected(client, uri);
        return client;
      } catch (e) {
        lastError = e;
      }
    }
    final error = HostLinkError(
      HostLinkErrorKind.loginFailed,
      '服务商线路登录失败',
      detail: lastError == null ? '没有可用的登录 cookie 或 token' : '$lastError',
      retryable: false,
    );
    _emit(
      HostLinkStatus(
        HostLinkPhase.failed,
        step: HostLinkStep.login,
        error: error,
      ),
    );
    throw error;
  }

  void _connected(DshClient client, Uri uri) {
    _client = client;
    _clients.add(client);
    _muxSub?.cancel();
    _muxSub = client.mux.states.listen(_onMuxState);
    _emit(
      HostLinkStatus(
        HostLinkPhase.connected,
        step: HostLinkStep.login,
        completed: HostLinkStep.values.toSet(),
        detail: uri.host,
      ),
    );
  }

  void _onMuxState(DshConnectionState state) {
    if (_closed) return;
    switch (state) {
      case DshConnectionState.connected:
        if (!_status.isConnected) {
          _emit(
            const HostLinkStatus(
              HostLinkPhase.connected,
              step: HostLinkStep.login,
            ),
          );
        }
        break;
      case DshConnectionState.reconnecting:
        if (_status.phase != HostLinkPhase.reconnecting) {
          _emit(
            const HostLinkStatus(
              HostLinkPhase.reconnecting,
              attempt: 1,
              step: HostLinkStep.login,
            ),
          );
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
            error: HostLinkError(
              HostLinkErrorKind.loginFailed,
              '服务商线路登录已失效，请重新扫描电脑上的二维码',
              retryable: false,
            ),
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
            error: HostLinkError(
              HostLinkErrorKind.unreachable,
              '服务商线路已断开',
              retryable: true,
            ),
          ),
        );
        break;
      case DshConnectionState.idle:
      case DshConnectionState.connecting:
        break;
    }
  }

  DshCookie? _decodeCookie(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map)
        return DshCookie.fromJson(decoded.cast<String, Object?>());
    } catch (_) {}
    return null;
  }

  @override
  void kick() {
    if (_status.phase == HostLinkPhase.failed) retry();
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
