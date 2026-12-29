import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/utils/network/endpoint_selection.dart';
import 'package:tsumiru/src/utils/network/graphql_errors.dart';
import 'package:tsumiru/src/utils/network/server_instance_lock.dart';
import 'package:tsumiru/src/utils/network/server_instance_overrides_io.dart';
import 'package:tsumiru/src/utils/network/server_instance_pin.dart';

/// A local server answering aboutServer with [instanceId], and recording
/// every other request it is sent.
class _Server {
  _Server(this._http, this.instanceId)
    : url = 'http://127.0.0.1:${_http.port}' {
    _http.listen(_answer);
  }

  static Future<_Server> start(String? instanceId) async =>
      _Server(await HttpServer.bind('127.0.0.1', 0), instanceId);

  final HttpServer _http;
  final String url;
  String? instanceId;
  int status = 200;
  String? page;
  int checks = 0;
  String? checkAuthorization;
  final paths = <String>[];
  final connections = <int>{};

  Future<void> close() => _http.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final body = await utf8.decodeStream(request);
    connections.add(request.connectionInfo!.remotePort);
    if (body.contains('aboutServer')) {
      checks++;
      checkAuthorization = request.headers.value('authorization');
      request.response
        ..statusCode = status
        ..write(
          page ??
              jsonEncode({
                'data': {
                  'aboutServer': {
                    'name': 'Suwayomi-Server',
                    'version': 'v2',
                    'instanceId': ?instanceId,
                  },
                },
              }),
        );
    } else {
      paths.add(request.uri.path);
      if (WebSocketTransformer.isUpgradeRequest(request)) {
        final socket = await WebSocketTransformer.upgrade(request);
        await socket.close();
        return;
      }
      request.response.write('ok');
    }
    await request.response.close();
  }
}

const _own = ServerProbe(confirmed: true, instanceId: 'server-a');

http.Response _aboutServer(String id) => http.Response(
  '{"data":{"aboutServer":{"name":"Suwayomi-Server","instanceId":"$id"}}}',
  200,
);

void main() {
  late SharedPreferences preferences;
  late ServerInstanceLock lock;
  late HttpClient client;
  late http.Client web;
  late _Server server;
  var now = DateTime(2026, 12, 22, 20);

  HttpClient lockedClient() =>
      ServerInstanceHttpOverrides(lock).createHttpClient(null);

  setUp(() async {
    now = DateTime(2026, 12, 22, 20);
    server = await _Server.start('server-a');
    SharedPreferences.setMockInitialValues({
      'serverExternalUrl': server.url,
      'serverPortToggle': false,
    });
    preferences = await SharedPreferences.getInstance();
    await pinServerInstanceId(preferences, server.url, 'server-a');
    lock = ServerInstanceLock(now: () => now)
      ..configure(preferences: preferences);
    client = lockedClient();
    web = IOClient(client);
  });

  tearDown(() async {
    client.close(force: true);
    await server.close();
  });

  Future<http.Response> request([String path = '/api/v1/manga']) => web.get(
    Uri.parse('${server.url}$path'),
    headers: {'Authorization': 'Bearer secret'},
  );

  final refused = throwsA(
    isA<ServerInstanceRefusedException>().having(
      (e) => e.verdict,
      'verdict',
      ServerInstanceVerdict.otherServer,
    ),
  );

  test('the recorded server gets its requests after one check', () async {
    await Future.wait([request('/a'), request('/b'), request('/c')]);
    await request('/d');
    expect(server.checks, 1);
    expect(server.checkAuthorization, isNull);
    expect(server.paths, unorderedEquals(['/a', '/b', '/c', '/d']));
  });

  test('a request reuses the connection of its check', () async {
    await request();
    expect(server.connections, hasLength(1));
  });

  test('another server at a single address is sent nothing', () async {
    server.instanceId = 'server-b';
    await expectLater(request(), refused);
    await expectLater(request(), refused);
    expect(server.paths, isEmpty);
    expect(server.checks, 1);
    expect(lock.otherServerAt(server.url), isTrue);
  });

  test('a refusal counts as an unreachable server', () async {
    server.instanceId = 'server-b';
    final error = await request().then<Object?>((_) => null, onError: (e) => e);
    expect(isConnectionError(error!), isTrue);
  });

  test('a server answering no id is not the recorded one', () async {
    server.instanceId = null;
    await expectLater(request(), refused);
    expect(server.paths, isEmpty);
  });

  test('WebSockets are held too', () async {
    final url = '${server.url.replaceFirst('http', 'ws')}/api/graphql';
    server.instanceId = 'server-b';
    await expectLater(WebSocket.connect(url, customClient: client), refused);
    expect(server.paths, isEmpty);

    server.instanceId = 'server-a';
    lock.recheckRefused();
    final socket = await WebSocket.connect(url, customClient: client);
    await socket.close();
    expect(server.paths, ['/api/graphql']);
  });

  test('a captive portal is sent nothing', () async {
    server.page = '<html>Welcome to the hotel</html>';
    await expectLater(
      request(),
      throwsA(isA<ServerInstanceRefusedException>()),
    );
    expect(server.paths, isEmpty);
    expect(lock.otherServerAt(server.url), isFalse);
  });

  test('over plain HTTP, nothing is sent until the server answers', () async {
    server
      ..status = 502
      ..page = 'Bad gateway';
    final unproven = throwsA(
      isA<ServerInstanceRefusedException>().having(
        (e) => e.verdict,
        'verdict',
        ServerInstanceVerdict.unproven,
      ),
    );
    await expectLater(request(), unproven);
    await expectLater(request(), unproven);
    expect(server.paths, isEmpty);
    expect(server.checks, 1);
    // Not another Suwayomi: the usual unreachable banner is shown.
    expect(lock.otherServerAt(server.url), isFalse);

    server
      ..status = 200
      ..page = null;
    now = now.add(kInstanceUnprovenRecheckAfter);
    await request();
    expect(server.paths, hasLength(1));
  });

  test('a silent address is asked once for all the waiting requests', () {
    fakeAsync((async) {
      final silent = ServerInstanceLock(now: () => now.add(async.elapsed))
        ..configure(preferences: preferences);
      var checks = 0;
      final client = MockClient((_) {
        checks++;
        return Completer<http.Response>().future;
      });
      final errors = <Object>[];
      for (var i = 0; i < 3; i++) {
        silent
            .admit(Uri.parse(server.url), () => client)
            .catchError((Object error) => errors.add(error));
      }
      async.elapse(const Duration(seconds: 30));
      expect(errors, everyElement(isA<ServerInstanceRefusedException>()));
      expect(errors, hasLength(3));
      expect(checks, 1);
    });
  });

  test('a slow server over plain HTTP has the request timeout to answer', () {
    fakeAsync((async) {
      final slow = ServerInstanceLock(now: () => now.add(async.elapsed))
        ..configure(preferences: preferences);
      var checks = 0;
      final client = MockClient((_) async {
        checks++;
        await Future<void>.delayed(const Duration(seconds: 15));
        return _aboutServer('server-a');
      });
      var admitted = 0;
      for (var i = 0; i < 3; i++) {
        slow.admit(Uri.parse(server.url), () => client).then((_) => admitted++);
      }
      // As Android does at launch; the answer still serves those waiting.
      async.elapse(const Duration(seconds: 1));
      slow.networkChanged();
      async.elapse(const Duration(seconds: 14));
      expect(admitted, 3);
      expect(checks, 1);
    });
  });

  test('an answer asked before a network change expires soon', () async {
    final asked = Completer<void>();
    final answer = Completer<http.Response>();
    final slow = MockClient((_) {
      asked.complete();
      return answer.future;
    });
    final first = lock.admit(Uri.parse(server.url), () => slow);
    await asked.future;
    lock.networkChanged();
    answer.complete(_aboutServer('server-a'));
    await first;
    expect(server.checks, 0);
    now = now.add(const Duration(seconds: 3));
    await request();
    expect(server.checks, 1);

    // The same for the endpoint selection's probes.
    lock.recorder()(server.url, _own);
    now = now.add(const Duration(seconds: 3));
    await request();
    expect(server.checks, 1);
    final record = lock.recorder();
    lock.networkChanged();
    record(server.url, _own);
    now = now.add(const Duration(seconds: 3));
    await request();
    expect(server.checks, 2);
  });

  test('a network change checks the address again', () async {
    await request();
    now = now.add(const Duration(minutes: 1));
    await request();
    expect(server.checks, 1);

    server.instanceId = 'server-b';
    lock.networkChanged();
    await expectLater(request(), refused);
    expect(server.checks, 2);
    expect(server.paths, hasLength(2));
  });

  test('the network reported at launch does not repeat the check', () async {
    await request();
    lock.networkChanged();
    await request();
    expect(server.checks, 1);
  });

  test('a verified address is checked again after a while', () async {
    await request();
    now = now.add(kInstanceVerifiedFor);
    await request();
    expect(server.checks, 2);
  });

  test('a refused address is accepted once the server is back', () async {
    server.instanceId = 'server-b';
    await expectLater(request(), refused);
    server.instanceId = 'server-a';
    now = now.add(kInstanceRecheckAfter);
    await request();
    expect(lock.otherServerAt(server.url), isFalse);
  });

  test('forgetting the server lets the new one through', () async {
    server.instanceId = 'server-b';
    await expectLater(request(), refused);
    await forgetServerInstance(preferences);
    lock.reset();
    expect(lock.otherServerAt(server.url), isFalse);
    await request();
    expect(server.checks, 1);
  });

  test('the LAN address is held like the external one', () async {
    final lan = await _Server.start('server-b');
    addTearDown(lan.close);
    await preferences.setString('serverLanUrl', lan.url);
    await expectLater(web.get(Uri.parse('${lan.url}/x')), refused);
    expect(lan.paths, isEmpty);
    await request();
  });

  test('the port setting is part of the address', () async {
    final port = Uri.parse(server.url).port;
    await preferences.setString('serverExternalUrl', 'http://127.0.0.1');
    await preferences.setInt('serverPort', port);
    await preferences.setBool('serverPortToggle', true);
    await pinServerInstanceId(preferences, 'http://127.0.0.1', 'server-a');
    server.instanceId = 'server-b';
    await expectLater(request(), refused);
  });

  test('the local server is not held at the remote one\'s address', () async {
    await preferences.setBool('localServerEnabled', true);
    server.instanceId = 'local-server';
    expect((await request()).body, 'ok');
    expect(server.checks, 0);
    expect(lock.otherServerAt(server.url), isFalse);

    // Back on the remote server, its record still holds.
    await preferences.setBool('localServerEnabled', false);
    await expectLater(request(), refused);
  });

  test('other hosts, and a server without a record, are not checked', () async {
    final other = await _Server.start('server-b');
    addTearDown(other.close);
    await web.get(Uri.parse('${other.url}/cover.jpg'));
    expect(other.checks, 0);

    await forgetServerInstance(preferences);
    await request();
    expect(server.checks, 0);
  });

  test('probes pass, and their answer spares the check', () async {
    final probe = await probeServer(server.url, client: web);
    expect(probe.instanceId, 'server-a');
    lock.record(server.url, probe);
    await request();
    expect(server.checks, 1);
  });

  test('an unreachable server fails with its own error', () async {
    await server.close();
    await expectLater(request(), throwsA(isA<SocketException>()));
  });

  test('another server is no longer reported once nothing answers', () async {
    server.instanceId = 'server-b';
    await expectLater(request(), refused);
    expect(lock.otherServerAt(server.url), isTrue);
    var changes = 0;
    final subscription = lock.changes.listen((_) => changes++);
    addTearDown(subscription.cancel);

    await server.close();
    lock.recheckRefused();
    await expectLater(
      request(),
      throwsA(isNot(isA<ServerInstanceRefusedException>())),
    );
    expect(lock.otherServerAt(server.url), isFalse);
    await pumpEventQueue();
    expect(changes, 1);
  });

  test('a failed probe ends a refusal, not a verification', () async {
    await request();
    lock.record(server.url, ServerProbe.failed);
    await request();
    expect(server.checks, 1);

    lock.record(
      server.url,
      const ServerProbe(confirmed: true, instanceId: 'server-b'),
    );
    expect(lock.otherServerAt(server.url), isTrue);
    lock.record(server.url, ServerProbe.failed);
    expect(lock.otherServerAt(server.url), isFalse);
    // Nothing is sent on trust: the address is asked again first.
    server.instanceId = 'server-b';
    await expectLater(request(), refused);
    expect(server.checks, 2);
  });

  test('a client closed during the check does not fail the others', () async {
    final asked = Completer<void>();
    final closed = _FailingClient(asked);
    final url = Uri.parse(server.url);
    final first = lock.admit(url, () => closed);
    await asked.future;
    final second = lock.admit(url, () => web);
    final firstFails = expectLater(first, throwsA(isA<http.ClientException>()));
    closed.fail.complete();
    await firstFails;
    await second;
    expect(server.checks, 1);
  });

  test('verdicts on plain HTTP and HTTPS', () {
    ServerInstanceVerdict judge(int? status, {bool secure = false}) =>
        judgeServerProbe(
          ServerProbe(confirmed: false, statusCode: status),
          expected: 'server-a',
          secure: secure,
        );
    expect(judge(302), ServerInstanceVerdict.notAServer);
    expect(judge(302, secure: true), ServerInstanceVerdict.unknown);
    for (final status in [401, 403, 503, null]) {
      expect(judge(status), ServerInstanceVerdict.unproven);
      expect(judge(status, secure: true), ServerInstanceVerdict.unknown);
    }
    expect(ServerInstanceVerdict.unproven.refused, isTrue);
    expect(ServerInstanceVerdict.unknown.refused, isFalse);
  });
}

class _FailingClient extends http.BaseClient {
  _FailingClient(this.asked);
  final Completer<void> asked;
  final fail = Completer<void>();
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    asked.complete();
    await fail.future;
    throw http.ClientException('Client is already closed.');
  }
}
