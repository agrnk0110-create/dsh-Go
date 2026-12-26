import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How a service-line host (ZeroNews and friends) picks its transport.
enum ServiceLineRouteMode { auto, lan, relay, ipv6, https, zeroNews }

const _key = 'serviceLine.routeMode';

String serviceLineRouteModeLabel(ServiceLineRouteMode mode) => switch (mode) {
  ServiceLineRouteMode.auto => '自动选路',
  ServiceLineRouteMode.lan => '局域网直连',
  ServiceLineRouteMode.relay => 'DSH Remote 中继',
  ServiceLineRouteMode.ipv6 => 'IPv6 直连',
  ServiceLineRouteMode.https => 'Tailscale 隧道',
  ServiceLineRouteMode.zeroNews => 'ZeroNews',
};

/// The short names used in the auto-order chain, so five of them still fit on
/// one line.
String serviceLineRouteShortLabel(ServiceLineRouteMode mode) => switch (mode) {
  ServiceLineRouteMode.auto => '自动',
  ServiceLineRouteMode.lan => '局域网',
  ServiceLineRouteMode.relay => '中继',
  ServiceLineRouteMode.ipv6 => 'IPv6',
  ServiceLineRouteMode.https => 'Tailscale',
  ServiceLineRouteMode.zeroNews => 'ZeroNews',
};

/// The mode behind a route label carried by a connected link, or null when the
/// label isn't a known service-line route.
ServiceLineRouteMode? serviceLineRouteModeForLabel(String? label) {
  if (label == null) return null;
  for (final mode in ServiceLineRouteMode.values) {
    if (serviceLineRouteModeLabel(mode) == label) return mode;
  }
  return null;
}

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
