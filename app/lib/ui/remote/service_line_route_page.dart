import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../../state/service_line_route.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';

/// 服务商线路（ZeroNews 等）的线路选择。
class ServiceLineRoutePage extends ConsumerStatefulWidget {
  const ServiceLineRoutePage({super.key});

  @override
  ConsumerState<ServiceLineRoutePage> createState() => _ServiceLineRoutePageState();
}

class _ProbeResult {
  const _ProbeResult(this.ok, this.text);

  final bool ok;
  final String text;
}

class _ServiceLineRoutePageState extends ConsumerState<ServiceLineRoutePage> {
  bool _testing = false;
  Map<ServiceLineRouteMode, _ProbeResult>? _results;

  SshHostConfig? _probeHost(List<SshHostConfig> hosts) {
    if (hosts.isEmpty) return null;
    final active = ref.read(activeHostProvider);
    if (active.kind == HostKind.ssh) {
      for (final host in hosts) {
        if (host.id == active.id) return host;
      }
    }
    return hosts.first;
  }

  Uri? _parseUri(String? raw) {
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

  Future<_ProbeResult> _probe(Uri? uri, {String? hostHeader}) async {
    if (uri == null) return const _ProbeResult(false, '未配置');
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
      if (response.statusCode == 403) return const _ProbeResult(false, '入口被拒 403');
      if (response.statusCode >= 500) return _ProbeResult(false, '服务异常 ${response.statusCode}');
      return _ProbeResult(true, '${watch.elapsedMilliseconds} ms');
    } on TimeoutException {
      return const _ProbeResult(false, '超时');
    } on SocketException {
      return const _ProbeResult(false, '连不上');
    } on HttpException {
      return const _ProbeResult(false, '连不上');
    } catch (e) {
      debugPrint('service-line probe \$uri failed: \$e');
      return const _ProbeResult(false, '连不上');
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _runProbe(SshHostConfig host) async {
    if (_testing) return;
    setState(() {
      _testing = true;
      _results = null;
    });
    final publicUri = _parseUri(host.serviceUrl);
    final authority = publicUri?.authority ?? '';
    final results = await Future.wait([
      _probe(_parseUri(host.serviceLanUrl), hostHeader: authority),
      _probe(_parseUri(host.serviceIpv6Url), hostHeader: authority),
      _probe(publicUri),
      _probe(_parseUri(host.serviceZeroNewsUrl)),
    ]);
    if (!mounted) return;
    setState(() {
      _testing = false;
      _results = {
        ServiceLineRouteMode.lan: results[0],
        ServiceLineRouteMode.ipv6: results[1],
        ServiceLineRouteMode.https: results[2],
        ServiceLineRouteMode.zeroNews: results[3],
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = ref.watch(serviceLineRouteModeProvider).value ?? ServiceLineRouteMode.auto;
    final allHosts = ref.watch(hostsProvider.select((s) => s.ssh));
    final serviceHosts = allHosts.where((h) => h.serviceUrl != null && h.serviceUrl!.trim().isNotEmpty).toList();
    final host = _probeHost(serviceHosts);
    final results = _results;
    final theme = Theme.of(context);
    return AppPage.list(
      title: '线路选择',
      subtitle: const Text('手动选择服务商线路的走法，或交给自动测速'),
      children: [
        SettingsSection(
          footer: Text(host == null ? '还没有服务商线路主机。' : '点上方「一键测试连通性」会把延迟标到下面每条线路上，不会切换当前线路。\n选好后会自动重连当前这台服务商主机。'),
          children: [
            SettingsTile(
              key: const ValueKey('service-line-probe-button'),
              title: _testing ? '正在测试…' : '一键测试连通性',
              subtitle: _testing ? '同时测局域网、IPv6 直连和 HTTPS 隧道' : '同时测局域网、IPv6 直连和 HTTPS 隧道',
              onTap: _testing || host == null ? null : () => _runProbe(host),
              trailing: _testing
                  ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                  : null,
            ),
            for (final mode in ServiceLineRouteMode.values)
              SettingsTile(
                key: ValueKey('service-line-route-${mode.name}'),
                title: serviceLineRouteModeLabel(mode),
                subtitle: serviceLineRouteModeHint(mode),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (mode != ServiceLineRouteMode.auto)
                      if (results?[mode] case final result?)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Text(
                            result.text,
                            style: TextStyle(
                              color: result.ok ? theme.colorScheme.primary : theme.colorScheme.error,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    SizedBox.square(
                      dimension: 32,
                      child: Icon(current == mode ? AppIcons.radioOn : AppIcons.radioOff, size: 24),
                    ),
                  ],
                ),
                onTap: () async {
                  await writeServiceLineRouteMode(mode);
                  final active = ref.read(activeHostProvider);
                  if (host != null && active.kind == HostKind.ssh && active.id == host.id) {
                    // The link reads the mode only when it connects; drop the old
                    // one so a fresh connection on the selected route is made.
                    ref.invalidate(hostLinkProvider(active));
                  }
                  ref.invalidate(serviceLineRouteModeProvider);
                },
              ),
          ],
        ),
      ],
    );
  }
}
