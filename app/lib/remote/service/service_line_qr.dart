import '../ssh/ssh_host_config.dart';

/// The QR the DSH desktop Remote plugin shows for a ZeroNews HTTPS service
/// line. Scanning it should be enough: the phone never asks for the address or
/// the one-time login token.
///
/// Accepted shapes (both keep the token out of any surrounding UI):
///   `dshgo://service?url=...&token=...&name=...`
///   `https://.../?token=...&name=...`
class ServiceLineOffer {
  const ServiceLineOffer({required this.baseUri, this.token, this.name, this.lanUri, this.ipv6Uri, this.zeroNewsUri});

  /// The DSH Web base URL, without its temporary login token.
  final Uri baseUri;

  /// One-time DSH Web login token. Null when the phone may still have a
  /// previously stored 30-day cookie.
  final String? token;

  final String? name;

  /// 同一 Wi-Fi 下的局域网入口（`http://192.168.x.x:53691`），没有就是 null。
  final Uri? lanUri;

  /// 外网 IPv6 直连入口（`http://[2409:...]:53692`），没有就是 null。
  final Uri? ipv6Uri;

  /// ZeroNews 备用 HTTPS 入口（`https://xxx.hn.takin.cc`），没有就是 null。
  final Uri? zeroNewsUri;

  static ServiceLineOffer? tryParse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    final lan = _lanBaseUri(uri.queryParameters['lan']);
    final ipv6 = _lanBaseUri(uri.queryParameters['ipv6']);
    final zero = _lanBaseUri(uri.queryParameters['zero']);

    if (uri.scheme == 'dshgo' && uri.host == 'service') {
      final base = _baseUri(uri.queryParameters['url']);
      if (base == null) return null;
      return ServiceLineOffer(
        baseUri: base,
        lanUri: lan,
        ipv6Uri: ipv6,
        zeroNewsUri: zero,
        token: _text(uri.queryParameters['token']),
        name: _text(uri.queryParameters['name']),
      );
    }

    // A plain DSH Web URL with a token also works. It is specific enough (an
    // https link carrying ?token=), and keeps clipboard/file QR generators
    // simple for the host side.
    if (_isWebUri(uri)) {
      final token = _text(uri.queryParameters['token']);
      if (token == null) return null;
      final base = _baseUri(uri.toString());
      if (base == null) return null;
      return ServiceLineOffer(
        baseUri: base,
        lanUri: lan,
        ipv6Uri: ipv6,
        zeroNewsUri: zero,
        token: token,
        name: _text(uri.queryParameters['name']),
      );
    }
    return null;
  }

  static String? _text(String? value) {
    final text = value?.trim();
    return text == null || text.isEmpty ? null : text;
  }

  static const Set<String> _loopbackHosts = {'localhost', '127.0.0.1', '::1'};

  /// HTTPS everywhere; plain HTTP is only allowed for local debugging.
  static bool _isWebUri(Uri uri) {
    if (uri.host.isEmpty) return false;
    if (uri.scheme == 'https') return true;
    return uri.scheme == 'http' && _loopbackHosts.contains(uri.host);
  }

  /// HTTP(S) base with no token, fragment or trailing slash.
  static Uri? _lanBaseUri(String? raw) => _baseUri(raw, allowPrivateHttp: true);

  static Uri? _baseUri(String? raw, {bool allowPrivateHttp = false}) {
    final text = raw?.trim();
    if (text == null || text.isEmpty) return null;
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    final lan = allowPrivateHttp && uri.host.isNotEmpty && (uri.scheme == 'http' || uri.scheme == 'https');
    if (!_isWebUri(uri) && !lan) return null;
    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    return Uri(scheme: uri.scheme, host: uri.host, port: uri.hasPort ? uri.port : null, path: path);
  }
}

/// Whether the saved service-line [host] is the computer this QR belongs to.
/// A new tunnel gives the same computer a new HTTPS host name; the LAN or IPv6
/// address, or the same base URL, still identifies it.
bool serviceLineMatchesOffer(SshHostConfig host, ServiceLineOffer offer) {
  if (host.serviceUrl == null) return false;
  if (host.host == offer.baseUri.host) return true;
  final offered = {
    offer.baseUri.toString(),
    if (offer.lanUri != null) offer.lanUri.toString(),
    if (offer.ipv6Uri != null) offer.ipv6Uri.toString(),
    if (offer.zeroNewsUri != null) offer.zeroNewsUri.toString(),
  };
  return offered.contains(host.serviceUrl) ||
      offered.contains(host.serviceLanUrl) ||
      offered.contains(host.serviceIpv6Url) ||
      offered.contains(host.serviceZeroNewsUrl);
}
