// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// When the app verifies that the server and the account are still the same.

import 'dart:async';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/data/account_session_startup.dart';
import 'package:tsumiru/src/features/account/domain/account_binding.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/migration/data/migration_repository.dart';
import 'package:tsumiru/src/features/offline/data/background/catchup_work_spec.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/offline/data/offline_server_identity_repository.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/utils/network/check_retry.dart';

class _Endpoint extends ServerEndpointResolver {
  @override
  String? build() => 'http://server';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences preferences;
  late ProviderContainer container;
  late List<String> requests;
  late String catalogue;
  late bool failing;
  late int launches;
  late DateTime now;

  setUp(() {
    now = DateTime(2026);
    accountAccessClock = () => now;
  });
  tearDown(() => accountAccessClock = DateTime.now);

  int count(String operation) => requests.where((r) => r == operation).length;
  int verifications() => count('OfflineServerIdentity');
  bool authorized() => CatchupStateStore(preferences).identityAuthorized;
  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 50));

  Future<void> setup({
    AuthType mode = AuthType.uiLogin,
    bool signedIn = true,
  }) async {
    requests = [];
    catalogue = 'catalog';
    failing = false;
    launches = 0;
    FlutterSecureStorage.setMockInitialValues({
      if (signedIn) ...{
        'auth.ui.accessToken': 'access',
        'auth.ui.refreshToken': 'refresh',
        'auth.ui.accountBinding': const AccountBinding(
          address: 'http://server',
          userId: 2,
          username: 'reader',
          catalogId: 'catalog',
        ).encode(accessToken: 'access', refreshToken: 'refresh'),
      },
    });
    SharedPreferences.setMockInitialValues({});
    preferences = await SharedPreferences.getInstance();
    final client = GraphQLClient(
      cache: GraphQLCache(),
      defaultPolicies: DefaultPolicies(
        query: Policies(fetch: FetchPolicy.noCache),
      ),
      link: Link.function((request, [forward]) async* {
        final operation = request.operation.document.definitions
            .whereType<OperationDefinitionNode>()
            .single
            .name!
            .value;
        requests.add(operation);
        if (failing) {
          yield const Response(
            response: {},
            errors: [GraphQLError(message: 'Internal error')],
          );
          return;
        }
        yield Response(
          response: const {},
          data: {
            '__typename': 'Query',
            if (operation == 'OfflineServerIdentity')
              'metas': {
                '__typename': 'MetaTypeConnection',
                'nodes': [
                  {
                    '__typename': 'GlobalMetaType',
                    'key': 'tsumiru_server_instance_id',
                    'value': catalogue,
                  },
                ],
              }
            else
              'user': {
                '__typename': 'UserType',
                'id': 2,
                'username': 'reader',
                'roles': ['USER'],
                'permissions': <String>[],
              },
          },
        );
      }),
    );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        authTypeKeyProvider.overrideWithValue(mode),
        serverEndpointResolverProvider.overrideWith(_Endpoint.new),
        currentServerAddressProvider.overrideWithValue('http://server'),
        serverIdentityAddressProvider.overrideWithValue('http://server'),
        unauthenticatedGraphQlClientProvider.overrideWithValue(client),
        graphQlClientProvider.overrideWithValue(client),
        offlineActiveProvider.overrideWithValue(false),
        // The launch steps look for an interrupted migration.
        migrationRepositoryProvider.overrideWith((ref) {
          launches++;
          throw StateError('No migration here');
        }),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authCredentialsStoreProvider.future);
  }

  Future<void> launch() async {
    // The screens ask for the account at once.
    container.listen(settledAccountAccessProvider, (_, _) {});
    final startup = AccountSessionStartup(container);
    addTearDown(startup.dispose);
    await startup.start();
    await settle();
  }

  test('a launch verifies the server once', () async {
    await setup();
    await launch();
    expect(verifications(), 1);
    // One for the permissions, one to prove the account.
    expect(count('CurrentAccount'), 2);
    expect(launches, 1);
    expect(authorized(), isTrue);
  });

  test('a startup verifies again what was verified before it', () async {
    await setup();
    container.listen(verifiedServerInstanceIdProvider, (_, _) {});
    await container.read(verifiedServerInstanceIdProvider.future);
    expect(verifications(), 1);
    await launch();
    expect(verifications(), 2);
  });

  test('a new connection verifies again', () async {
    await setup();
    await launch();
    requests.clear();
    final socket = StreamController<SocketConnectionState>(sync: true);
    addTearDown(socket.close);
    container
        .read(subscriptionSocketPauseProvider)
        .track(socket, socket.stream);
    void connect() => socket
      ..add(SocketConnectionState.connecting)
      ..add(SocketConnectionState.connected);
    // The connection made at launch.
    connect();
    await settle();
    expect(requests, isEmpty);

    now = now.add(accountAccessReuse);
    connect();
    connect();
    await settle();
    expect(verifications(), 1);
    expect(authorized(), isTrue);

    // The device clock was set back.
    now = now.subtract(const Duration(days: 1));
    connect();
    await settle();
    expect(verifications(), 2);

    catalogue = 'other';
    now = now.add(accountAccessReuse);
    connect();
    await settle();
    expect(authorized(), isFalse);
    expect(container.read(verifiedServerInstanceIdProvider).hasError, isTrue);
    // Its own retry verifies again, however often the socket reconnects.
    requests.clear();
    now = now.add(accountAccessReuse);
    connect();
    await settle();
    expect(requests, isEmpty);
  });

  test('without accounts a new connection verifies nothing', () async {
    await setup(mode: AuthType.none);
    await launch();
    requests.clear();
    now = now.add(accountAccessReuse);
    container.read(socketConnectionsProvider.notifier).add();
    await settle();
    expect(requests, isEmpty);
  });

  test('a new access token verifies only an old verification again', () async {
    await setup();
    await launch();
    requests.clear();
    final states = <AsyncValue<String>>[];
    container.listen(
      verifiedServerInstanceIdProvider,
      (_, next) => states.add(next),
    );
    await container
        .read(authCredentialsStoreProvider.notifier)
        .updateUiLoginAccessToken('renewed');
    await settle();
    expect(requests, isEmpty);
    // Offline work would be refused while it loads.
    expect(states, isEmpty);

    // Without a socket to tell a server change, an old proof is made again.
    now = now.add(identityCheckMaxAge);
    await container
        .read(authCredentialsStoreProvider.notifier)
        .updateUiLoginAccessToken('renewed again');
    await settle();
    expect(verifications(), 1);
  });

  test('an account change verifies again', () async {
    await setup();
    await launch();
    requests.clear();
    await container
        .read(authCredentialsStoreProvider.notifier)
        .withIdentityChange(() async {});
    await settle();
    expect(verifications(), greaterThan(0));
  });

  for (final mode in [AuthType.uiLogin, AuthType.none]) {
    testWidgets('a failed verification runs again by itself (${mode.name})', (
      tester,
    ) async {
      await setup(mode: mode);
      failing = true;
      container.listen(
        verifiedServerInstanceIdProvider,
        (_, _) {},
        onError: (_, _) {},
      );
      await expectLater(
        container.read(verifiedServerInstanceIdProvider.future),
        throwsA(anything),
      );
      expect(authorized(), isFalse);
      requests.clear();
      await tester.pump(checkRetryDelay - const Duration(seconds: 1));
      expect(requests, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(requests, isNotEmpty);
      expect(authorized(), isFalse);

      requests.clear();
      failing = false;
      await tester.pump(checkRetryDelay * 2);
      await tester.pump(const Duration(milliseconds: 1));
      expect(verifications(), 1);
      expect(authorized(), isTrue);

      await tester.pump(const Duration(hours: 1));
      expect(verifications(), 1);
      container.dispose();
    });
  }

  testWidgets('an unreachable server is not asked again and again', (
    tester,
  ) async {
    await setup();
    failing = true;
    container.listen(
      verifiedServerInstanceIdProvider,
      (_, _) {},
      onError: (_, _) {},
    );
    await expectLater(
      container.read(verifiedServerInstanceIdProvider.future),
      throwsA(anything),
    );
    container.read(serverUnreachableProvider.notifier).set(true);
    requests.clear();
    await tester.pump(const Duration(hours: 1));
    expect(requests, isEmpty);
    container.dispose();
  });

  testWidgets('a signed-out app does not keep verifying', (tester) async {
    await setup(signedIn: false);
    var results = 0;
    container.listen(
      verifiedServerInstanceIdProvider,
      (_, next) => results += next.isLoading ? 0 : 1,
      onError: (_, _) => results++,
    );
    await expectLater(
      container.read(verifiedServerInstanceIdProvider.future),
      throwsStateError,
    );
    results = 0;
    await tester.pump(const Duration(hours: 1));
    expect(results, 0);
    container.dispose();
  });

  test('a verification that recovers runs the launch steps', () async {
    await setup();
    failing = true;
    await launch();
    expect(launches, 0);

    failing = false;
    requests.clear();
    // What the retry does.
    container.invalidate(verifiedServerInstanceIdProvider);
    await settle();
    expect(launches, 1);
    expect(verifications(), 1);
  });

  test('failed checks never wait more than the maximum', () {
    final backoff = CheckRetryBackoff();
    final delays = [for (var i = 0; i < 9; i++) backoff.nextDelay()];
    expect(delays.first, checkRetryDelay);
    expect(delays[1], checkRetryDelay * 2);
    expect(delays.last, checkRetryMax);
    backoff.succeeded();
    expect(backoff.nextDelay(), checkRetryDelay);
  });
}
