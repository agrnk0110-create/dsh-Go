// The host-side service-line sync route (`GET /dsh-go/v1/service-line`)
// against a fake Host over real HTTP: the happy path (addresses and the
// live launch token), a host without the plugin (404), an unconfigured
// service line (503), and a malformed body.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dsh_client/dsh_client.dart';
import 'package:test/test.dart';

class _Host {
  _Host._(this._server);

  static const token = 'launch-token';
  static const cookie = 'dsh-auth-k1';

  static Future<_Host> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final host = _Host._(server);
    server.listen((request) => unawaited(host._handle(request)));
    return host;
  }

  final HttpServer _server;
  Uri get baseUri => Uri.parse('http://127.0.0.1:${_server.port}');

  int status = 200;
  Object? answer = {
    'ok': true,
    'version': 1,
    'name': 'AL.local',
    'url': 'https://mac.example.ts.net:8443/',
    'token': 'live-token',
    'ipv6Url': 'http://[2409:0:0:0:807:9317:f3c0:e21c]:53692',
    'lanUrl': 'http://192.168.3.160:53691',
    'zeroNewsUrl': 'https://zero.example.hn.takin.cc',
  };
  final paths = <String>[];

  Future<void> close() => _server.close(force: true);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    final path = request.uri.path;
    if (path == '/' && request.uri.queryParameters['token'] == token) {
      response
        ..statusCode = 303
        ..headers.set('location', './')
        ..headers.add('set-cookie', '$cookie=v1.sig; Path=/; HttpOnly');
      await response.close();
      return;
    }
    final hasCookie = request.headers.value(HttpHeaders.cookieHeader)?.contains('$cookie=v1.sig') ?? false;
    if (!hasCookie) {
      response.statusCode = 401;
      await response.close();
      return;
    }
    paths.add(path);
    if (path != dshGoServiceLinePath) {
      response.statusCode = 404;
      await response.close();
      return;
    }
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    if (answer is String) {
      response.write(answer);
    } else if (answer != null) {
      response.write(jsonEncode(answer));
    }
    await response.close();
  }
}

void main() {
  late _Host host;
  late DshClient client;

  setUp(() async {
    host = await _Host.start();
    client = await DshClient.connect(baseUri: host.baseUri, token: _Host.token, startMux: false);
  });

  tearDown(() async {
    await client.close();
    await host.close();
  });

  test('answers the live service-line addresses and launch token', () async {
    final sync = (await client.fetchServiceLine())!;
    expect(sync.name, 'AL.local');
    expect(sync.url, 'https://mac.example.ts.net:8443/');
    expect(sync.token, 'live-token');
    expect(sync.ipv6Url, contains('[2409:'));
    expect(sync.lanUrl, 'http://192.168.3.160:53691');
    expect(sync.zeroNewsUrl, 'https://zero.example.hn.takin.cc');
    expect(host.paths, [dshGoServiceLinePath]);
  });

  test('a host without the route (404) reads null', () async {
    host.status = 404;
    expect(await client.fetchServiceLine(), isNull);
  });

  test('an unconfigured service line (503) reads null', () async {
    host.status = 503;
    host.answer = {'ok': false, 'error': 'service-line-not-configured'};
    expect(await client.fetchServiceLine(), isNull);
  });

  test('a malformed body reads null', () async {
    host.answer = 'not json';
    expect(await client.fetchServiceLine(), isNull);
  });

  test('empty fields are dropped to null', () async {
    host.answer = {'ok': true, 'url': 'https://a.example', 'token': ' ', 'zeroNewsUrl': ''};
    final sync = (await client.fetchServiceLine())!;
    expect(sync.url, 'https://a.example');
    expect(sync.token, isNull);
    expect(sync.zeroNewsUrl, isNull);
    expect(sync.isEmpty, isFalse);
  });
}
