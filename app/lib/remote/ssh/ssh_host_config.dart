import 'dart:math' as math;

/// How an SSH host authenticates. The secret itself lives in the
/// [SecretStore] under [SshSecrets] keys, never in this config.
enum SshAuthMethod { password, privateKey }

/// Whether the app owns the remote DSH process, attaches to one, or skips DSH
/// completely (pure agent-host mode over SSH).
enum SshDshMode { managed, attachOnly, none }

/// The remote `dsh web` launch command used when none is configured.
const defaultDshLaunchCommand = 'dsh web';

/// One saved SSH host. Persisted as JSON in SharedPreferences (no secrets).
class SshHostConfig {
  const SshHostConfig({
    required this.id,
    required this.name,
    required this.host,
    this.port = 22,
    required this.user,
    this.auth = SshAuthMethod.password,
    this.launchCommand = defaultDshLaunchCommand,
    this.dshMode = SshDshMode.managed,
    this.remotePort = 3080,
    this.compression = true,
    this.joinHive = false,
    this.workingDirectory,
    this.hostKeyType,
    this.hostKeyFingerprint,
    this.serviceUrl,
    this.serviceLanUrl,
    this.serviceIpv6Url,
    this.serviceZeroNewsUrl,
    this.relayHostId,
  });

  /// Stable id (`ssh-<hex>`); also the secret-store namespace.
  final String id;

  /// What the person calls it ("电脑", "家里的 Mac").
  final String name;
  final String host;
  final int port;
  final String user;
  final SshAuthMethod auth;
  final SshDshMode dshMode;

  /// Fixed remote loopback port in attach-only mode.
  final int remotePort;

  /// Negotiate delayed SSH compression when supported by the server.
  final bool compression;

  /// Join cross-device Hive concurrently alongside other hosts (requires a pinned host key).
  final bool joinHive;

  /// Shell command that starts DSH's web server on the remote. dsh-app appends
  /// `--host 127.0.0.1 --port 0 --no-open`.
  final String launchCommand;

  /// Default cwd for new conversations on this host (and where `dsh web`
  /// starts). `~/…` is expanded on the remote. Null: DSH's own default.
  final String? workingDirectory;

  /// Pinned host key (trust on first use), e.g. `ssh-ed25519` and the
  /// OpenSSH `SHA256:…` fingerprint. Null until the person accepts it.
  final String? hostKeyType;
  final String? hostKeyFingerprint;

  /// HTTPS 服务商线路：直接连 DSH Web 的 HTTP API（例如 ZeroNews 隧道）。
  /// 非空时这条记录走 ServiceHostLink，而不是 SSH。
  final String? serviceUrl;

  /// 同一 Wi-Fi 下的 DSH Web 局域网地址（http://192.168.x.x:port）。
  final String? serviceLanUrl;

  /// 外网 IPv6 直连的 DSH Web 地址（http://[2409:...]:53692）。
  final String? serviceIpv6Url;

  /// ZeroNews 备用 HTTPS 地址（https://xxx.hn.takin.cc）。
  final String? serviceZeroNewsUrl;

  /// 同一台电脑在 DSH Remote 账号里的主机 ID（电脑端 hostId）。
  /// 它只影响主机列表合并和 relay 候选，不是连接地址，所以不进 connectionKey。
  final String? relayHostId;

  String get address => port == 22 ? '$user@$host' : '$user@$host:$port';

  bool get usesDefaultCommand => launchCommand.trim() == defaultDshLaunchCommand;

  /// Fields that require a new SSH session when they change (name and the
  /// pinned key don't).
  String get connectionKey => [
    host,
    port,
    user,
    auth.name,
    dshMode.name,
    remotePort,
    compression,
    launchCommand.trim(),
    serviceUrl?.trim(),
    serviceLanUrl?.trim(),
    serviceIpv6Url?.trim(),
    serviceZeroNewsUrl?.trim(),
  ].join('\u0000');

  /// Changing where we connect forgets the pinned key: it belonged to the old
  /// machine.
  SshHostConfig copyWith({
    String? name,
    String? host,
    int? port,
    String? user,
    SshAuthMethod? auth,
    String? launchCommand,
    SshDshMode? dshMode,
    int? remotePort,
    bool? compression,
    bool? joinHive,
    String? Function()? workingDirectory,
    String? Function()? hostKeyType,
    String? Function()? hostKeyFingerprint,
    String? serviceUrl,
    String? serviceLanUrl,
    String? serviceIpv6Url,
    String? serviceZeroNewsUrl,
    String? Function()? relayHostId,
  }) {
    final moved = (host != null && host != this.host) || (port != null && port != this.port);
    return SshHostConfig(
      id: id,
      name: name ?? this.name,
      host: host ?? this.host,
      port: port ?? this.port,
      user: user ?? this.user,
      auth: auth ?? this.auth,
      launchCommand: launchCommand ?? this.launchCommand,
      dshMode: dshMode ?? this.dshMode,
      remotePort: remotePort ?? this.remotePort,
      compression: compression ?? this.compression,
      joinHive: joinHive ?? this.joinHive,
      workingDirectory: workingDirectory != null ? workingDirectory() : this.workingDirectory,
      hostKeyType: hostKeyType != null ? hostKeyType() : (moved ? null : this.hostKeyType),
      hostKeyFingerprint: hostKeyFingerprint != null ? hostKeyFingerprint() : (moved ? null : this.hostKeyFingerprint),
      serviceUrl: serviceUrl ?? this.serviceUrl,
      serviceLanUrl: serviceLanUrl ?? this.serviceLanUrl,
      serviceIpv6Url: serviceIpv6Url ?? this.serviceIpv6Url,
      serviceZeroNewsUrl: serviceZeroNewsUrl ?? this.serviceZeroNewsUrl,
      relayHostId: relayHostId != null ? relayHostId() : this.relayHostId,
    );
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'host': host,
    'port': port,
    'user': user,
    'auth': auth.name,
    'launchCommand': launchCommand,
    'dshMode': dshMode.name,
    'remotePort': remotePort,
    'compression': compression,
    if (joinHive) 'joinHive': true,
    if (workingDirectory != null) 'workingDirectory': workingDirectory,
    if (hostKeyType != null) 'hostKeyType': hostKeyType,
    if (hostKeyFingerprint != null) 'hostKeyFingerprint': hostKeyFingerprint,
    if (serviceUrl != null) 'serviceUrl': serviceUrl,
    if (serviceLanUrl != null) 'serviceLanUrl': serviceLanUrl,
    if (serviceIpv6Url != null) 'serviceIpv6Url': serviceIpv6Url,
    if (serviceZeroNewsUrl != null) 'serviceZeroNewsUrl': serviceZeroNewsUrl,
    if (relayHostId != null) 'relayHostId': relayHostId,
  };

  static SshHostConfig? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final host = raw['host'];
    final user = raw['user'];
    if (id is! String || host is! String || user is! String || id.isEmpty || host.isEmpty) return null;
    final name = raw['name'];
    final port = raw['port'];
    final command = raw['launchCommand'];
    final cwd = raw['workingDirectory'];
    final remotePort = raw['remotePort'];
    final serviceUrl = raw['serviceUrl'];
    final serviceLanUrl = raw['serviceLanUrl'];
    final serviceIpv6Url = raw['serviceIpv6Url'];
    final serviceZeroNewsUrl = raw['serviceZeroNewsUrl'];
    final relayHostId = raw['relayHostId'];
    if (raw['dshMode'] == 'attachOnly' && (remotePort is! int || remotePort < 1 || remotePort > 65535)) {
      return null;
    }
    return SshHostConfig(
      id: id,
      name: name is String && name.trim().isNotEmpty ? name : host,
      host: host,
      port: port is int && port > 0 && port < 65536 ? port : 22,
      user: user,
      auth: SshAuthMethod.values.firstWhere((m) => m.name == raw['auth'], orElse: () => SshAuthMethod.password),
      launchCommand: command is String && command.trim().isNotEmpty ? command : defaultDshLaunchCommand,
      workingDirectory: cwd is String && cwd.trim().isNotEmpty ? cwd : null,
      dshMode: switch (raw['dshMode']) {
        'attachOnly' => SshDshMode.attachOnly,
        'none' || 'agentHost' => SshDshMode.none,
        _ => SshDshMode.managed,
      },
      remotePort: remotePort is int && remotePort > 0 && remotePort < 65536 ? remotePort : 3080,
      compression: raw['compression'] is bool ? raw['compression'] as bool : true,
      joinHive: raw['joinHive'] == true,
      hostKeyType: raw['hostKeyType'] as String?,
      hostKeyFingerprint: raw['hostKeyFingerprint'] as String?,
      serviceUrl: serviceUrl is String && serviceUrl.isNotEmpty ? serviceUrl : null,
      serviceLanUrl: serviceLanUrl is String && serviceLanUrl.isNotEmpty ? serviceLanUrl : null,
      serviceIpv6Url: serviceIpv6Url is String && serviceIpv6Url.isNotEmpty ? serviceIpv6Url : null,
      serviceZeroNewsUrl: serviceZeroNewsUrl is String && serviceZeroNewsUrl.isNotEmpty ? serviceZeroNewsUrl : null,
      relayHostId: relayHostId is String && relayHostId.isNotEmpty ? relayHostId : null,
    );
  }

  static String newId([math.Random? random]) {
    final r = random ?? math.Random.secure();
    final hex = List.generate(8, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    return 'ssh-$hex';
  }

  @override
  bool operator ==(Object other) =>
      other is SshHostConfig &&
      other.id == id &&
      other.name == name &&
      other.host == host &&
      other.port == port &&
      other.user == user &&
      other.auth == auth &&
      other.launchCommand == launchCommand &&
      other.dshMode == dshMode &&
      other.remotePort == remotePort &&
      other.compression == compression &&
      other.joinHive == joinHive &&
      other.workingDirectory == workingDirectory &&
      other.hostKeyType == hostKeyType &&
      other.hostKeyFingerprint == hostKeyFingerprint &&
      other.serviceUrl == serviceUrl &&
      other.serviceLanUrl == serviceLanUrl &&
      other.serviceIpv6Url == serviceIpv6Url &&
      other.serviceZeroNewsUrl == serviceZeroNewsUrl &&
      other.relayHostId == relayHostId;

  @override
  int get hashCode => Object.hash(
    id,
    name,
    host,
    port,
    user,
    auth,
    launchCommand,
    dshMode,
    remotePort,
    compression,
    joinHive,
    workingDirectory,
    hostKeyType,
    hostKeyFingerprint,
    serviceUrl,
    serviceLanUrl,
    serviceIpv6Url,
    serviceZeroNewsUrl,
    relayHostId,
  );
}

/// The secret material for one SSH host, loaded from the [SecretStore].
class SshSecrets {
  const SshSecrets({this.password, this.privateKey, this.passphrase, this.attachToken, this.serviceCookie});

  final String? password;

  /// PEM text (OpenSSH, PKCS#1 RSA or SEC1 EC).
  final String? privateKey;
  final String? passphrase;

  /// Launch token supplied by the owner of an existing DSH instance.
  final String? attachToken;

  /// 服务商线路登录 DSH Web 后的会话 cookie（JSON 编码的 DshCookie）。
  final String? serviceCookie;

  static String passwordKey(String hostId) => 'ssh.$hostId.password';
  static String privateKeyKey(String hostId) => 'ssh.$hostId.privateKey';
  static String passphraseKey(String hostId) => 'ssh.$hostId.passphrase';
  static String attachTokenKey(String hostId) => 'ssh.$hostId.attachToken';
  static String serviceCookieKey(String hostId) => 'ssh.$hostId.serviceCookie';

  bool get isEmpty => (password == null || password!.isEmpty) && (privateKey == null || privateKey!.trim().isEmpty);
}
