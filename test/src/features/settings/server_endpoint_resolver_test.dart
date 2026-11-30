import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';

void main() {
  group('serverUrlIsReachable', () {
    const lan = 'http://192.168.1.100:4567';
    const about =
        '{"data":{"aboutServer":{"name":"Suwayomi-Server","version":"v2"}}}';

    test('confirms a Suwayomi server through the auth-exempt aboutServer', () async {
      late http.Request seen;
      final client = MockClient((request) async {
        seen = request;
        return http.Response(about, 200);
      });
      expect(
        await serverUrlIsReachable(
          lan,
          client: client,
          customHeaders: {'X-Proxy': 'yes', 'Authorization': 'leak'},
        ),
        isTrue,
      );
      expect(seen.method, 'POST');
      expect(seen.url.toString(), '$lan/api/graphql');
      expect(jsonDecode(seen.body)['query'], contains('aboutServer'));
      expect(seen.headers['X-Proxy'], 'yes');
      expect(seen.headers.containsKey('Authorization'), isFalse);
    });

    test('rejects another device answering on the same private address', () async {
      final router = MockClient(
        (_) async => http.Response('<html>Router login</html>', 200),
      );
      expect(await serverUrlIsReachable(lan, client: router), isFalse);

      final otherApi = MockClient(
        (_) async => http.Response('{"data":{"something":1}}', 200),
      );
      expect(await serverUrlIsReachable(lan, client: otherApi), isFalse);
    });

    test('accepts a Basic challenge, which hides the server identity', () async {
      final client = MockClient(
        (_) async => http.Response(
          '',
          401,
          headers: {'www-authenticate': 'Basic realm="Suwayomi"'},
        ),
      );
      expect(await serverUrlIsReachable(lan, client: client), isTrue);
    });

    test('treats connection failures and timeouts as unreachable', () async {
      final failing = MockClient(
        (_) async => throw http.ClientException('No route to host'),
      );
      expect(await serverUrlIsReachable(lan, client: failing), isFalse);

      final hanging = MockClient((_) => Completer<http.Response>().future);
      expect(
        await serverUrlIsReachable(
          lan,
          client: hanging,
          timeout: const Duration(milliseconds: 20),
        ),
        isFalse,
      );
    });
  });

  group('selectServerUrl', () {
    const external = 'https://suwayomi.example.com';
    const lan = 'http://192.168.1.100:4567';

    test('prefers a reachable LAN URL, else falls back to the external URL', () async {
      expect(
        await selectServerUrl(
          externalUrl: external,
          lanUrl: null,
          isReachable: (_) async => throw StateError('should not probe'),
        ),
        external,
      );
      expect(
        await selectServerUrl(
          externalUrl: external,
          lanUrl: lan,
          isReachable: (url) async => url == lan,
        ),
        lan,
      );
      expect(
        await selectServerUrl(
          externalUrl: external,
          lanUrl: lan,
          isReachable: (_) async => false,
        ),
        external,
      );

      // The fallback normalises the LAN URL before probing it.
      var probed = '';
      await selectServerUrl(
        externalUrl: external,
        lanUrl: '$lan/',
        isReachable: (url) async {
          probed = url;
          return false;
        },
      );
      expect(probed, lan);
    });
  });

  group('lanMayBeReachable', () {
    test('cellular alone cannot reach a LAN address', () {
      expect(lanMayBeReachable([ConnectivityResult.mobile]), isFalse);
      expect(lanMayBeReachable([ConnectivityResult.none]), isFalse);
    });

    test('Wi-Fi, Ethernet, a VPN or an unknown state keep the probe', () {
      expect(lanMayBeReachable([ConnectivityResult.wifi]), isTrue);
      expect(lanMayBeReachable([ConnectivityResult.ethernet]), isTrue);
      expect(
        lanMayBeReachable([ConnectivityResult.mobile, ConnectivityResult.vpn]),
        isTrue,
      );
      expect(lanMayBeReachable(const []), isTrue);
    });
  });
}
