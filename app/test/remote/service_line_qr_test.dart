import 'package:dsh_app/remote/service/service_line_qr.dart';
import 'package:dsh_app/remote/ssh/ssh_host_config.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ServiceLineOffer', () {
    test('reads a dshgo service QR and strips the login token from the base', () {
      final offer = ServiceLineOffer.tryParse(
        'dshgo://service?url=https%3A%2F%2Fabc.hn.takin.cc%2F&token=tok-1&name=%E5%AE%B6%E9%87%8C%E7%9A%84%20Mac',
      );
      expect(offer, isNotNull);
      expect(offer!.baseUri.toString(), 'https://abc.hn.takin.cc');
      expect(offer.token, 'tok-1');
      expect(offer.name, '家里的 Mac');
    });

    test('reads a DSH Web https link carrying ?token=', () {
      final offer = ServiceLineOffer.tryParse('https://abc.hn.takin.cc/?token=tok-2&name=Mac');
      expect(offer, isNotNull);
      expect(offer!.baseUri.toString(), 'https://abc.hn.takin.cc');
      expect(offer.token, 'tok-2');
      expect(offer.name, 'Mac');
    });

    test('rejects plain http outside loopback (the token must not travel in clear text)', () {
      expect(ServiceLineOffer.tryParse('http://abc.example.com/?token=tok-3'), isNull);
      expect(ServiceLineOffer.tryParse('dshgo://service?url=http%3A%2F%2Fabc.example.com&token=tok-3'), isNull);
    });

    test('keeps loopback http available for local debugging', () {
      final offer = ServiceLineOffer.tryParse('http://127.0.0.1:53691/?token=tok-4');
      expect(offer, isNotNull);
      expect(offer!.baseUri.toString(), 'http://127.0.0.1:53691');
    });

    test('reads an optional same-Wi-Fi LAN address from the QR', () {
      final offer = ServiceLineOffer.tryParse(
        'dshgo://service?url=https%3A%2F%2Fabc.hn.takin.cc&token=tok-5&name=Mac&lan=http%3A%2F%2F192.168.3.160%3A53691%2F',
      );
      expect(offer, isNotNull);
      expect(offer!.lanUri.toString(), 'http://192.168.3.160:53691');
      expect(offer.baseUri.toString(), 'https://abc.hn.takin.cc');
    });

    test('ignores a malformed LAN address but keeps the public line', () {
      final offer = ServiceLineOffer.tryParse(
        'dshgo://service?url=https%3A%2F%2Fabc.hn.takin.cc&token=tok-6&lan=ftp%3A%2F%2F192.168.3.160',
      );
      expect(offer, isNotNull);
      expect(offer!.lanUri, isNull);
    });

    test('reads an optional IPv6 direct address from the QR', () {
      final offer = ServiceLineOffer.tryParse(
        'dshgo://service?url=https%3A%2F%2Fabc.hn.takin.cc&token=tok-6&ipv6=http%3A%2F%2F%5B2409%3A8a20%3A%3A1%5D%3A53692',
      );
      expect(offer, isNotNull);
      expect(offer!.ipv6Uri.toString(), 'http://[2409:8a20::1]:53692');
    });

    test('does not turn unrelated QR codes into service offers', () {
      expect(ServiceLineOffer.tryParse('https://example.com/'), isNull);
      expect(ServiceLineOffer.tryParse('dshgo://pair?code=abc'), isNull);
      expect(ServiceLineOffer.tryParse('hello'), isNull);
    });
  });

  group('serviceLineMatchesOffer', () {
    final offer = ServiceLineOffer.tryParse(
      'dshgo://service?url=https%3A%2F%2Fnew.trycloudflare.com&token=tok&lan=http%3A%2F%2F192.168.1.20%3A53691',
    )!;
    SshHostConfig host(String hostName, {String? serviceUrl, String? lan}) => SshHostConfig(
      id: 'ssh-1',
      name: 'AL.local',
      host: hostName,
      user: 'web',
      serviceUrl: serviceUrl,
      serviceLanUrl: lan,
    );

    test('matches another tunnel address of the same computer by its LAN route', () {
      final old = host(
        'old.trycloudflare.com',
        serviceUrl: 'https://old.trycloudflare.com',
        lan: 'http://192.168.1.20:53691',
      );
      expect(serviceLineMatchesOffer(old, offer), isTrue);
    });

    test('matches the same host name or the same base URL', () {
      expect(
        serviceLineMatchesOffer(host('new.trycloudflare.com', serviceUrl: 'https://other.example'), offer),
        isTrue,
      );
      expect(
        serviceLineMatchesOffer(host('other.example', serviceUrl: 'https://new.trycloudflare.com'), offer),
        isTrue,
      );
    });

    test('a shared name or another address is a different computer', () {
      final other = host('other.example', serviceUrl: 'https://other.example', lan: 'http://192.168.1.21:53691');
      expect(serviceLineMatchesOffer(other, offer), isFalse);
      expect(serviceLineMatchesOffer(host('new.trycloudflare.com', serviceUrl: null), offer), isFalse);
    });
  });
}
