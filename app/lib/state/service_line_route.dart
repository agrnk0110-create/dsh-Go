import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How a service-line host (ZeroNews and friends) picks its transport.
enum ServiceLineRouteMode { auto, lan, relay, ipv6, https, zeroNews }

const _key = 'serviceLine.routeMode';

String serviceLineRouteModeLabel(ServiceLineRouteMode mode) => switch (mode) {
  ServiceLineRouteMode.auto => '自动',
  ServiceLineRouteMode.lan => '只走局域网',
  ServiceLineRouteMode.relay => '只走 DSH Remote 中继',
  ServiceLineRouteMode.ipv6 => '只走 IPv6',
  ServiceLineRouteMode.https => '只走 Tailscale 隧道',
  ServiceLineRouteMode.zeroNews => '只走 ZeroNews',
};

String serviceLineRouteModeHint(ServiceLineRouteMode mode) => switch (mode) {
  ServiceLineRouteMode.auto => 'Wi‑Fi 先局域网 → DSH Remote 中继 → IPv6 → HTTPS；5G 从中继开始',
  ServiceLineRouteMode.lan => '只在当前 Wi-Fi 下使用局域网地址',
  ServiceLineRouteMode.relay => '经已登录的 DSH Remote 账号走它自带的中继（端到端加密）',
  ServiceLineRouteMode.ipv6 => '只用 IPv6 直连（需要路由器放行）',
  ServiceLineRouteMode.https => '只走 Tailscale Funnel 等 HTTPS 线路',
  ServiceLineRouteMode.zeroNews => '只走 ZeroNews HTTPS 线路（需在电脑插件里配好备用地址）',
};

Future<ServiceLineRouteMode> readServiceLineRouteMode() async {
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_key);
  for (final mode in ServiceLineRouteMode.values) {
    if (mode.name == raw) return mode;
  }
  return ServiceLineRouteMode.auto;
}

Future<void> writeServiceLineRouteMode(ServiceLineRouteMode mode) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_key, mode.name);
}

final serviceLineRouteModeProvider = FutureProvider<ServiceLineRouteMode>((ref) => readServiceLineRouteMode());
