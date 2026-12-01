import 'dart:async';
import 'dart:convert';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tsumiru/src/utils/network/timeout_http_client.dart';

http.Request _graphqlRequest(String query) =>
    http.Request('POST', Uri.parse('http://x/api/graphql'))
      ..body = jsonEncode({'query': query, 'variables': <String, dynamic>{}});

void main() {
  group('TimeoutHttpClient.resolveUrl', () {
    test('sends each request to the address current when it is sent', () async {
      var active = Uri.parse('http://lan:4567/api/graphql');
      final seen = <Uri>[];
      final client = TimeoutHttpClient(
        const Duration(seconds: 5),
        resolveUrl: (_) async => active,
        inner: MockClient((request) async {
          seen.add(request.url);
          return http.Response('{}', 200);
        }),
      );
      await client.send(_graphqlRequest('query { a }'));
      active = Uri.parse('https://ext/api/graphql');
      await client.send(_graphqlRequest('mutation { b }'));
      expect(seen, [
        Uri.parse('http://lan:4567/api/graphql'),
        Uri.parse('https://ext/api/graphql'),
      ]);
    });

    test('moves an unsent upload with its files and fields', () async {
      late http.BaseRequest sent;
      var body = '';
      final client = TimeoutHttpClient(
        const Duration(seconds: 5),
        resolveUrl: (_) async => Uri.parse('https://ext/api/graphql'),
        inner: MockClient.streaming((request, bodyStream) async {
          sent = request;
          body = await utf8.decodeStream(bodyStream);
          return http.StreamedResponse(Stream.value(<int>[]), 200);
        }),
      );
      final upload = http.MultipartRequest('POST', Uri.parse('http://lan/api'))
        ..fields['operations'] = 'ops'
        ..files.add(http.MultipartFile.fromString('backup', 'payload'));
      expect((await client.send(upload)).statusCode, 200);
      expect(sent.url, Uri.parse('https://ext/api/graphql'));
      expect(body, allOf(contains('ops'), contains('payload')));
    });
  });

  group('TimeoutHttpClient failover', () {
    const lan = 'http://lan:4567/api/graphql';
    const external = 'https://ext/api/graphql';

    http.Request libraryRequest(String url) =>
        http.Request('POST', Uri.parse(url))
          ..body = jsonEncode({'query': '{ library { id } }'});

    test(
      'a request that failed over still gives up when the network is gone',
      () async {
        // Every network is lost: the LAN request fails over to the external
        // address, which fails too. It used to retry without end.
        final sent = <String>[];
        var failovers = 0;
        final client = TimeoutHttpClient(
          const Duration(seconds: 5),
          retries: 2,
          retryDelay: Duration.zero,
          onConnectionFailure: (_) async {
            failovers++;
            return Uri.parse(external);
          },
          inner: MockClient((request) async {
            sent.add(request.url.toString());
            throw http.ClientException('Failed host lookup');
          }),
        );
        await expectLater(
          client.send(libraryRequest(lan)),
          throwsA(isA<http.ClientException>()),
        );
        expect(sent, [lan, external, external, external]);
        expect(failovers, 1);
      },
    );

    test('the failover replays once even with retries disabled', () async {
      final sent = <String>[];
      final client = TimeoutHttpClient(
        const Duration(seconds: 5),
        onConnectionFailure: (_) async => Uri.parse(external),
        inner: MockClient((request) async {
          sent.add(request.url.toString());
          if (request.url.toString() == lan) {
            throw http.ClientException('Connection refused');
          }
          return http.Response('{}', 200);
        }),
      );
      expect((await client.send(libraryRequest(lan))).statusCode, 200);
      expect(sent, [lan, external]);
    });

    test('a failover to the same address is an ordinary retry', () async {
      var sends = 0;
      var failovers = 0;
      final client = TimeoutHttpClient(
        const Duration(seconds: 5),
        retries: 1,
        retryDelay: Duration.zero,
        onConnectionFailure: (request) async {
          failovers++;
          return request.url;
        },
        inner: MockClient((request) async {
          sends++;
          throw http.ClientException('Connection refused');
        }),
      );
      await expectLater(
        client.send(libraryRequest(external)),
        throwsA(isA<http.ClientException>()),
      );
      expect(sends, 2);
      expect(failovers, 1);
    });
  });

  group('TimeoutHttpClient', () {
    test('multipart uploads send, but a multipart timeout and a mutation '
        'timeout are not retried', () async {
      // A multipart upload goes through untouched.
      var multipartSends = 0;
      final ok = TimeoutHttpClient(
        const Duration(seconds: 5),
        retries: 2,
        inner: MockClient.streaming((request, bodyStream) async {
          multipartSends++;
          await bodyStream.drain<void>();
          return http.StreamedResponse(
            Stream.value(<int>[]),
            200,
            request: request,
          );
        }),
      );
      final upload = http.MultipartRequest('POST', Uri.parse('http://x/api'))
        ..files.add(http.MultipartFile.fromString('backup', 'data'));
      expect((await ok.send(upload)).statusCode, 200);
      expect(multipartSends, 1);

      // A multipart timeout never retries (single-use stream).
      var multipartAttempts = 0;
      final timeout = MockClient.streaming((request, bodyStream) async {
        multipartAttempts++;
        await bodyStream.drain<void>();
        throw TimeoutException('slow');
      });
      final multipartClient = TimeoutHttpClient(
        const Duration(seconds: 5),
        retries: 2,
        retryDelay: Duration.zero,
        inner: timeout,
      );
      final multipart = http.MultipartRequest('POST', Uri.parse('http://x/api'))
        ..fields['k'] = 'v';
      await expectLater(
        multipartClient.send(multipart),
        throwsA(isA<TimeoutException>()),
      );
      expect(multipartAttempts, 1);

      // A GraphQL mutation is not idempotent, so it never retries.
      var mutationAttempts = 0;
      final mutationClient = TimeoutHttpClient(
        const Duration(seconds: 5),
        retries: 2,
        retryDelay: Duration.zero,
        inner: MockClient.streaming((request, bodyStream) async {
          mutationAttempts++;
          await bodyStream.drain<void>();
          throw TimeoutException('slow');
        }),
      );
      await expectLater(
        mutationClient.send(_graphqlRequest('mutation UpdateChapter { id }')),
        throwsA(isA<TimeoutException>()),
      );
      expect(
        mutationAttempts,
        1,
        reason:
            'a mutation may already have been applied server-side; '
            'retrying risks silently doubling its effect',
      );
    });

    test('Basic uploads prime fresh cookies and remain compatible with stable', () async {
      var generation = 0;
      var sends = 0;
      final client = TimeoutHttpClient(
        const Duration(seconds: 5),
        inner: MockClient.streaming((request, body) async {
          sends++;
          final payload = utf8.decode(await body.toBytes());
          expect(request.headers['Authorization'], 'Basic dTpw');
          expect(request.headers['X-Proxy-Key'], 'proxy');
          if (request.headers['content-type'] == 'application/json') {
            generation++;
            expect(jsonDecode(payload)['query'],
                'query { downloadStatus { __typename } }');
            expect(request.headers['Cookie'], isNull);
            return http.StreamedResponse(const Stream.empty(), 200, headers: {
              if (generation < 3)
                'set-cookie': 'JSESSIONID=session$generation; Path=/; '
                    'Expires=Wed, 01 Jan 2030 00:00:00 GMT; HttpOnly, '
                    'suwayomi-basic-csrf=token$generation; Path=/; HttpOnly',
            });
          }
          expect(request.headers['Cookie'], generation < 3
              ? 'JSESSIONID=session$generation; suwayomi-basic-csrf=token$generation'
              : isNull);
          expect(payload, contains('file-data'));
          return http.StreamedResponse(const Stream.empty(), 200);
        }),
      );
      for (var upload = 0; upload < 3; upload++) {
        final request = http.MultipartRequest(
          'POST', Uri.parse('http://x/base/api/graphql'),
        )
          ..headers.addAll({
            'Authorization': 'Basic dTpw',
            'X-Proxy-Key': 'proxy',
          })
          ..files.add(http.MultipartFile.fromString('file', 'file-data'));
        expect((await client.send(request)).statusCode, 200);
      }
      expect(sends, 6);
      expect(generation, 3);
    });

    test('a session switch cancels pending retries', () async {
      // A late failure from an old session cannot resolve a new endpoint.
      var current = true;
      var sends = 0;
      var resolutions = 0;
      final started = Completer<void>();
      final failure = Completer<http.StreamedResponse>();
      final lateClient = TimeoutHttpClient(
        const Duration(seconds: 5),
        isCurrentSession: () => current,
        inner: MockClient.streaming((request, body) {
          sends++;
          started.complete();
          return failure.future;
        }),
        onConnectionFailure: (_) async {
          resolutions++;
          return Uri.parse('http://new/api/graphql');
        },
      );
      final late = expectLater(
        lateClient.send(_graphqlRequest('{ library { id } }')),
        throwsStateError,
      );
      await started.future;
      current = false;
      failure.completeError(http.ClientException('old connection failed'));
      await late;
      expect(sends, 1);
      expect(resolutions, 0);

      // A switch during endpoint resolution cancels the retry.
      var resolvingCurrent = true;
      var resolvingSends = 0;
      final resolving = Completer<void>();
      final endpoint = Completer<Uri?>();
      final resolvingClient = TimeoutHttpClient(
        const Duration(seconds: 5),
        isCurrentSession: () => resolvingCurrent,
        inner: MockClient.streaming((request, body) async {
          resolvingSends++;
          if (resolvingSends == 1) throw http.ClientException('offline');
          return http.StreamedResponse(const Stream.empty(), 200);
        }),
        onConnectionFailure: (_) {
          resolving.complete();
          return endpoint.future;
        },
      );
      final resolvingPending = expectLater(
        resolvingClient.send(_graphqlRequest('{ library { id } }')),
        throwsStateError,
      );
      await resolving.future;
      resolvingCurrent = false;
      endpoint.complete(Uri.parse('http://new/api/graphql'));
      await resolvingPending;
      expect(resolvingSends, 1);

      // A switch during the retry delay prevents another send.
      fakeAsync((clock) {
        var delayCurrent = true;
        var delaySends = 0;
        Object? error;
        final delayClient = TimeoutHttpClient(
          const Duration(seconds: 5),
          retries: 1,
          retryDelay: const Duration(seconds: 1),
          isCurrentSession: () => delayCurrent,
          inner: MockClient.streaming((request, body) async {
            delaySends++;
            if (delaySends == 1) throw TimeoutException('slow');
            return http.StreamedResponse(const Stream.empty(), 200);
          }),
        );
        delayClient
            .send(_graphqlRequest('{ library { id } }'))
            .then<void>(
              (_) {},
              onError: (Object failure) {
                error = failure;
              },
            );
        clock.flushMicrotasks();
        expect(delaySends, 1);
        delayCurrent = false;
        clock.elapse(const Duration(seconds: 1));
        expect(delaySends, 1);
        expect(error, isStateError);
      });
    });
  });
}
