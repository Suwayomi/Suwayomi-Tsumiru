// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// The app's GraphQL client starts the fallback delay of the held launch work.
// It talks to a local server, so the test binding's HTTP stub is taken out.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/utils/network/first_screen_load.dart';

class _Session extends AuthCredentialsStore {
  @override
  Future<AuthCredentialsState> build() async => const AuthCredentialsState();
}

void main() {
  late HttpServer server;
  late ProviderContainer container;
  late Map<String, Object?> answer;

  HttpOverrides? stub;

  setUp(() async {
    stub = HttpOverrides.current;
    HttpOverrides.global = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      await request.drain<void>();
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(answer));
      await request.response.close();
    });
    SharedPreferences.setMockInitialValues({
      DBKeys.serverUrl.name: 'http://127.0.0.1:${server.port}',
      DBKeys.serverPortToggle.name: false,
    });
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authCredentialsStoreProvider.overrideWith(_Session.new),
        firstScreenLoadProvider.overrideWith((ref) {
          final firstScreen = FirstScreenLoad(
            fallbackDelay: const Duration(milliseconds: 50),
          );
          ref.onDispose(firstScreen.dispose);
          return firstScreen;
        }),
      ],
    );
    await container.read(authCredentialsStoreProvider.future);
    container.listen(graphQlClientProvider, (_, _) {});
  });
  tearDown(() async {
    container.dispose();
    await server.close(force: true);
    HttpOverrides.global = stub;
  });

  Future<QueryResult> query() => container
      .read(graphQlClientProvider)
      .query(
        QueryOptions(
          document: gql('query Reach { reach }'),
          fetchPolicy: FetchPolicy.noCache,
        ),
      );

  Future<bool> heldWorkStarted() async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    return container.read(firstScreenLoadProvider).isSettled;
  }

  test('an answer to any request starts it', () async {
    answer = {
      'data': {'reach': true},
    };
    expect((await query()).hasException, isFalse);
    await container
        .read(firstScreenLoadProvider)
        .wait()
        .timeout(const Duration(seconds: 10));
  });

  test('an answer that is only an error does not', () async {
    answer = {
      'errors': [
        {'message': 'boom'},
      ],
    };
    expect((await query()).hasException, isTrue);
    expect(await heldWorkStarted(), isFalse);
  });

  test('a server out of reach does not', () async {
    await server.close(force: true);
    expect((await query()).hasException, isTrue);
    expect(await heldWorkStarted(), isFalse);
  });
}
