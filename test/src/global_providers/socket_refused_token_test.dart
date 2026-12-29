// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

class _RealHttpOverrides extends HttpOverrides {}

/// Live for an hour by this device's clock.
String _token(String name) {
  String part(Map<String, Object> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  final exp = DateTime.now().add(const Duration(hours: 1));
  return '${part({'alg': 'HS256'})}.'
      '${part({'sub': name, 'exp': exp.millisecondsSinceEpoch ~/ 1000})}.sig';
}

/// Binds a socket to the token of its connection_init, like the server, and
/// refuses every subscription of a socket whose token is in [refused].
class _SocketServer {
  _SocketServer(this._server) {
    _server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: (protocols) => protocols.first,
      );
      String? token;
      socket.listen((raw) async {
        final message = jsonDecode(raw as String) as Map<String, dynamic>;
        switch (message['type']) {
          case 'connection_init':
            token = (message['payload'] as Map?)?['Authorization'] as String?;
            tokens.add(token);
            socket.add(jsonEncode({'type': 'connection_ack'}));
          case 'subscribe':
            subscribed++;
            await beforeAnswer?.future;
            if (!refused.contains(token)) return;
            socket.add(
              jsonEncode({
                'id': message['id'],
                'type': 'error',
                'payload': [
                  {'message': 'Unauthorized'},
                ],
              }),
            );
        }
      });
    });
  }

  static Future<_SocketServer> start() async =>
      _SocketServer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;
  final refused = <String>{};

  /// The token of each connection_init, in order.
  final tokens = <String?>[];
  int subscribed = 0;
  Completer<void>? beforeAnswer;

  String get url => 'http://127.0.0.1:${_server.port}';
  Future<void> close() => _server.close(force: true);
}

Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Long enough for an unwanted reconnection to reach the local server.
Future<void> _settle() => Future<void>.delayed(const Duration(seconds: 1));

void main() {
  late _SocketServer server;
  late ProviderContainer container;
  late int refusals;

  Future<void> run(String token, Future<void> Function() body) =>
      HttpOverrides.runZoned(() async {
        server = await _SocketServer.start();
        addTearDown(server.close);
        FlutterSecureStorage.setMockInitialValues({});
        SharedPreferences.setMockInitialValues({
          DBKeys.serverUrl.name: server.url,
          DBKeys.serverPortToggle.name: false,
          DBKeys.authType.name: AuthType.uiLogin.index,
        });
        container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(
              await SharedPreferences.getInstance(),
            ),
          ],
        );
        addTearDown(container.dispose);
        await container.read(authCredentialsStoreProvider.future);
        await container
            .read(authCredentialsStoreProvider.notifier)
            .saveUiLoginTokens(accessToken: token, refreshToken: 'refresh');
        await body();
      }, createHttpClient: _RealHttpOverrides().createHttpClient);

  // Two subscriptions on each client, as the downloads and updates have.
  void subscribe() {
    refusals = 0;
    container.listen(graphQlSubscriptionClientProvider, (_, client) {
      for (final name in ['first', 'second']) {
        // Closed with the client when the container is disposed.
        client
            .subscribe(
              SubscriptionOptions(
                document: gql('subscription $name { $name }'),
              ),
            )
            .listen((result) {
              if (result.hasException) refusals++;
            }, onError: (_) => refusals++);
      }
    }, fireImmediately: true);
  }

  Future<void> refreshTo(String token) => container
      .read(authCredentialsStoreProvider.notifier)
      .updateUiLoginAccessToken(token);

  test('a refused token that looks live here waits for the next refresh, which '
      'reconnects the socket once', () async {
    final first = _token('first');
    final second = _token('second');
    await run(first, () async {
      server.refused.add(first);
      subscribe();
      await _until(() => refusals >= 2);
      await _settle();
      expect(server.tokens, [first], reason: 'the refused token is not resent');

      await refreshTo(second);
      await _until(() => server.tokens.length == 2);
      await _until(() => server.subscribed == 4);

      await refreshTo(_token('third'));
      await _settle();
      expect(server.tokens, [first, second], reason: 'the socket works again');
    });
  });

  test('a refusal arriving after a refresh reconnects at once', () async {
    final first = _token('first');
    final second = _token('second');
    await run(first, () async {
      server.refused.add(first);
      final answer = server.beforeAnswer = Completer<void>();
      subscribe();
      await _until(() => server.subscribed == 2);
      await refreshTo(second);
      answer.complete();
      await _until(() => server.subscribed == 4);
      await _settle();
      expect(server.tokens, [first, second]);
    });
  });
}
