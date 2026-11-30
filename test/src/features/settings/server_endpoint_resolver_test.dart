import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tsumiru/src/utils/network/endpoint_selection.dart';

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

    test('bounds the request and its body by one timeout together', () {
      fakeAsync((async) {
        // Headers after 15 ms, then a body that never ends: each step alone
        // stays under the timeout, so only a shared one can stop the probe.
        final client = MockClient.streaming(
          (_, _) => Future.delayed(
            const Duration(milliseconds: 15),
            () => http.StreamedResponse(
              StreamController<List<int>>().stream,
              200,
            ),
          ),
        );
        bool? reachable;
        serverUrlIsReachable(
          lan,
          client: client,
          timeout: const Duration(milliseconds: 20),
        ).then((value) => reachable = value);
        async.elapse(const Duration(milliseconds: 19));
        expect(reachable, isNull);
        async.elapse(const Duration(milliseconds: 1));
        expect(reachable, isFalse);
      });
    });
  });

  group('raceServerUrl', () {
    const external = 'https://suwayomi.example.com';
    const lan = 'http://192.168.1.100:4567';

    /// A probe answering [answer] after [after]; null never answers.
    Future<bool> Function(String) answering(bool? answer, [Duration? after]) =>
        (_) => answer == null
            ? Completer<bool>().future
            : Future.delayed(after ?? Duration.zero, () => answer);

    EndpointRace? settled;
    void race({
      required Future<bool> Function(String) probeLan,
      required Future<bool> Function(String) probeExternal,
      String? lanUrl = lan,
    }) {
      settled = null;
      raceServerUrl(
        externalUrl: external,
        lanUrl: lanUrl,
        probeLan: probeLan,
        probeExternal: probeExternal,
      ).then((value) => settled = value);
    }

    test('uses the external URL without probing when there is no LAN URL', () async {
      final result = await raceServerUrl(
        externalUrl: external,
        lanUrl: null,
        probeLan: (_) => throw StateError('should not probe'),
        probeExternal: (_) => throw StateError('should not probe'),
      );
      expect(result.selected, external);
      expect(result.lanReachable, isNull);
      expect(result.pendingLan, isNull);
    });

    test('probes both at once and prefers a LAN answer within the grace', () {
      fakeAsync((async) {
        final probed = <String>[];
        race(
          probeLan: (url) {
            probed.add(url);
            return answering(true, const Duration(milliseconds: 300))(url);
          },
          probeExternal: (url) {
            probed.add(url);
            return answering(true, const Duration(milliseconds: 50))(url);
          },
        );
        async.flushMicrotasks();
        expect(probed, [lan, external]);
        async.elapse(const Duration(milliseconds: 299));
        expect(settled, isNull);
        async.elapse(const Duration(milliseconds: 1));
        expect(settled!.selected, lan);
        expect(settled!.lanReachable, isTrue);
        expect(settled!.pendingLan, isNull);
      });
    });

    test('takes a confirmed external URL once the LAN misses the grace', () {
      fakeAsync((async) {
        final lateLan = Completer<bool>();
        race(
          probeLan: (_) => lateLan.future,
          probeExternal: answering(true, const Duration(milliseconds: 100)),
        );
        async.elapse(kLanGrace + const Duration(milliseconds: 99));
        expect(settled, isNull);
        async.elapse(const Duration(milliseconds: 1));
        expect(settled!.selected, external);
        expect(settled!.lanReachable, isNull);

        // The LAN probe is handed back so the caller can move to it later.
        bool? late;
        settled!.pendingLan!.then((value) => late = value);
        lateLan.complete(true);
        async.flushMicrotasks();
        expect(late, isTrue);
      });
    });

    test('falls back at once when the LAN probe fails', () {
      fakeAsync((async) {
        race(
          probeLan: answering(false, const Duration(milliseconds: 30)),
          probeExternal: answering(null),
        );
        async.elapse(const Duration(milliseconds: 30));
        expect(settled!.selected, external);
        expect(settled!.lanReachable, isFalse);
        expect(settled!.pendingLan, isNull);
      });
    });

    test('keeps the external URL as the fallback when neither confirms by the deadline', () {
      fakeAsync((async) {
        race(
          probeLan: answering(null),
          // An SSO proxy in front of the external URL rejects the probe.
          probeExternal: answering(false, const Duration(milliseconds: 40)),
        );
        async.elapse(
          kEndpointSelectionDeadline - const Duration(milliseconds: 1),
        );
        expect(settled, isNull);
        async.elapse(const Duration(milliseconds: 1));
        expect(settled!.selected, external);
        expect(settled!.pendingLan, isNotNull);
      });
    });

    test('treats a throwing probe as unreachable', () {
      fakeAsync((async) {
        race(
          probeLan: (_) => Future.error(http.ClientException('No route')),
          probeExternal: answering(null),
        );
        async.flushMicrotasks();
        expect(settled!.selected, external);
        expect(settled!.lanReachable, isFalse);
      });
    });

    test('normalises the LAN URL before probing it', () {
      fakeAsync((async) {
        var probed = '';
        race(
          lanUrl: '$lan/',
          probeLan: (url) {
            probed = url;
            return Future.value(true);
          },
          probeExternal: answering(null),
        );
        async.flushMicrotasks();
        expect(probed, lan);
        expect(settled!.selected, lan);
      });
    });
  });

  group('selectServerEndpoint', () {
    const external = 'https://suwayomi.example.com';
    const lan = 'http://192.168.1.100:4567';

    // flutter_test runs as Android, a platform whose connectivity is trusted.
    Future<(EndpointRace, List<String>)> select(
      List<ConnectivityResult> networks, {
      bool lanUp = true,
    }) async {
      final probed = <String>[];
      final race = await selectServerEndpoint(
        externalUrl: external,
        lanUrl: lan,
        networks: () async => networks,
        probe: (url) async {
          probed.add(url);
          return url == lan ? lanUp : true;
        },
      );
      return (race, probed);
    }

    test('uses only the external URL on mobile data without a VPN', () async {
      final (race, probed) = await select([ConnectivityResult.mobile]);
      expect(race.selected, external);
      expect(race.lanReachable, isFalse);
      expect(probed, isEmpty);
    });

    test('races both URLs on Wi-Fi', () async {
      final (race, probed) = await select([ConnectivityResult.wifi]);
      expect(race.selected, lan);
      expect(probed, unorderedEquals([lan, external]));
    });

    test('races both URLs on mobile data through a VPN', () async {
      final (race, probed) = await select([
        ConnectivityResult.mobile,
        ConnectivityResult.vpn,
      ], lanUp: false);
      expect(race.selected, external);
      expect(race.lanReachable, isFalse);
      expect(probed, unorderedEquals([lan, external]));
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
