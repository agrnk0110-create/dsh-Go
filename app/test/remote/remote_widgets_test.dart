// Interaction: switching hosts from the sheet (with the first-use host-key
// check), relay trust, saving an SSH host, and going back to 本机.

import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:dsh_app/state/android_features.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/remote/secret_store.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/service_line_route.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/ui/remote/agent_backend_section.dart';
import 'package:dsh_app/ui/remote/host_switcher.dart';
import 'package:dsh_app/ui/remote/remote_screen.dart';
import 'package:dsh_app/ui/remote/ssh_host_form.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import 'support/fake_relay.dart';
import 'support/fake_ssh.dart';

const _unpinned = SshHostConfig(id: 'ssh-lab', name: '实验室服务器', host: 'lab.example.com', user: 'root');

void main() {
  late MemorySecretStore secrets;
  late FakeSshServer server;
  late FakeRelayBackend relay;
  HostLinkStatus linkStatus = HostLinkStatus.idle;

  setUp(() {
    linkStatus = HostLinkStatus.idle;
    secrets = MemorySecretStore();
    server = FakeSshServer();
    relay = FakeRelayBackend(
      user: sampleRelayUser,
      hosts: const [
        RelayHost(
          id: 'mac',
          name: '家里的 Mac',
          online: true,
          platform: 'darwin',
          fingerprint: '3F2A 9C41 07BE',
          trust: RelayTrust.unpinned,
        ),
      ],
    );
    SharedPreferences.setMockInitialValues({
      HostsController.prefsKey: jsonEncode([sampleSsh.toJson(), _unpinned.toJson()]),
    });
  });

  List<Override> overrides() => [
    secretStoreProvider.overrideWithValue(secrets),
    networkKicksProvider.overrideWithValue(const Stream.empty()),
    relayBackendProvider.overrideWithValue(relay),
    sshTransportFactoryProvider.overrideWithValue(server.connect),
    // Keep links idle: these tests are about the UI, not connecting.
    hostLinkStatusProvider.overrideWith((ref, host) => Stream.value(linkStatus)),
    urlOpenerProvider.overrideWithValue((_) async => true),
    localRuntimeProvider.overrideWith(() => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus))),
  ];

  Future<ProviderContainer> pump(WidgetTester tester, Widget home, {List<Override> extra = const []}) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(goldenApp(home: home, brightness: Brightness.light, overrides: [...overrides(), ...extra]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  }

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> frames(WidgetTester tester, [int n = 8]) async {
    for (var i = 0; i < n; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('expired relay login offers 重新登录 even after account sign-out', (tester) async {
    relay.user = null;
    linkStatus = const HostLinkStatus(
      HostLinkPhase.failed,
      error: HostLinkError(HostLinkErrorKind.notLoggedIn, '登录已失效'),
    );
    SharedPreferences.setMockInitialValues({ActiveHostController.prefsKey: const HostRef.relay('mac').encode()});
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    expect(find.text('重新登录'), findsOneWidget);
    expect(find.text('登录 DSH Remote'), findsOneWidget);
  });

  testWidgets('signed-out card offers one button per sign-in provider, GitHub first', (tester) async {
    relay.user = null;
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    for (final provider in ['GitHub', '知乎', 'Google']) {
      expect(find.widgetWithText(FilledButton, '使用 $provider 登录'), findsOneWidget);
    }
    expect(tester.getTopLeft(find.text('使用 GitHub 登录')).dy, lessThan(tester.getTopLeft(find.text('使用 知乎 登录')).dy));
    await tester.tap(find.text('使用 GitHub 登录'));
    await tester.pump();
    expect(relay.loginProviderIds, ['github']);
    // Let the flow finish so nothing keeps the controller alive after teardown.
    relay.pendingLogin!.complete(sampleRelayUser);
    await frames(tester, 4);
    expect(relay.user?.provider, 'github');
  });

  testWidgets('host-list failure shows retry rather than the empty account copy', (tester) async {
    relay.listError = StateError('raw server error');
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    expect(find.text('没能获取主机列表 · 轻点重试'), findsOneWidget);
    expect(find.text('还没有主机'), findsNothing);
    expect(find.textContaining('raw server'), findsNothing);
  });

  testWidgets('remote rows announce selection and align their status right edges', (tester) async {
    final semantics = tester.ensureSemantics();
    relay.hosts = [sampleRelayHosts.first, const RelayHost(id: 'second', name: '另一台主机', online: true)];
    SharedPreferences.setMockInitialValues({ActiveHostController.prefsKey: const HostRef.relay('mac').encode()});
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('remote-row-mac'))).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('remote-row-second'))).flagsCollection.isSelected,
      isNot(Tristate.isTrue),
    );
    final first = tester.getRect(find.byKey(const ValueKey('remote-status-mac')));
    final second = tester.getRect(find.byKey(const ValueKey('remote-status-second')));
    expect(first.right, closeTo(second.right, 0.1));
    semantics.dispose();
  });

  testWidgets('the signed-in account sits on top, on its own, above its hosts', (tester) async {
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    final account = find.byKey(const ValueKey('remote-account'));
    expect(account, findsOneWidget);
    expect(find.descendant(of: account, matching: find.text('退出')), findsOneWidget);
    expect(find.descendant(of: account, matching: find.text('家里的 Mac')), findsNothing);
    expect(tester.getRect(account).bottom, lessThan(tester.getTopLeft(find.text('家里的 Mac')).dy));
    expect(find.byTooltip('刷新主机列表'), findsOneWidget, reason: 'refresh lives in the bar now');
  });

  testWidgets('an offline host is checked again when tapped, then used once it is online', (tester) async {
    relay.hosts = [
      const RelayHost(
        id: 'nas',
        name: '书房 NAS',
        online: false,
        fingerprint: 'A1B2 C3D4 E5F6',
        trust: RelayTrust.unpinned,
      ),
    ];
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    await tester.tap(find.text('书房 NAS'));
    await frames(tester);
    expect(find.text(appL10n.remoteHostOfflineHint('书房 NAS')), findsOneWidget);
    relay.hosts = [
      const RelayHost(
        id: 'nas',
        name: '书房 NAS',
        online: true,
        fingerprint: 'A1B2 C3D4 E5F6',
        trust: RelayTrust.unpinned,
      ),
    ];
    await tester.tap(find.text('书房 NAS'));
    await frames(tester);
    expect(find.text('信任这台主机？'), findsOneWidget);
  });

  testWidgets('host switcher exposes the active row as selected', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, const _Launcher());
    await openSheet(tester);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('host-row-local-local'))).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    semantics.dispose();
  });

  testWidgets('host switcher hides the Agent engine group unless enabled in settings', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final c = await pump(tester, const _Launcher());
    await openSheet(tester);
    expect(find.byType(AgentBackendSection), findsNothing, reason: 'off by default');

    Navigator.of(tester.element(find.byType(HostSheet))).pop();
    await frames(tester);
    unawaited(c.read(settingsProvider.notifier).setHostSheetAgentEngine(true));
    await frames(tester);
    await openSheet(tester);
    expect(find.byType(AgentBackendSection), findsOneWidget);

    unawaited(c.read(settingsProvider.notifier).setHostSheetAgentEngine(false));
    await frames(tester);
    expect(find.byType(AgentBackendSection), findsNothing);
  });

  testWidgets('host switcher folds a linked DSH Remote host into its service-line host', (tester) async {
    final merged = sampleSsh.copyWith(serviceUrl: 'https://svc.example', relayHostId: () => 'mac');
    SharedPreferences.setMockInitialValues({
      HostsController.prefsKey: jsonEncode([merged.toJson()]),
    });
    await pump(tester, const _Launcher());
    await openSheet(tester);
    await frames(tester, 4);

    expect(find.byKey(const ValueKey('host-row-ssh-ssh-test')), findsOneWidget);
    expect(find.byKey(const ValueKey('host-row-relay-mac')), findsNothing);
    expect(find.text('家里的 Mac'), findsNothing);
  });

  testWidgets('a service-line host without a matching hostId keeps the separate DSH Remote row', (tester) async {
    final unlinked = sampleSsh.copyWith(serviceUrl: 'https://svc.example');
    SharedPreferences.setMockInitialValues({
      HostsController.prefsKey: jsonEncode([unlinked.toJson()]),
    });
    await pump(tester, const _Launcher());
    await openSheet(tester);
    await frames(tester, 4);

    expect(find.byKey(const ValueKey('host-row-ssh-ssh-test')), findsOneWidget);
    expect(find.byKey(const ValueKey('host-row-relay-mac')), findsOneWidget);
    expect(find.text('家里的 Mac'), findsOneWidget);
  });

  testWidgets('a linked service-line host takes the DSH Remote row instead of showing twice', (tester) async {
    final merged = sampleSsh.copyWith(serviceUrl: 'https://svc.example', relayHostId: () => 'mac');
    SharedPreferences.setMockInitialValues({
      HostsController.prefsKey: jsonEncode([merged.toJson()]),
    });
    await pump(tester, const RemoteScreen());
    await frames(tester, 8);

    expect(find.text('服务商线路'), findsNothing);
    expect(find.text(sampleSsh.address), findsNothing);
    expect(find.text('家里的 Mac'), findsNothing);
    expect(find.text('电脑'), findsOneWidget);
    expect(find.byKey(const ValueKey('remote-row-ssh-test')), findsOneWidget);
    expect(find.byKey(const ValueKey('remote-row-mac')), findsNothing);
  });

  testWidgets('a service-line host picks its route inside network details, not on the page', (tester) async {
    final service = sampleSsh.copyWith(
      serviceUrl: 'https://mac.tail345791.ts.net:8443/',
      serviceLanUrl: 'http://192.168.1.20:8080/',
      serviceIpv6Url: 'http://[2001:db8::1]:8080/',
      relayHostId: () => 'mac',
    );
    SharedPreferences.setMockInitialValues({
      HostsController.prefsKey: jsonEncode([service.toJson()]),
      ActiveHostController.prefsKey: const HostRef.ssh('ssh-test').encode(),
    });
    linkStatus = const HostLinkStatus(HostLinkPhase.connected, route: 'IPv6 直连');
    await pump(tester, const RemoteScreen(), extra: [hostLinkProvider.overrideWith((ref, host) => null)]);
    await frames(tester, 8);

    expect(find.text('服务商线路'), findsNothing);
    expect(find.text('Tailscale Funnel'), findsNothing);
    expect(find.byKey(const ValueKey('remote-ipv6-direct')), findsNothing);
    expect(find.text('已连接 · IPv6 直连'), findsOneWidget);

    final entry = find.byKey(const ValueKey('remote-network-ssh-test'));
    await tester.ensureVisible(entry);
    await tester.tap(entry);
    await frames(tester);
    expect(find.text('线路'), findsOneWidget);
    expect(find.byKey(const ValueKey('network-route-auto')), findsOneWidget);
    expect(find.byKey(const ValueKey('network-route-ipv6')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('network-route-lan')));
    await frames(tester);
    expect(await readServiceLineRouteMode(), ServiceLineRouteMode.lan);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the host switcher does not repeat a provider name under the host', (tester) async {
    final service = sampleSsh.copyWith(serviceUrl: 'https://mac.tail345791.ts.net:8443/');
    SharedPreferences.setMockInitialValues({
      HostsController.prefsKey: jsonEncode([service.toJson()]),
    });
    await pump(tester, const _Launcher());
    await openSheet(tester);
    await frames(tester, 4);

    expect(find.byKey(ValueKey('host-row-ssh-${sampleSsh.id}')), findsOneWidget);
    expect(find.text('Tailscale Funnel'), findsNothing);
  });

  testWidgets('picking a host with a pinned key switches right away', (tester) async {
    final c = await pump(tester, const _Launcher());
    await openSheet(tester);
    await tester.tap(find.text('电脑'));
    await frames(tester);
    expect(c.read(activeHostProvider), HostRef.ssh(sampleSsh.id));
    expect(find.text('切换主机'), findsNothing, reason: 'sheet closed');
  });

  testWidgets('first use of an SSH host asks to trust its key, then pins it', (tester) async {
    final c = await pump(tester, const _Launcher());
    await openSheet(tester);
    await tester.tap(find.text('实验室服务器'));
    await frames(tester);
    expect(find.text('信任这台主机？'), findsOneWidget);
    expect(find.text(server.hostKey.fingerprint), findsOneWidget);
    await tester.tap(find.text('信任并连接'));
    await frames(tester);
    expect(c.read(hostsProvider).sshById('ssh-lab')!.hostKeyFingerprint, server.hostKey.fingerprint);
    expect(c.read(activeHostProvider), const HostRef.ssh('ssh-lab'));
  });

  testWidgets('declining the key keeps the current host', (tester) async {
    final c = await pump(tester, const _Launcher());
    await openSheet(tester);
    await tester.tap(find.text('实验室服务器'));
    await frames(tester);
    await tester.tap(find.text('取消'));
    await frames(tester);
    expect(c.read(activeHostProvider), HostRef.local);
    expect(c.read(hostsProvider).sshById('ssh-lab')!.hostKeyFingerprint, isNull);
  });

  testWidgets('a relay host seen for the first time is confirmed by fingerprint', (tester) async {
    final c = await pump(tester, const _Launcher());
    await c.read(relayAccountProvider.future);
    await openSheet(tester);
    await tester.tap(find.text('家里的 Mac'));
    await frames(tester);
    expect(find.text('信任这台主机？'), findsOneWidget);
    expect(find.text('3F2A 9C41 07BE'), findsOneWidget);
    await tester.tap(find.text('信任并连接'));
    await frames(tester);
    expect(relay.approved, {'mac'});
    expect(c.read(activeHostProvider), const HostRef.relay('mac'));
  });

  testWidgets('self-hosted server: email + password sign-in switches the server', (tester) async {
    relay.user = null;
    final c = await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    await tester.tap(find.text('自建服务端 · 邮箱登录'));
    await frames(tester);
    await tester.enterText(find.byType(TextField).at(0), 'remote.example.com');
    await tester.enterText(find.byType(TextField).at(1), 'me@example.com');
    await tester.enterText(find.byType(TextField).at(2), 'pw');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await frames(tester);
    expect(relay.passwordLogins, [('me@example.com', 'pw')]);
    expect(c.read(relayServerProvider), 'https://remote.example.com');
    expect(find.text('自建服务器'), findsNothing, reason: 'sheet closed');
  });

  testWidgets('self-hosted server: a bad address is explained, nothing is sent', (tester) async {
    relay.user = null;
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    await tester.tap(find.text('自建服务端 · 邮箱登录'));
    await frames(tester);
    await tester.enterText(find.byType(TextField).at(0), 'http://public.example.com');
    await tester.enterText(find.byType(TextField).at(1), 'me@example.com');
    await tester.enterText(find.byType(TextField).at(2), 'pw');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await frames(tester);
    expect(find.textContaining('服务器地址无效'), findsOneWidget);
    expect(relay.passwordLogins, isEmpty);
  });

  group('where the password is kept', () {
    final zh = lookupL10n(AppLocale.zhCN);
    Future<void> form(WidgetTester tester, String os) async {
      usePhoneSurface(tester);
      tester.view.physicalSize = const Size(390 * 2, 2400 * 2);
      await tester.pumpWidget(
        goldenApp(
          home: const SshHostFormPage(),
          brightness: Brightness.light,
          overrides: [...overrides(), operatingSystemProvider.overrideWithValue(os)],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('on HarmonyOS names no Android', (tester) async {
      await form(tester, 'ohos');
      expect(find.text(zh.harmonyPasswordStorageHelp), findsOneWidget);
      expect(find.textContaining('Android'), findsNothing);
    });

    testWidgets('on Android as ever', (tester) async {
      await form(tester, 'android');
      expect(find.text(zh.remotePasswordStorageHelp), findsOneWidget);
    });
  });

  testWidgets('saving a new SSH host keeps the password out of preferences', (tester) async {
    final c = await pump(tester, const SshHostFormPage());
    await tester.enterText(find.byType(TextField).at(0), '书房电脑');
    await tester.enterText(find.byType(TextField).at(1), '10.0.0.8');
    await tester.enterText(find.byType(TextField).at(2), 'me');
    await tester.enterText(find.byType(TextField).at(4), 's3cret');
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
    await frames(tester);
    await tester.tap(find.text('保存'));
    await frames(tester);
    final saved = c.read(hostsProvider).ssh.firstWhere((h) => h.name == '书房电脑');
    expect(saved.host, '10.0.0.8');
    expect(saved.user, 'me');
    expect(saved.launchCommand, 'dsh web');
    expect(secrets.values[SshSecrets.passwordKey(saved.id)], 's3cret');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(HostsController.prefsKey), isNot(contains('s3cret')));
  });

  testWidgets('moving a host to another address drops its pinned key', (tester) async {
    secrets.values[SshSecrets.passwordKey(sampleSsh.id)] = 'pw';
    final c = await pump(tester, const SshHostFormPage(existing: sampleSsh));
    await frames(tester, 3);
    await tester.enterText(find.byType(TextField).at(1), '10.0.0.99');
    await tester.pump();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
    await frames(tester);
    expect(find.text(sampleSsh.hostKeyFingerprint!), findsNothing);
    expect(find.textContaining('还没有确认'), findsOneWidget);
    await tester.tap(find.text('保存'));
    await frames(tester);
    final saved = c.read(hostsProvider).sshById(sampleSsh.id)!;
    expect(saved.host, '10.0.0.99');
    expect(saved.hostKeyFingerprint, isNull);
    expect(secrets.values[SshSecrets.passwordKey(sampleSsh.id)], 'pw', reason: 'stored secret loaded and kept');
  });

  testWidgets('the form keys sit on a solid bar: nothing scrolls through', (tester) async {
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(home: const SshHostFormPage(), brightness: Brightness.dark, overrides: overrides()),
    );
    await frames(tester);
    for (final label in ['测试连接', '保存']) {
      final key = tester.getRect(
        find.ancestor(of: find.text(label), matching: find.byWidgetPredicate((w) => w is ButtonStyleButton)),
      );
      final solid = find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is ColoredBox && w.color.a == 1),
      );
      expect(
        solid
            .evaluate()
            .map((e) => tester.getRect(find.byWidget(e.widget)))
            .where((r) => r.contains(key.topLeft) && r.contains(key.bottomRight)),
        isNotEmpty,
        reason: label,
      );
    }
  });

  testWidgets('the form explains what is missing', (tester) async {
    await pump(tester, const SshHostFormPage());
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -2000));
    await frames(tester);
    await tester.tap(find.text('保存'));
    await frames(tester);
    expect(find.text('填写主机地址（IP 或域名）'), findsOneWidget, reason: 'shown under the field it is about');
  });

  testWidgets('切回本机 from the remote page', (tester) async {
    SharedPreferences.setMockInitialValues({
      HostsController.prefsKey: jsonEncode([sampleSsh.toJson()]),
      ActiveHostController.prefsKey: HostRef.ssh(sampleSsh.id).encode(),
    });
    final c = await pump(tester, const RemoteScreen());
    await frames(tester, 3);
    expect(c.read(activeHostProvider), HostRef.ssh(sampleSsh.id));
    await tester.tap(find.text('切回本机'));
    await tester.pump();
    expect(c.read(activeHostProvider), HostRef.local);
  });

  testWidgets('offline relay host exposes remove button, confirms, and revokes membership', (tester) async {
    relay.hosts = [
      const RelayHost(id: 'mac', name: '家里的 Mac', online: true, platform: 'darwin'),
      const RelayHost(id: 'stale-nas', name: '旧 NAS', online: false, platform: 'linux'),
    ];
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);

    // Online host has no remove button; offline host shows one aligned cleanly on the row.
    expect(find.byKey(const ValueKey('remote-remove-mac')), findsNothing);
    expect(find.byKey(const ValueKey('remote-remove-stale-nas')), findsOneWidget);
    final onlineRect = tester.getRect(find.byKey(const ValueKey('remote-status-mac')));
    final offlineRect = tester.getRect(find.byKey(const ValueKey('remote-status-stale-nas')));
    expect(onlineRect.right, closeTo(offlineRect.right, 0.1));

    await tester.tap(find.byKey(const ValueKey('remote-remove-stale-nas')));
    await frames(tester, 3);
    expect(find.text('移除「旧 NAS」？'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '移除'));
    await frames(tester, 4);
    expect(relay.removedHosts, ['stale-nas']);
    expect(find.byKey(const ValueKey('remote-row-stale-nas')), findsNothing);
    expect(find.text('已移除「旧 NAS」'), findsOneWidget);
  });

  testWidgets('offline relay host removal surfaces unsupported server error with web console shortcut', (tester) async {
    relay.hosts = [const RelayHost(id: 'stale-nas', name: '旧 NAS', online: false, platform: 'linux')];
    relay.removeError = const HostLinkError(HostLinkErrorKind.unavailable, '当前服务器暂不支持直接移除设备，请前往网页控制台管理');
    await pump(tester, const RemoteScreen());
    await frames(tester, 3);

    await tester.tap(find.byKey(const ValueKey('remote-remove-stale-nas')));
    await frames(tester, 3);
    await tester.tap(find.widgetWithText(FilledButton, '移除'));
    await frames(tester, 4);

    // Host stays listed when server refuses; error snackbar offers Web Console shortcut.
    expect(find.byKey(const ValueKey('remote-row-stale-nas')), findsOneWidget);
    expect(find.text('当前服务器暂不支持直接移除设备，请前往网页控制台管理'), findsOneWidget);
    expect(find.text('网页控制台'), findsOneWidget);
  });
}

class _Launcher extends StatelessWidget {
  const _Launcher();

  @override
  Widget build(BuildContext context) {
    return AppBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Center(
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => showHostSheet(context, onManage: () {}),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
  }
}
