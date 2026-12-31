// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// When a permission changed on the server reaches the app.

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
import 'package:tsumiru/src/features/account/data/account_administration.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/data/account_repository.dart';
import 'package:tsumiru/src/features/account/data/account_session_startup.dart';
import 'package:tsumiru/src/features/account/data/graphql/__generated__/account.graphql.dart';
import 'package:tsumiru/src/features/account/data/permission_refusals.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/account/domain/account_binding.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/auth/data/custom_headers_store.dart';
import 'package:tsumiru/src/features/offline/data/offline_download_permission.dart';
import 'package:tsumiru/src/features/offline/data/offline_page_store_io.dart';
import 'package:tsumiru/src/features/offline/data/offline_paths.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/offline/data/offline_runtime_storage.dart';
import 'package:tsumiru/src/features/offline/data/offline_server_identity_repository.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';
import 'package:tsumiru/src/features/settings/data/user_settings.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/credential_popup/credentials_popup.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';

import '../../../helpers/offline_test_db.dart';

class _RealHttpOverrides extends HttpOverrides {}

const _manageUsers = 'MANAGE_USERS';

String _jwt(List<String> permissions, {List<String> roles = const ['USER']}) {
  final payload = jsonEncode({
    'exp':
        DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/
        1000,
    'roles': roles,
    'permissions': permissions,
  });
  return 'e30.${base64Url.encode(utf8.encode(payload)).replaceAll('=', '')}'
      '.test-signature';
}

/// Answers like the server: the account's permissions come from its database,
/// but a request is allowed or refused by the ones in its access token.
class _Server {
  _Server(this._http) {
    _http.listen(_answer);
  }

  static Future<_Server> start() async =>
      _Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _http;
  final operations = <String>[];
  List<String> granted = [];
  List<String> roles = ['USER'];

  String get address => 'http://127.0.0.1:${_http.port}';
  int count(String operation) => operations.where((o) => o == operation).length;
  Future<void> close() => _http.close(force: true);

  Future<void> _answer(HttpRequest request) async {
    final body =
        jsonDecode(await utf8.decodeStream(request)) as Map<String, dynamic>;
    final operation =
        body['operationName'] as String? ??
        RegExp(
          r'(?:query|mutation)\s+(\w+)',
        ).firstMatch(body['query'] as String)!.group(1)!;
    operations.add(operation);
    final token = request.headers.value('authorization') ?? '';
    final claims = token.isEmpty
        ? ''
        : utf8.decode(
            base64Url.decode(base64Url.normalize(token.split('.')[1])),
          );
    final Map<String, Object?> answer = switch (operation) {
      'CurrentAccount' => {
        'data': {
          '__typename': 'Query',
          'user': {
            '__typename': 'UserType',
            'id': 1,
            'username': 'reader',
            'roles': roles,
            'permissions': granted,
          },
        },
      },
      'RefreshToken' => {
        'data': {
          '__typename': 'Mutation',
          'refreshToken': {
            '__typename': 'RefreshTokenPayload',
            'accessToken': _jwt(granted, roles: roles),
            'clientMutationId': null,
          },
        },
      },
      'Accounts' when claims.contains(_manageUsers) => {
        'data': {
          '__typename': 'Query',
          'users': {
            '__typename': 'UserNodeList',
            'nodes': <Object>[],
            'totalCount': 0,
            'pageInfo': {
              '__typename': 'PageInfo',
              'hasNextPage': false,
              'hasPreviousPage': false,
              'startCursor': null,
              'endCursor': null,
            },
          },
        },
      },
      _ => {
        'data': null,
        'errors': [
          {'message': 'Exception while fetching data (/users) : Forbidden'},
        ],
      },
    };
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(answer));
    await request.response.close();
  }
}

class _Repository extends AccountRepository {
  _Repository()
    : super(
        GraphQLClient(
          cache: GraphQLCache(),
          link: Link.function((request, [forward]) => const Stream.empty()),
        ),
      );

  int checks = 0;
  int settingsReads = 0;
  Completer<void>? gate;
  bool failing = false;
  List<Enum$UserPermission> granted = [];

  @override
  Future<Fragment$AccountSettingsDto?> settings() async {
    settingsReads++;
    return null;
  }

  @override
  Future<({AccountCapability capability, Fragment$AccountDto? user})>
  checkAccount({bool Function()? stillWanted}) async {
    checks++;
    final granted = this.granted;
    await gate?.future;
    if (failing) return (capability: AccountCapability.unknown, user: null);
    return (
      capability: AccountCapability.supported,
      user: Fragment$AccountDto(
        id: 1,
        username: 'reader',
        permissions: granted,
        roles: [Enum$UserRole.USER],
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DateTime now;

  setUp(() {
    now = DateTime(2026);
    accountAccessClock = () => now;
  });
  tearDown(() => accountAccessClock = DateTime.now);

  Future<ProviderContainer> setup({
    String? accessToken,
    String address = 'http://server',
    _Repository? repository,
    bool signedIn = true,
  }) async {
    final access = accessToken ?? _jwt(const []);
    FlutterSecureStorage.setMockInitialValues({
      if (signedIn) ...{
        'auth.ui.accessToken': access,
        'auth.ui.refreshToken': 'refresh',
        'auth.ui.accountBinding': AccountBinding(
          address: address,
          userId: 1,
          username: 'reader',
          catalogId: 'catalog',
        ).encode(accessToken: access, refreshToken: 'refresh'),
      },
    });
    SharedPreferences.setMockInitialValues({
      DBKeys.serverUrl.name: address,
      DBKeys.serverPortToggle.name: false,
    });
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        authTypeKeyProvider.overrideWithValue(AuthType.uiLogin),
        verifiedServerInstanceIdProvider.overrideWith((ref) async => 'catalog'),
        offlineActiveProvider.overrideWithValue(false),
        if (repository != null)
          accountRepositoryProvider.overrideWithValue(repository),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authCredentialsStoreProvider.future);
    // Loaded before the first request, as in main.
    await container.read(credentialsProvider.future);
    await container.read(customHttpHeadersProvider.future);
    return container;
  }

  AccountAccess access(ProviderContainer container) =>
      container.read(settledAccountAccessProvider);

  /// Keeps the account in use, as the screens do.
  void keepListening(ProviderContainer container) =>
      container.listen(settledAccountAccessProvider, (_, _) {});

  Future<void> until(bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(done(), isTrue);
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  test('a new access token does not check the account again', () async {
    final repository = _Repository();
    final container = await setup(repository: repository);
    keepListening(container);
    await container.read(accountAccessProvider.future);
    expect(repository.checks, 1);

    await container
        .read(authCredentialsStoreProvider.notifier)
        .updateUiLoginAccessToken(_jwt(const []));
    await settle();
    expect(repository.checks, 1);

    // Another sign-in does.
    await container
        .read(authCredentialsStoreProvider.notifier)
        .withIdentityChange(() async {});
    await until(() => repository.checks == 2);
  });

  testWidgets('a failed check runs again by itself, less and less often', (
    tester,
  ) async {
    final repository = _Repository()
      ..failing = true
      ..granted = [Enum$UserPermission.MANAGE_USERS];
    final container = await setup(repository: repository);
    keepListening(container);
    // Whoever waits for the check gets the failure at once.
    await expectLater(
      container.read(accountAccessProvider.future),
      throwsStateError,
    );
    expect(repository.checks, 1);

    await tester.pump(const Duration(seconds: 4));
    expect(repository.checks, 1);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(repository.checks, 2);
    await tester.pump(const Duration(seconds: 9));
    expect(repository.checks, 2);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(repository.checks, 3);
    expect(access(container).canManageUsers, isFalse);

    repository.failing = false;
    await tester.pump(const Duration(seconds: 20));
    await tester.pump();
    expect(repository.checks, 4);
    expect(access(container).canManageUsers, isTrue);

    // A check that succeeded is not repeated.
    await tester.pump(const Duration(hours: 1));
    expect(repository.checks, 4);

    // The next failure starts again with the short delay.
    repository.failing = true;
    container.invalidate(accountAccessProvider);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.checks, 5);
    expect(access(container).canManageUsers, isTrue);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(repository.checks, 6);
    container.dispose();
  });

  testWidgets('a signed-out app does not keep checking', (tester) async {
    final repository = _Repository()..failing = true;
    final container = await setup(repository: repository, signedIn: false);
    container.listen(accountAccessProvider, (_, _) {});
    await expectLater(
      container.read(accountAccessProvider.future),
      throwsStateError,
    );
    await tester.pump(const Duration(hours: 1));
    expect(repository.checks, 1);
    container.dispose();
  });

  test('a check that changes nothing refetches no settings', () async {
    final repository = _Repository();
    final container = await setup(repository: repository);
    container.listen(userSettingsProvider, (_, _) {});
    await until(() => repository.settingsReads == 1);
    container.invalidate(accountAccessProvider);
    await until(() => repository.checks == 2);
    await settle();
    expect(repository.settingsReads, 1);
  });

  test('failed checks never wait more than the maximum', () async {
    expect(
      accountCheckRetryDelay * (1 << 6),
      greaterThanOrEqualTo(accountCheckRetryMax),
    );
  });

  group('at launch', () {
    late _Repository repository;
    late ProviderContainer container;

    Future<void> launch() async {
      final startup = AccountSessionStartup(container);
      addTearDown(startup.dispose);
      await startup.start();
      await settle();
    }

    Future<void> openStorage() async {
      final root = await Directory.systemTemp.createTemp('permission-timing-');
      final paths = OfflinePaths(root.path);
      final storage = container.read(offlineRuntimeStorageProvider.notifier);
      await storage.replace(
        drain: () async {},
        open: () async => (
          db: testOfflineDatabase(),
          paths: paths,
          store: IoOfflinePageStore(paths),
        ),
      );
      addTearDown(
        () => storage.replace(drain: () async {}, open: () async => null),
      );
    }

    setUp(() async {
      repository = _Repository()
        ..granted = [Enum$UserPermission.DOWNLOAD_CHAPTERS];
      container = await setup(repository: repository);
    });

    test('the check the screens asked for is not repeated', () async {
      keepListening(container);
      await container.read(accountAccessProvider.future);
      await launch();
      expect(repository.checks, 1);
      expect(
        access(container).allows(Enum$UserPermission.DOWNLOAD_CHAPTERS),
        isTrue,
      );

      now = now.add(accountAccessReuse);
      await container.read(refreshAccountAccessProvider)();
      expect(repository.checks, 2);

      // The device clock was set back.
      now = now.subtract(const Duration(days: 1));
      await container.read(refreshAccountAccessProvider)();
      expect(repository.checks, 3);
    });

    test('nor is it repeated while it runs', () async {
      repository.gate = Completer();
      keepListening(container);
      await until(() => repository.checks == 1);
      final launched = launch();
      await settle();
      repository.gate!.complete();
      await launched;
      expect(repository.checks, 1);
    });

    test('a refusal while it runs makes it out of date', () async {
      final gate = repository.gate = Completer();
      keepListening(container);
      await until(() => repository.checks == 1);
      repository
        ..gate = null
        ..granted = [];
      container.read(permissionRefusalsProvider.notifier).add();
      final checked = container.read(refreshAccountAccessProvider)();
      gate.complete();
      expect(
        (await checked).allows(Enum$UserPermission.DOWNLOAD_CHAPTERS),
        isFalse,
      );
      expect(repository.checks, 2);
    });

    test('downloads paused for a permission get a new check', () async {
      await openStorage();
      keepListening(container);
      await container.read(accountAccessProvider.future);
      await pauseDownloadsForPermission(container.read);
      await verifyDownloadPermission(container.read);
      expect(repository.checks, 2);
      expect(downloadsPausedForPermission(container.read), isFalse);
    });

    test('a storage opened since gets the answer recorded', () async {
      repository.granted = [];
      keepListening(container);
      await container.read(accountAccessProvider.future);
      await openStorage();
      expect(downloadsPausedForPermission(container.read), isFalse);
      await container.read(refreshAccountAccessProvider)();
      expect(repository.checks, 2);
      expect(downloadsPausedForPermission(container.read), isTrue);
    });
  });

  test('coming back to the app checks the account', () async {
    final repository = _Repository();
    final container = await setup(repository: repository);
    final startup = AccountSessionStartup(container);
    addTearDown(startup.dispose);
    await startup.start();
    final atLaunch = repository.checks;
    void comeBack() {
      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }

    // Right after a check, its answer is still good.
    comeBack();
    await settle();
    expect(repository.checks, atLaunch);

    now = now.add(accountAccessReuse);
    repository.granted = [Enum$UserPermission.MANAGE_USERS];
    comeBack();
    await until(() => access(container).canManageUsers);
    expect(repository.checks, atLaunch + 1);

    // An unreachable server is checked when it answers again.
    now = now.add(accountAccessReuse);
    container.read(serverUnreachableProvider.notifier).set(true);
    comeBack();
    await settle();
    expect(repository.checks, atLaunch + 1);
    container.read(serverUnreachableProvider.notifier).set(false);
    await until(() => repository.checks > atLaunch + 1);
  });

  group('with a server', () {
    late _Server server;

    Future<void> run(Future<void> Function() body) =>
        HttpOverrides.runZoned(() async {
          server = await _Server.start();
          try {
            await body();
          } finally {
            await server.close();
          }
        }, createHttpClient: _RealHttpOverrides().createHttpClient);

    test('a new permission comes with a token that carries it', () async {
      await run(() async {
        server.granted = [_manageUsers];
        final container = await setup(address: server.address);
        keepListening(container);
        await container.read(accountAccessProvider.future);
        expect(access(container).canManageUsers, isTrue);
        expect(server.operations, ['CurrentAccount', 'RefreshToken']);

        final users = accountUsersProvider((search: '', after: null));
        container.listen(users, (_, _) {});
        await container.read(users.future);

        // The token has it now, so the next check asks for no other.
        container.invalidate(accountAccessProvider);
        await container.read(accountAccessProvider.future);
        expect(server.count('RefreshToken'), 1);
        // Nor does it load the users again.
        await settle();
        expect(server.count('Accounts'), 1);
      });
    });

    test('an account made administrator gets a new token', () async {
      await run(() async {
        server.roles = ['ADMIN'];
        final container = await setup(address: server.address);
        keepListening(container);
        await container.read(accountAccessProvider.future);
        expect(server.operations, ['CurrentAccount', 'RefreshToken']);

        // An administrator needs no permission of its own in the token.
        server.granted = [_manageUsers];
        container.invalidate(accountAccessProvider);
        await container.read(accountAccessProvider.future);
        expect(server.count('RefreshToken'), 1);
      });
    });

    test('a refusal by the server checks the account', () async {
      await run(() async {
        server.granted = [_manageUsers];
        final container = await setup(
          address: server.address,
          accessToken: _jwt(const [_manageUsers]),
        );
        final startup = AccountSessionStartup(container);
        addTearDown(startup.dispose);
        await startup.start();
        await until(() => access(container).canManageUsers);
        await settle();
        final atLaunch = server.count('CurrentAccount');

        // Taken back by an administrator, then a new token without it.
        server.granted = [];
        await container
            .read(authCredentialsStoreProvider.notifier)
            .updateUiLoginAccessToken(_jwt(const []));
        await settle();
        expect(access(container).canManageUsers, isTrue);

        Future<void> refused() => expectLater(
          container.read(accountRepositoryProvider).users(first: 25),
          throwsA(anything),
        );
        await refused();
        await until(() => !access(container).canManageUsers);
        expect(server.count('CurrentAccount'), atLaunch + 1);
      });
    });

    test('repeated refusals do not check on every answer', () async {
      await run(() async {
        final container = await setup(address: server.address);
        final startup = AccountSessionStartup(container);
        addTearDown(startup.dispose);
        await startup.start();
        await settle();
        final atLaunch = server.count('CurrentAccount');
        Future<void> refused() async {
          await container
              .read(graphQlClientProvider)
              .query(QueryOptions(document: gql('query Refused { users }')));
          await settle();
        }

        await refused();
        await refused();
        await refused();
        expect(server.count('CurrentAccount'), atLaunch + 1);

        now = now.add(accountAccessReuse);
        await refused();
        expect(server.count('CurrentAccount'), atLaunch + 2);

        // The device clock was set back.
        now = now.subtract(const Duration(days: 1));
        await refused();
        expect(server.count('CurrentAccount'), atLaunch + 3);
      });
    });
  });
}
