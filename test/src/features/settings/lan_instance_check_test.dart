import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/offline/data/background/background_endpoint.dart';
import 'package:tsumiru/src/features/offline/data/offline_server_identity_repository.dart';
import 'package:tsumiru/src/utils/network/endpoint_selection.dart';
import 'package:tsumiru/src/utils/network/server_instance_pin.dart';

const _lan = 'http://192.168.1.100:4567';
// Refuses at once, so the external probe never matters.
const _external = 'http://127.0.0.1:9';

String _about({String? instanceId}) => jsonEncode({
  'data': {
    'aboutServer': {
      'name': 'Suwayomi-Server',
      'version': 'v2',
      'instanceId': ?instanceId,
    },
  },
});

class _Identity extends OfflineServerIdentityRepository {
  _Identity(this.id)
    : super(
        GraphQLClient(
          link: HttpLink('http://localhost:0'),
          cache: GraphQLCache(),
        ),
      );
  final String? id;
  @override
  Future<String?> instanceId() async => id;
}

void main() {
  group('probeServer', () {
    test('a server with an instance id answers it in one request', () async {
      final queries = <String>[];
      final client = MockClient((request) async {
        queries.add(jsonDecode(request.body)['query'] as String);
        return http.Response(_about(instanceId: 'server-a'), 200);
      });
      final probe = await probeServer(_lan, client: client);
      expect(probe.confirmed, isTrue);
      expect(probe.instanceId, 'server-a');
      expect(queries, [kAboutIdentityProbeQuery]);
    });

    test('a server older than the field is asked again without it', () async {
      final queries = <String>[];
      final client = MockClient((request) async {
        final query = jsonDecode(request.body)['query'] as String;
        queries.add(query);
        if (query.contains('instanceId')) {
          return http.Response(
            jsonEncode({
              'errors': [
                {
                  'message':
                      "Validation error (FieldUndefined@[aboutServer/instanceId]) : Field 'instanceId' in type 'AboutServerPayload' is undefined",
                },
              ],
            }),
            200,
          );
        }
        return http.Response(_about(), 200);
      });
      final probe = await probeServer(_lan, client: client);
      expect(probe.confirmed, isTrue);
      expect(probe.instanceId, isNull);
      expect(queries, [kAboutIdentityProbeQuery, kAboutProbeQuery]);
    });

    test('a Basic challenge confirms the server without an id', () async {
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response(
          '',
          401,
          headers: {'www-authenticate': 'Basic realm="Suwayomi"'},
        );
      });
      final probe = await probeServer(_lan, client: client);
      expect(probe.confirmed, isTrue);
      expect(probe.instanceId, isNull);
      expect(requests, 1);
    });

    test('another device is not confirmed', () async {
      final router = MockClient(
        (_) async => http.Response('<html>Router login</html>', 200),
      );
      expect((await probeServer(_lan, client: router)).confirmed, isFalse);
    });
  });

  group('LAN selection with a pinned instance id', () {
    Future<EndpointRace> select({
      required String? pinned,
      required ServerProbe lanAnswer,
    }) => selectServerEndpoint(
      externalUrl: _external,
      lanUrl: _lan,
      expectedInstanceId: pinned,
      networks: () async => [ConnectivityResult.wifi],
      probeLanServer: (_) async => lanAnswer,
    );

    test('uses any Suwayomi on the LAN while nothing is pinned', () async {
      final race = await select(
        pinned: null,
        lanAnswer: const ServerProbe(confirmed: true, instanceId: 'server-b'),
      );
      expect(race.selected, _lan);
    });

    test('uses the LAN when it answers the pinned id', () async {
      final race = await select(
        pinned: 'server-a',
        lanAnswer: const ServerProbe(confirmed: true, instanceId: 'server-a'),
      );
      expect(race.selected, _lan);
      expect(race.lanDiagnostic, 'reachable');
    });

    test('keeps the external address when the LAN is another server', () async {
      final race = await select(
        pinned: 'server-a',
        lanAnswer: const ServerProbe(confirmed: true, instanceId: 'server-b'),
      );
      expect(race.selected, _external);
      expect(race.lanReachable, isFalse);
      expect(race.lanOtherServer, isTrue);
      expect(race.lanDiagnostic, 'other-server');
    });

    test('keeps the external address when the LAN answers no id', () async {
      // An older server, or one behind Basic auth: not the pinned one.
      final race = await select(
        pinned: 'server-a',
        lanAnswer: const ServerProbe(confirmed: true),
      );
      expect(race.selected, _external);
      expect(race.lanDiagnostic, 'other-server');
    });

    test('the background pick reads the pin too', () async {
      final selected = await pickBackgroundServerBase(
        fallback: _external,
        lanUrl: _lan,
        externalUrl: _external,
        source: 'test',
        networks: () async => [ConnectivityResult.wifi],
        probeLanServer: (_) async =>
            const ServerProbe(confirmed: true, instanceId: 'server-b'),
        readPin: (_) async => 'server-a',
      );
      expect(selected, _external);
    });
  });

  group('instance pin', () {
    late SharedPreferences preferences;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      preferences = await SharedPreferences.getInstance();
    });

    test(
      'is read back only for the external address it was pinned for',
      () async {
        await pinServerInstanceId(
          preferences,
          'https://server.example/',
          'server-a',
        );
        expect(
          pinnedServerInstanceId(preferences, 'https://server.example'),
          'server-a',
        );
        expect(
          pinnedServerInstanceId(preferences, 'https://other.example'),
          isNull,
        );
      },
    );

    test('is never replaced by another server at the same address', () async {
      const url = 'https://server.example';
      await preferences.clear();
      await pinServerInstanceId(preferences, url, 'server-a');
      await pinVerifiedServerInstance(
        repository: _Identity('server-b'),
        preferences: preferences,
        externalUrl: url,
        readOpenly: () async => 'server-b',
        isCurrent: () => true,
      );
      expect(pinnedServerInstanceId(preferences, url), 'server-a');
    });

    test('is set once the server is verified, when it has an id', () async {
      Future<String?> pinAfter(
        String? id, {
        bool current = true,
        bool hiddenByBasicAuth = false,
      }) async {
        await preferences.clear();
        await pinVerifiedServerInstance(
          repository: _Identity(id),
          preferences: preferences,
          externalUrl: 'https://server.example',
          readOpenly: () async => hiddenByBasicAuth ? null : id,
          isCurrent: () => current,
        );
        return pinnedServerInstanceId(preferences, 'https://server.example');
      }

      expect(await pinAfter('server-a'), 'server-a');
      expect(await pinAfter(null), isNull);
      expect(await pinAfter('server-a', current: false), isNull);
      expect(await pinAfter('server-a', hiddenByBasicAuth: true), isNull);
    });
  });
}
