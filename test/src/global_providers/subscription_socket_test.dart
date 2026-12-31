// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// The subscription client against a real local WebSocket server.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/data/subscription_socket_idle.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/presentation/downloads/controller/downloads_controller.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

class _RealHttpOverrides extends HttpOverrides {}

/// By this device's clock, valid for [life].
String _token(String name, {Duration life = const Duration(hours: 1)}) {
  String part(Map<String, Object> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  final exp = DateTime.now().add(life);
  return '${part({'alg': 'HS256'})}.'
      '${part({'sub': name, 'exp': exp.millisecondsSinceEpoch ~/ 1000})}.sig';
}

/// Binds a socket to the token of its connection_init, like the server, and
/// refuses every subscription of a socket whose token is in [refused].
class _SocketServer {
  _SocketServer(this._server) {
    _server.listen((request) async {
      if (!WebSocketTransformer.isUpgradeRequest(request)) {
        // A token refresh, which fails without ending the session.
        request.response.statusCode = HttpStatus.serviceUnavailable;
        await request.response.close();
        return;
      }
      attempts++;
      await beforeOpen?.future;
      final socket = await WebSocketTransformer.upgrade(
        request,
        protocolSelector: (protocols) => protocols.first,
      );
      _sockets.add(socket);
      String? token;
      socket.listen((raw) async {
        final message = jsonDecode(raw as String) as Map<String, dynamic>;
        switch (message['type']) {
          case 'connection_init':
            token = (message['payload'] as Map?)?['Authorization'] as String?;
            tokens.add(token);
            socket.add(jsonEncode({'type': 'connection_ack'}));
          case 'subscribe':
            subscriptions.add((token: token, id: message['id'] as String));
            await beforeAnswer?.future;
            if (!refused.contains(token)) return;
            socket.add(
              jsonEncode({
                'id': message['id'],
                'type': 'error',
                'payload': [
                  {'message': refusal},
                ],
              }),
            );
        }
      });
    });
  }

  static Future<_SocketServer> start() async {
    final server = _SocketServer(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    addTearDown(() => server._server.close(force: true));
    return server;
  }

  final HttpServer _server;
  final _sockets = <WebSocket>[];

  /// Null is a connection_init without a token.
  final refused = <String?>{};
  String refusal = 'Unauthorized';

  /// Sockets asked for, opened or not.
  int attempts = 0;

  /// The token of each connection_init, in order.
  final tokens = <String?>[];
  final subscriptions = <({String? token, String id})>[];
  Completer<void>? beforeOpen;
  Completer<void>? beforeAnswer;

  String get url => 'http://127.0.0.1:${_server.port}';
  bool get open => _sockets.last.closeCode == null;
  Future<void> drop(int code) => _sockets.last.close(code);
}

Future<void> _until(
  bool Function() done, {
  Duration limit = const Duration(seconds: 5),
}) async {
  final deadline = DateTime.now().add(limit);
  while (!done()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// Long enough for an unwanted reconnection to reach the local server.
Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 600));

/// A dropped socket waits 5 seconds before its first retry.
const _retryLimit = Duration(seconds: 9);

void main() {
  late _SocketServer server;
  late ProviderContainer container;
  late int refusals;

  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> run(
    Future<void> Function() body, {
    String? token,
    AuthType authType = AuthType.uiLogin,
  }) => HttpOverrides.runZoned(() async {
    server = await _SocketServer.start();
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      DBKeys.serverUrl.name: server.url,
      DBKeys.serverPortToggle.name: false,
      DBKeys.authType.name: authType.index,
    });
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        // What tells whether the background needs the socket.
        updateRunningSocketProvider.overrideWithValue(const AsyncData(false)),
        downloadsMapProvider.overrideWithBuild((_, _) => {}),
        downloaderRunStateProvider.overrideWithValue(null),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authCredentialsStoreProvider.future);
    if (token != null) {
      await container
          .read(authCredentialsStoreProvider.notifier)
          .saveUiLoginTokens(accessToken: token, refreshToken: 'refresh');
    }
    await body();
  }, createHttpClient: _RealHttpOverrides().createHttpClient);

  // Two subscriptions on each client, as the downloads and updates have.
  // They close with their client, when the container is disposed.
  void subscribe() {
    refusals = 0;
    container.listen(graphQlSubscriptionClientProvider, (_, client) {
      for (final name in ['first', 'second']) {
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

  /// Both subscriptions run on a socket bound to [token], and stay there.
  Future<void> expectLiveOn(String? token, {Duration? limit}) async {
    bool live() =>
        server.subscriptions.where((s) => s.token == token).length >= 2;
    await _until(live, limit: limit ?? const Duration(seconds: 5));
    final connections = server.tokens.length;
    await _settle();
    expect(server.tokens, hasLength(connections));
    expect(server.tokens.last, token);
    expect(server.open, isTrue);
  }

  test('a token refresh leaves a working socket alone', () async {
    final first = _token('first');
    await run(token: first, () async {
      subscribe();
      await expectLiveOn(first);
      await refreshTo(_token('second'));
      await _settle();
      expect(server.tokens, [first]);
    });
  });

  group('a refused token that looks live here', () {
    test(
      'waits for the next refresh, which reconnects the socket once',
      () async {
        final first = _token('first');
        final second = _token('second');
        await run(token: first, () async {
          server.refused.add(first);
          subscribe();
          await _until(() => refusals >= 2);
          await _settle();
          expect(server.tokens, [first], reason: 'it is not sent again');

          await refreshTo(second);
          await expectLiveOn(second);

          await refreshTo(_token('third'));
          await _settle();
          expect(server.tokens, [first, second]);
        });
      },
    );

    test('reconnects at once when a refresh came before the refusal', () async {
      final first = _token('first');
      final second = _token('second');
      await run(token: first, () async {
        server.refused.add(first);
        final answer = server.beforeAnswer = Completer<void>();
        subscribe();
        await _until(() => server.subscriptions.length == 2);
        await refreshTo(second);
        answer.complete();
        await expectLiveOn(second);
        expect(server.tokens, [first, second]);
      });
    });

    test('reconnects once per refresh while the server refuses all', () async {
      final tokens = [for (var i = 0; i < 4; i++) _token('$i')];
      await run(token: tokens.first, () async {
        server.refused.addAll(tokens);
        subscribe();
        for (var i = 0; i < tokens.length; i++) {
          if (i > 0) await refreshTo(tokens[i]);
          await _until(() => refusals >= 2 * (i + 1));
          await _settle();
          expect(server.tokens, tokens.sublist(0, i + 1));
        }
      });
    });

    test('still recovers after the refused socket drops', () async {
      final first = _token('first');
      final second = _token('second');
      await run(token: first, () async {
        server.refused.add(first);
        subscribe();
        await _until(() => refusals >= 2);
        await server.drop(WebSocketStatus.goingAway);
        await _until(() => server.tokens.length == 2, limit: _retryLimit);
        await _settle();
        await refreshTo(second);
        await expectLiveOn(second);
      });
    });
  });

  test('another subscription error does not reconnect', () async {
    final first = _token('first');
    await run(token: first, () async {
      server
        ..refused.add(first)
        ..refusal = 'Forbidden';
      subscribe();
      await _until(() => refusals >= 2);
      await refreshTo(_token('second'));
      await _settle();
      expect(server.tokens, [first]);
    });
  });

  group('a token that expired before the socket opened', () {
    // Expires within the margin left for connection_init to arrive.
    const almostOver = Duration(seconds: 4);

    test('is replaced at once by the live one', () async {
      final first = _token('first', life: almostOver);
      final second = _token('second');
      await run(token: first, () async {
        server.refused.add(first);
        final open = server.beforeOpen = Completer<void>();
        subscribe();
        await _until(() => server.attempts == 1);
        await refreshTo(second);
        await _settle();
        expect(server.attempts, 1, reason: 'the held attempt goes on');
        open.complete();
        await expectLiveOn(second);
      });
    });

    test('waits for a refresh when there is no live one', () async {
      final first = _token('first', life: almostOver);
      final second = _token('second');
      await run(token: first, () async {
        server.refused.add(first);
        subscribe();
        await _until(() => refusals >= 2);
        await _settle();
        expect(server.tokens, [first]);
        await refreshTo(second);
        await expectLiveOn(second);
      });
    });
  });

  test(
    'a socket opened without a live token reconnects at the refresh',
    () async {
      final second = _token('second');
      await run(
        token: _token('expired', life: const Duration(minutes: -1)),
        () async {
          server.refused.add(null);
          subscribe();
          await _until(() => refusals >= 2);
          await _settle();
          expect(server.tokens, [null], reason: 'an expired token is not sent');
          await refreshTo(second);
          await expectLiveOn(second);
        },
      );
    },
  );

  test(
    'a dropped socket comes back by itself with the current token',
    () async {
      final first = _token('first');
      final second = _token('second');
      await run(token: first, () async {
        subscribe();
        await expectLiveOn(first);
        await refreshTo(second);
        await server.drop(WebSocketStatus.goingAway);
        await expectLiveOn(second, limit: _retryLimit);
        expect(server.tokens, [first, second]);
      });
    },
  );

  test('a duplicate subscription close reconnects with fresh ids', () async {
    final first = _token('first');
    await run(token: first, () async {
      subscribe();
      await expectLiveOn(first);
      await server.drop(4409);
      await _until(() => server.subscriptions.length == 4);
      expect({for (final s in server.subscriptions) s.id}, hasLength(4));
    });
  });

  group('paused in the background', () {
    test('it closes, then resumes with the current token', () async {
      final first = _token('first');
      final second = _token('second');
      await run(token: first, () async {
        final pause = container.read(subscriptionSocketPauseProvider);
        subscribe();
        await expectLiveOn(first);
        pause.pause();
        await _until(() => !server.open);
        await refreshTo(second);
        await _settle();
        expect(server.tokens, [first]);
        pause.resume();
        await expectLiveOn(second);
        expect(server.tokens, [first, second]);
      });
    });

    test('a refused socket waits for the resume to reconnect', () async {
      final first = _token('first');
      final second = _token('second');
      await run(token: first, () async {
        server.refused.add(first);
        final pause = container.read(subscriptionSocketPauseProvider);
        subscribe();
        await _until(() => refusals >= 2);
        pause.pause();
        await refreshTo(second);
        await _settle();
        expect(server.tokens, [first]);
        pause.resume();
        await expectLiveOn(second);
        expect(server.tokens, [first, second]);
      });
    });
  });

  test('an address switch drops the attempt still opening', () async {
    final first = _token('first', life: const Duration(seconds: 4));
    final second = _token('second');
    await run(token: first, () async {
      final before = server;
      final open = before.beforeOpen = Completer<void>();
      subscribe();
      await _until(() => before.attempts == 1);
      await refreshTo(second);

      server = await _SocketServer.start();
      await container
          .read(sharedPreferencesProvider)
          .setString(DBKeys.serverUrl.name, server.url);
      container.invalidate(serverUrlProvider);
      await expectLiveOn(second);

      open.complete();
      await _settle();
      expect(server.tokens, [second]);
      expect(before.subscriptions, isEmpty);
    });
  });

  test('without UI Login a refusal does not reconnect', () async {
    await run(authType: AuthType.simpleLogin, () async {
      server.refused.add(null);
      subscribe();
      await _until(() => refusals >= 2);
      await _settle();
      expect(server.tokens, [null]);
    });
  });

  group('when the app leaves the screen', () {
    late int catchUps;
    late bool needed;

    void go(List<AppLifecycleState> states) =>
        states.forEach(WidgetsBinding.instance.handleAppLifecycleStateChanged);
    void leave() => go([
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]);
    void comeBack() => go([
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]);

    Future<void> runWithIdle(Future<void> Function() body) {
      catchUps = 0;
      needed = false;
      go([AppLifecycleState.resumed]);
      return run(token: _token('first'), () async {
        final idle = SubscriptionSocketIdle(
          container,
          catchUpActivity: ChangeNotifier(),
          catchUpPending: () => needed,
          runCatchUp: () async => catchUps++,
        )..start();
        addTearDown(idle.dispose);
        await body();
      });
    }

    bool paused() => container.read(subscriptionSocketPauseProvider).paused;

    test('a cut socket waits for its return, then connects at once', () async {
      await runWithIdle(() async {
        subscribe();
        await _until(() => server.subscriptions.length == 2);
        leave();
        await server.drop(1001);
        await _until(paused);
        // Past the 5 seconds before a retry.
        await Future<void>.delayed(const Duration(milliseconds: 5500));
        expect(server.attempts, 1);
        expect(catchUps, 0);

        comeBack();
        await _until(
          () => server.subscriptions.length == 4,
          limit: const Duration(seconds: 1),
        );
        expect(server.attempts, 2);
        expect(catchUps, 1);
      });
    });

    test('back before the retry, a cut socket connects at once too', () async {
      await runWithIdle(() async {
        subscribe();
        await _until(() => server.subscriptions.length == 2);
        leave();
        await server.drop(1001);
        await _until(paused);
        comeBack();
        await _until(
          () => server.subscriptions.length == 4,
          limit: const Duration(seconds: 1),
        );
        await _settle();
        expect(server.attempts, 2);
      });
    });

    test('an attempt that hangs is replaced on return', () async {
      await runWithIdle(() async {
        final hang = server.beforeOpen = Completer<void>();
        subscribe();
        await _until(() => server.attempts == 1);
        leave();
        server.beforeOpen = null;
        comeBack();
        await _until(
          () => server.subscriptions.length == 2,
          limit: const Duration(seconds: 1),
        );
        hang.complete();
        await _settle();
        expect(server.attempts, 2);
        expect(server.subscriptions, hasLength(2));
      });
    });

    test('a socket still connected on return is kept', () async {
      await runWithIdle(() async {
        subscribe();
        await _until(() => server.subscriptions.length == 2);
        leave();
        await _settle();
        comeBack();
        await _settle();
        expect(server.attempts, 1);
        expect(catchUps, 0);
      });
    });

    test('a needed socket keeps trying, and its return catches up', () async {
      await runWithIdle(() async {
        subscribe();
        await _until(() => server.subscriptions.length == 2);
        needed = true;
        leave();
        await server.drop(1001);
        await _until(() => server.attempts == 2, limit: _retryLimit);
        expect(paused(), isFalse);
        comeBack();
        await _until(() => catchUps == 1);
      });
    });

    test('a cut on screen pauses nothing', () async {
      await runWithIdle(() async {
        subscribe();
        await _until(() => server.subscriptions.length == 2);
        await server.drop(1001);
        await _settle();
        expect(paused(), isFalse);
      });
    });
  });
}
