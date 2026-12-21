/// The DSH Go host's live service-line configuration
/// (`GET /dsh-go/v1/service-line`).
///
/// A Host that has the `dsh-service-line-sync` plugin answers with the
/// current service-line addresses plus the live `dsh web` launch token. A
/// phone that has just connected over one route can then pick up a rotated
/// token or a changed address without scanning a new QR code.
library;

import 'carrier.dart';
import 'connection.dart';
import 'dsh_go_api.dart';
import 'json.dart';
import 'session_api.dart';

const dshGoServiceLinePath = '/dsh-go/v1/service-line';

/// One answer of `GET /dsh-go/v1/service-line`: the host's current
/// service-line addresses and launch token. Null fields are not configured.
class ServiceLineSync {
  const ServiceLineSync({this.name, this.url, this.token, this.ipv6Url, this.lanUrl, this.zeroNewsUrl, this.hostId});

  static ServiceLineSync? fromJson(Object? json) {
    final map = asMap(json);
    if (map == null || map['ok'] != true) return null;
    String? text(String key) {
      final value = asString(map[key])?.trim();
      return (value == null || value.isEmpty) ? null : value;
    }

    return ServiceLineSync(
      name: text('name'),
      url: text('url'),
      token: text('token'),
      ipv6Url: text('ipv6Url'),
      lanUrl: text('lanUrl'),
      zeroNewsUrl: text('zeroNewsUrl'),
      hostId: text('hostId'),
    );
  }

  /// The computer's hostname, as the Host reports it.
  final String? name;

  /// The HTTPS service-line address (the service-line setting's `url`).
  final String? url;

  /// The live `dsh web` launch token; it changes on every restart.
  final String? token;
  final String? ipv6Url;
  final String? lanUrl;
  final String? zeroNewsUrl;

  /// 这台电脑的 DSH Remote 主机 ID（电脑端 `device.json` 的 deviceId）。
  /// App 用它把服务线路与 DSH Remote 账号里的同一台电脑认成一条主机。
  final String? hostId;

  bool get isEmpty =>
      url == null && token == null && ipv6Url == null && lanUrl == null && zeroNewsUrl == null && hostId == null;
}

extension ServiceLineBridgeApi on DshClient {
  DshConnection get _sline => (carrier as DshHttpCarrier).connection;

  /// `GET /dsh-go/v1/service-line`. Null when the carrier cannot reach the
  /// bridge, the Host has no such route (404), or its service line is not
  /// configured yet (503). Best effort: any other refusal also reads null, so
  /// a sync failure never disturbs the connection that just succeeded.
  Future<ServiceLineSync?> fetchServiceLine({Duration timeout = const Duration(seconds: 8)}) async {
    if (!canReachDshGo) return null;
    final response = await _sline.get(dshGoServiceLinePath, timeout: timeout);
    if (response.statusCode != 200) return null;
    return ServiceLineSync.fromJson(tryDecodeJson(response.text));
  }
}
