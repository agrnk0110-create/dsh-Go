import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../remote/link_status.dart';
import '../../remote/service_line_probe.dart';
import '../../state/android_features.dart';
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../../state/service_line_route.dart';
import '../common/app_sheet.dart';
import '../common/list_page_row.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

Future<void> showRemoteNetworkDetails(BuildContext context, HostRef host) => showAppSheet<void>(
  context,
  dismissal: SheetDismissal.button,
  isScrollControlled: true,
  builder: (_) => RemoteNetworkDetailsSheet(host: host),
);

/// Only route names, timings and IP/protocol enums reach this surface.
/// Candidate addresses, credentials and raw errors never belong in this sheet.
class RemoteNetworkDetailsSheet extends ConsumerStatefulWidget {
  const RemoteNetworkDetailsSheet({super.key, required this.host});

  final HostRef host;

  @override
  ConsumerState<RemoteNetworkDetailsSheet> createState() => _RemoteNetworkDetailsSheetState();
}

class _RemoteNetworkDetailsSheetState extends ConsumerState<RemoteNetworkDetailsSheet> {
  bool _measuring = false;
  bool _failed = false;
  bool _probing = false;
  Map<ServiceLineRouteMode, ServiceLineProbeResult>? _probeResults;

  Future<void> _measure() async {
    final link = ref.read(hostLinkProvider(widget.host));
    if (link is! NetworkInspectableHostLink) {
      setState(() => _failed = true);
      return;
    }
    setState(() {
      _measuring = true;
      _failed = false;
    });
    try {
      final result = await (link as NetworkInspectableHostLink).inspectNetwork();
      if (!mounted || !identical(ref.read(hostLinkProvider(widget.host)), link)) return;
      if (ref.read(hostLinkStatusProvider(widget.host)).value?.isConnected != true) return;
      setState(() => _failed = result == null || result.roundTripTime == null);
    } catch (_) {
      if (mounted && identical(ref.read(hostLinkProvider(widget.host)), link)) {
        setState(() => _failed = true);
      }
    } finally {
      if (mounted) setState(() => _measuring = false);
    }
  }

  Future<void> _probeRoutes(SshHostConfig host) async {
    if (_probing) return;
    setState(() {
      _probing = true;
      _probeResults = null;
    });
    final results = await probeServiceLineRoutes(
      host,
      account: ref.read(relayAccountProvider).value,
      backend: ref.read(relayBackendProvider),
    );
    if (!mounted) return;
    setState(() {
      _probing = false;
      _probeResults = results;
    });
  }

  Future<void> _selectRoute(ServiceLineRouteMode mode) async {
    final current = ref.read(serviceLineRouteModeProvider).value ?? ServiceLineRouteMode.auto;
    if (mode == current) return;
    await writeServiceLineRouteMode(mode);
    if (!mounted) return;
    ref.invalidate(serviceLineRouteModeProvider);
    if (ref.read(activeHostProvider) == widget.host) {
      // The link reads the mode only when it connects: drop the old one so a
      // fresh connection is made on the selected route.
      ref.invalidate(hostLinkProvider(widget.host));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = DshColors.of(context);
    final status = ref.watch(hostLinkStatusProvider(widget.host)).value ?? HostLinkStatus.idle;
    final name = ref.watch(hostNameProvider(widget.host)) ?? l10n.commonRemoteHost;
    final relay = widget.host.kind == HostKind.relay;
    // Service-line hosts carry their own transports (LAN / relay / IPv6 /
    // HTTPS / ZeroNews). The route list below only exists for them.
    final sshHost = widget.host.kind == HostKind.ssh ? ref.watch(hostsProvider).sshById(widget.host.id) : null;
    final serviceHost = sshHost != null && (sshHost.serviceUrl?.trim().isNotEmpty ?? false) ? sshHost : null;
    final relayAccount = serviceHost == null ? null : ref.watch(relayAccountProvider).value;
    final currentMode = serviceHost == null
        ? null
        : ref.watch(serviceLineRouteModeProvider).value ?? ServiceLineRouteMode.auto;
    final configuredRoutes = serviceHost == null
        ? const <ServiceLineRouteMode>[]
        : configuredServiceLineRoutes(serviceHost);
    final results = serviceHost == null ? null : _probeResults;
    // No WebRTC there (hostsProvider's peer connector): the relay isn't a fallback.
    final ohos = ref.watch(operatingSystemProvider) == 'ohos';
    final connected = status.isConnected;
    final network = connected && relay ? status.network : null;
    final path = connected && relay ? network?.path ?? status.path : null;
    final connectedMode = currentMode == null
        ? null
        : currentMode == ServiceLineRouteMode.auto
        ? serviceLineRouteModeForLabel(status.route)
        : currentMode;
    final probeMs = connectedMode == null ? null : results?[connectedMode]?.milliseconds;
    final measured = probeMs == null ? null : '${l10n.remoteNetworkMilliseconds(probeMs)}（最近测速）';
    final observedAt = network?.observedAt?.toLocal();
    final material = MaterialLocalizations.of(context);
    final observedLabel = observedAt == null
        ? null
        : '${material.formatCompactDate(observedAt)} ${material.formatTimeOfDay(TimeOfDay.fromDateTime(observedAt), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context))}';
    String timing(Duration? value) =>
        value == null ? l10n.remoteNetworkUnmeasured : l10n.remoteNetworkMilliseconds(value.inMilliseconds);
    String ipVersion(NetworkIpVersion? value) => switch (value) {
      NetworkIpVersion.ipv4 => 'IPv4',
      NetworkIpVersion.ipv6 => 'IPv6',
      null => l10n.remoteNetworkUnknownPath,
    };
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SheetHeader(l10n.remoteNetworkDetails),
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 12),
              child: Text(
                relay
                    ? '${ohos ? l10n.harmonyNetworkRelayOnly : l10n.remoteNetworkAutomatic}\n${l10n.remoteNetworkSnapshotHint}'
                    : serviceHost != null
                    ? '这台电脑的 ${configuredRoutes.length} 条线路。测速只标数字，点哪条用哪条。'
                    : l10n.hostDetailsSshNetworkHint,
                style: TextStyle(color: colors.textTertiary),
              ),
            ),
            if (serviceHost != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(kSheetGutter + 8, 0, kSheetGutter, 2),
                child: Row(
                  children: [
                    Expanded(child: Text('线路', style: groupTitleStyle(context))),
                    _ProbeButton(
                      probing: _probing,
                      onPressed: _probing ? null : () => unawaited(_probeRoutes(serviceHost)),
                    ),
                  ],
                ),
              ),
              SheetGroup(
                children: [
                  for (final mode in ServiceLineRouteMode.values)
                    _RouteRow(
                      mode: mode,
                      current: currentMode!,
                      subtitle: _routeSubtitle(mode, serviceHost, relayAccount, configuredRoutes, currentMode),
                      result: results?[mode],
                      onTap: _routeAvailable(mode, serviceHost, relayAccount)
                          ? () => unawaited(_selectRoute(mode))
                          : null,
                    ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(kSheetGutter + 8, 0, kSheetGutter + 8, 8),
                child: Text('测速不会自己换线路；点一行才切换，会重连这台主机。', style: TextStyle(color: colors.textTertiary)),
              ),
            ],
            SheetGroup(
              children: [
                _NetworkValue(label: l10n.remoteHost, value: name),
                _NetworkValue(
                  label: l10n.hostDetailsConnectionType,
                  value: relay
                      ? 'DSH Remote'
                      : serviceHost != null
                      ? '服务商线路'
                      : 'SSH',
                ),
                _NetworkValue(label: l10n.commonStatus, value: status.summary),
                _NetworkValue(
                  label: l10n.remoteNetworkCurrentPath,
                  value: serviceHost != null
                      ? connected
                            ? status.route ?? path?.label ?? l10n.remoteNetworkUnknownPath
                            : l10n.remoteNetworkUnknownPath
                      : connected && widget.host.kind == HostKind.ssh
                      ? 'SSH'
                      : path?.label ?? l10n.remoteNetworkUnknownPath,
                ),
                _NetworkValue(
                  label: l10n.remoteNetworkConnectDuration,
                  value: measured ?? timing(network?.connectDuration),
                ),
                _NetworkValue(
                  label: l10n.remoteNetworkRoundTripTime,
                  value: measured ?? timing(network?.roundTripTime),
                ),
                if (relay && connected && path != null && path != RelayPath.relay) ...[
                  _NetworkValue(label: l10n.remoteNetworkLocalIpVersion, value: ipVersion(network?.localIpVersion)),
                  _NetworkValue(label: l10n.remoteNetworkRemoteIpVersion, value: ipVersion(network?.remoteIpVersion)),
                  _NetworkValue(
                    label: l10n.remoteNetworkIceProtocol,
                    value: network?.iceProtocol?.name.toUpperCase() ?? l10n.remoteNetworkUnknownPath,
                  ),
                ],
                if (observedLabel != null) _NetworkValue(label: l10n.remoteNetworkObservedAt, value: observedLabel),
                if (network?.fallbackReason != null)
                  _NetworkValue(
                    label: l10n.remoteNetworkFallback,
                    value: _fallbackLabel(l10n, network!.fallbackReason!, ohos: ohos),
                  ),
              ],
            ),
            if (relay)
              Padding(
                padding: const EdgeInsets.fromLTRB(kSheetGutter, 8, kSheetGutter, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!connected || _failed) ...[
                      Text(
                        connected ? l10n.remoteNetworkMeasureFailed : l10n.remoteNetworkDisconnected,
                        style: TextStyle(color: colors.textTertiary),
                      ),
                      const SizedBox(height: 10),
                    ],
                    FilledButton.icon(
                      onPressed: connected && !_measuring ? _measure : null,
                      icon: _measuring
                          ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(AppIcons.refresh, size: 18),
                      label: Text(_measuring ? l10n.remoteNetworkMeasuring : l10n.remoteNetworkMeasure),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _NetworkValue extends StatelessWidget {
  const _NetworkValue({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(label, style: TextStyle(color: DshColors.of(context).textTertiary)),
        ),
        const SizedBox(width: 16),
        Expanded(child: Text(value, textAlign: TextAlign.end)),
      ],
    ),
  );
}

String _fallbackLabel(L10n l10n, String code, {required bool ohos}) => switch (code) {
  'webrtcUnavailable' when ohos => l10n.harmonyNetworkFallbackRelayOnly,
  'webrtcUnavailable' => l10n.remoteNetworkFallbackWebrtcUnavailable,
  'directFailed' => l10n.remoteNetworkFallbackDirectFailed,
  'directTimeout' => l10n.remoteNetworkFallbackDirectTimeout,
  'directRecentlyFailed' => l10n.remoteNetworkFallbackDirectRecentlyFailed,
  'turnUnavailable' => l10n.remoteNetworkFallbackTurnUnavailable,
  'turnFailed' => l10n.remoteNetworkFallbackTurnFailed,
  'turnTimeout' => l10n.remoteNetworkFallbackTurnTimeout,
  'pathUnverified' => l10n.remoteNetworkFallbackPathUnverified,
  _ => l10n.remoteNetworkFallbackUnknown,
};

class _ProbeButton extends StatelessWidget {
  const _ProbeButton({required this.probing, required this.onPressed});

  final bool probing;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      key: const ValueKey('network-route-probe'),
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.compact,
      ),
      child: Text(probing ? '测速中…' : '一键测速'),
    );
  }
}

class _RouteRow extends StatelessWidget {
  const _RouteRow({
    required this.mode,
    required this.current,
    required this.subtitle,
    required this.result,
    required this.onTap,
  });

  final ServiceLineRouteMode mode;
  final ServiceLineRouteMode current;
  final String subtitle;
  final ServiceLineProbeResult? result;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = DshColors.of(context);
    final selected = mode == current;
    return Semantics(
      selected: selected,
      inMutuallyExclusiveGroup: true,
      child: ListPageRow(
        key: ValueKey('network-route-${mode.name}'),
        leading: Icon(
          selected ? AppIcons.radioOn : AppIcons.radioOff,
          size: 24,
          color: selected ? scheme.primary : colors.textTertiary,
        ),
        leadingWidth: 24,
        title: serviceLineRouteModeLabel(mode),
        subtitle: subtitle,
        subtitleMaxLines: 2,
        trailing: result == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Text(
                  result!.text,
                  style: TextStyle(color: result!.ok ? scheme.primary : scheme.error, fontWeight: FontWeight.w600),
                ),
              ),
        onTap: onTap,
      ),
    );
  }
}

bool _routeAvailable(ServiceLineRouteMode mode, SshHostConfig host, RelayAccountState? account) {
  if (mode == ServiceLineRouteMode.auto) return true;
  if (!serviceLineRouteConfigured(host, mode)) return false;
  if (mode != ServiceLineRouteMode.relay) return true;
  final id = host.relayHostId?.trim() ?? '';
  final relayHost = account?.hostById(id);
  return account != null && account.signedIn && relayHost != null && relayHost.online;
}

String _routeSubtitle(
  ServiceLineRouteMode mode,
  SshHostConfig host,
  RelayAccountState? account,
  List<ServiceLineRouteMode> configured,
  ServiceLineRouteMode current,
) {
  if (mode == current) return '现在在用';
  switch (mode) {
    case ServiceLineRouteMode.auto:
      return configured.isEmpty ? '按默认顺序尝试' : configured.map(serviceLineRouteShortLabel).join(' → ');
    case ServiceLineRouteMode.lan:
      return serviceLineRouteConfigured(host, mode) ? '需要手机和电脑在同一 Wi-Fi' : '未配置';
    case ServiceLineRouteMode.relay:
      if (!serviceLineRouteConfigured(host, mode)) return '未关联 DSH Remote';
      if (account == null || !account.signedIn) return '先登录 DSH Remote';
      final relayHost = account.hostById(host.relayHostId!.trim());
      if (relayHost == null) return '账号里没有这台电脑';
      if (!relayHost.online) return '电脑不在线';
      return '走 DSH Remote 账号的中继';
    case ServiceLineRouteMode.ipv6:
      return serviceLineRouteConfigured(host, mode) ? '需要路由器放行' : '未配置';
    case ServiceLineRouteMode.https:
      return serviceLineRouteConfigured(host, mode) ? parseServiceLineUri(host.serviceUrl)?.host ?? '' : '未配置';
    case ServiceLineRouteMode.zeroNews:
      return serviceLineRouteConfigured(host, mode) ? '1 Mbps · 兜底' : '未配置';
  }
}
