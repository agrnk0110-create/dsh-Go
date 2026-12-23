import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';

/// Why a link is worth re-checking: the network changed (Wi-Fi ↔ cellular,
/// VPN up/down) or the app came back to the foreground, where the system may
/// have frozen sockets for a while.
enum NetworkKick {
  /// The interfaces changed: sockets bound to the old one are dead and the
  /// route to the host may differ.
  connectivity,

  /// The app is in front again: a socket that still claims connected may have
  /// been frozen while the app was away, so links probe it before trusting it.
  resumed,
}

/// Emits nothing for the initial connectivity state.
Stream<NetworkKick> networkKicks() {
  late final StreamController<NetworkKick> controller;
  StreamSubscription<List<ConnectivityResult>>? connectivity;
  AppLifecycleListener? lifecycle;
  List<ConnectivityResult>? last;

  controller = StreamController<NetworkKick>.broadcast(
    onListen: () {
      try {
        connectivity = Connectivity().onConnectivityChanged.listen((results) {
          final previous = last;
          last = results;
          if (previous == null) return;
          // Coming back online, or switching networks: either way sockets that
          // were bound to the old interface are dead.
          if (!results.contains(ConnectivityResult.none)) controller.add(NetworkKick.connectivity);
        }, onError: (_) {});
      } catch (_) {
        // No plugin (tests, desktop without NetworkManager): resume-only.
      }
      lifecycle = AppLifecycleListener(onResume: () => controller.add(NetworkKick.resumed));
    },
    onCancel: () {
      unawaited(connectivity?.cancel());
      lifecycle?.dispose();
      connectivity = null;
      lifecycle = null;
      last = null;
    },
  );
  return controller.stream;
}
