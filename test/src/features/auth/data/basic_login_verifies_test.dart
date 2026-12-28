// Copyright (c) 2026 Contributors to the Suwayomi project

import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/auth/data/auth_coordinator.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/auth/data/auth_state.dart';
import 'package:tsumiru/src/features/auth/data/basic_credentials_rejected.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/credential_popup/credentials_popup.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

class _RealHttpOverrides extends HttpOverrides {}

/// A server that only accepts one Basic credential, like basic_auth does.
Future<HttpServer> _basicAuthServer(String expected) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    if (header != 'Basic $expected') {
      request.response.statusCode = 401;
      request.response.headers.set('WWW-Authenticate', 'Basic');
      await request.response.close();
      return;
    }
    request.response.headers.contentType = ContentType.json;
    request.response.write(
      jsonEncode({
        'data': {
          'downloadStatus': {'__typename': 'DownloadStatus'},
        },
      }),
    );
    await request.response.close();
  });
  return server;
}

/// A Simple Login server that accepts [password] and answers the API only to that session.
Future<HttpServer> _simpleLoginServer(
  String password,
  List<String> signIns,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  const loginForm = '<input name="user"><input name="pass">';
  server.listen((request) async {
    final response = request.response;
    if (request.uri.path == '/suwayomi/login.html') {
      if (request.method == 'POST') {
        final form = Uri.splitQueryString(
          await utf8.decoder.bind(request).join(),
        );
        signIns.add(form['user']!);
        if (form['pass'] == password) {
          response
            ..statusCode = HttpStatus.seeOther
            ..headers.set(HttpHeaders.locationHeader, '/')
            ..headers.add(
              HttpHeaders.setCookieHeader,
              'JSESSIONID=fresh; Path=/',
            );
        } else {
          response.write(loginForm);
        }
      } else {
        response.write(loginForm);
      }
    } else {
      response.headers.contentType = ContentType.json;
      response.write(
        request.headers.value(HttpHeaders.cookieHeader) == 'JSESSIONID=fresh'
            ? '{"data":{"downloadStatus":{"__typename":"DownloadStatus"}}}'
            : '{"data":null,"errors":[{"message":"Unauthorized",'
                  '"extensions":{"http":{"status":401}}}]}',
      );
    }
    await response.close();
  });
  return server;
}

Future<ProviderContainer> _containerFor(
  HttpServer server, [
  Map<String, Object> extraPreferences = const {},
]) async {
  FlutterSecureStorage.setMockInitialValues({});
  SharedPreferences.setMockInitialValues({
    DBKeys.serverUrl.name: 'http://127.0.0.1:${server.port}',
    DBKeys.serverExternalUrl.name: 'http://127.0.0.1:${server.port}',
    DBKeys.serverPortToggle.name: false,
    ...extraPreferences,
  });
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(
        await SharedPreferences.getInstance(),
      ),
    ],
  );
  await container.read(authCredentialsStoreProvider.future);
  await container.read(credentialsProvider.future);
  return container;
}

Map<String, Object> _simpleSession(HttpServer server) => {
  DBKeys.serverUrl.name: 'http://127.0.0.1:${server.port}/suwayomi',
  DBKeys.serverExternalUrl.name: 'http://127.0.0.1:${server.port}/suwayomi',
  DBKeys.authType.name: AuthType.simpleLogin.index,
  DBKeys.authUsername.name: 'aaron',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final good = base64.encode(utf8.encode('admin:adminwords'));

  test('only a verified Basic password is stored', () async {
    final server = await _basicAuthServer(good);
    addTearDown(() => server.close(force: true));
    await HttpOverrides.runZoned(() async {
      final container = await _containerFor(server);
      addTearDown(container.dispose);
      await expectLater(
        container
            .read(authCoordinatorProvider.notifier)
            .loginBasic(
              serverBaseUrl: 'http://127.0.0.1:${server.port}',
              username: 'admin',
              // One key off, exactly the typo that reported a successful sign-in
              // and then 401'd every request.
              password: 'adminqords',
            ),
        throwsA(isA<BasicCredentialsRejected>()),
      );
      expect(container.read(credentialsProvider).value, isNull);

      await container
          .read(authCoordinatorProvider.notifier)
          .loginBasic(
            serverBaseUrl: 'http://127.0.0.1:${server.port}',
            username: 'admin',
            password: 'adminwords',
          );
      expect(container.read(credentialsProvider).value, 'Basic $good');
    }, createHttpClient: _RealHttpOverrides().createHttpClient);
  });


  final probe = QueryOptions(
    document: gql('query { downloadStatus { __typename } }'),
  );

  test('an ended simple login session signs in again with the saved password', () async {
    final signIns = <String>[];
    final server = await _simpleLoginServer('hunter2', signIns);
    addTearDown(() => server.close(force: true));
    await HttpOverrides.runZoned(() async {
      final container = await _containerFor(server, _simpleSession(server));
      addTearDown(container.dispose);
      await container
          .read(authCredentialsStoreProvider.notifier)
          .saveSimpleLoginCookie('JSESSIONID=stale', password: 'hunter2');

      final result = await container
          .read(graphQlClientProvider)
          .query(probe);

      expect(result.hasException, isFalse);
      expect(signIns, ['aaron']);
      final saved = await container.read(authCredentialsStoreProvider.future);
      expect(saved.simpleLoginCookie, 'JSESSIONID=fresh');
    }, createHttpClient: _RealHttpOverrides().createHttpClient);
  });

  test('a rejected saved password is deleted and never tried again', () async {
    final signIns = <String>[];
    final server = await _simpleLoginServer('hunter2', signIns);
    addTearDown(() => server.close(force: true));
    await HttpOverrides.runZoned(() async {
      final container = await _containerFor(server, _simpleSession(server));
      addTearDown(container.dispose);
      final store = container.read(authCredentialsStoreProvider.notifier);
      await store.saveSimpleLoginCookie('JSESSIONID=stale', password: 'wrong');
      final client = container.read(graphQlClientProvider);

      expect((await client.query(probe)).hasException, isTrue);
      expect((await client.query(probe)).hasException, isTrue);

      expect(signIns, ['aaron']);
      expect(container.read(needsReauthProvider), isTrue);
      expect(store.simpleLoginPassword, isNull);
    }, createHttpClient: _RealHttpOverrides().createHttpClient);
  });
}
