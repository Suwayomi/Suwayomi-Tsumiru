import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tsumiru/src/utils/network/endpoint_selection.dart';

void main() {
  group('address probe', () {
    const lan = 'http://192.168.1.100:4567';
    const about =
        '{"data":{"aboutServer":{"name":"Suwayomi-Server","version":"v2"}}}';

    test('a server is confirmed by its public about response, without sending credentials', () async {
      late http.Request seen;
      final client = MockClient((request) async {
        seen = request;
        return http.Response(about, 200);
      });
      expect(
        (await probeServer(
          lan,
          client: client,
          customHeaders: {'X-Proxy': 'yes', 'Authorization': 'leak'},
        )).confirmed,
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
      expect((await probeServer(lan, client: router)).confirmed, isFalse);

      final otherApi = MockClient(
        (_) async => http.Response('{"data":{"something":1}}', 200),
      );
      expect((await probeServer(lan, client: otherApi)).confirmed, isFalse);
    });

    test('accepts a Basic challenge, which hides the server identity', () async {
      final client = MockClient(
        (_) async => http.Response(
          '',
          401,
          headers: {'www-authenticate': 'Basic realm="Suwayomi"'},
        ),
      );
      expect((await probeServer(lan, client: client)).confirmed, isTrue);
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

  });
}
