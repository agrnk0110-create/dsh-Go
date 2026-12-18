import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/service_line_route.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';

/// 服务商线路（ZeroNews 等）的线路选择。
class ServiceLineRoutePage extends ConsumerWidget {
  const ServiceLineRoutePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(serviceLineRouteModeProvider).value ?? ServiceLineRouteMode.auto;
    return AppPage.list(
      title: '线路选择',
      subtitle: const Text('手动选择服务商线路的走法，或交给自动测速'),
      children: [
        SettingsSection(
          footer: const Text('切换后回到主机列表，点一下这台主机重新连接即可生效。'),
          children: [
            for (final mode in ServiceLineRouteMode.values)
              SettingsTile(
                key: ValueKey('service-line-route-${mode.name}'),
                title: serviceLineRouteModeLabel(mode),
                subtitle: serviceLineRouteModeHint(mode),
                trailing: SizedBox.square(
                  dimension: 32,
                  child: Icon(current == mode ? AppIcons.radioOn : AppIcons.radioOff, size: 24),
                ),
                onTap: () async {
                  await writeServiceLineRouteMode(mode);
                  ref.invalidate(serviceLineRouteModeProvider);
                },
              ),
          ],
        ),
      ],
    );
  }
}
