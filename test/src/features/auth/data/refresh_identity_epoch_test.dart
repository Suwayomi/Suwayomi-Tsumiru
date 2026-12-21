import 'dart:async';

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
import 'package:tsumiru/src/features/auth/data/secure_credentials_provider.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/utils/network/first_endpoint_selection.dart';

class _DelayedRefresh extends Link {
  final requested = Completer<Request>();
  final response = Completer<Response>();

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    requested.complete(request);
    yield await response.future;
  }
}

class _ControlledSecureStorage extends FlutterSecureStorage {
  String? blockedOperation;
  final entered = Completer<void>();
  final release = Completer<void>();

  Future<void> _wait(String operation, String key) async {
    if (blockedOperation != operation || key != 'auth.ui.accessToken') return;
    blockedOperation = null;
    entered.complete();
    await release.future;
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    await _wait('write', key);
    await super.write(
      key: key,
      value: value,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    await _wait('delete', key);
    await super.delete(
      key: key,
      iOptions: iOptions,
      aOptions: aOptions,
      lOptions: lOptions,
      webOptions: webOptions,
      mOptions: mOptions,
      wOptions: wOptions,
    );
  }
}

Response _success(String accessToken) => Response(
  data: {
    '__typename': 'Mutation',
    'refreshToken': {
      '__typename': 'RefreshTokenPayload',
      'accessToken': accessToken,
    },
  },
  response: const {},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late AuthCredentialsStore store;
  late _DelayedRefresh link;
  late GraphQLClient client;
  late _ControlledSecureStorage storage;
  // The post-handover client a discarded refresh retries through.
  final retryClient = GraphQLClient(
    link: Link.function((request, [forward]) {
      return Stream.value(_success('account-a-retried'));
    }),
    cache: GraphQLCache(),
  );

  setUp(() async {
    debugResetAuthCoordinatorSingleFlight();
    FlutterSecureStorage.setMockInitialValues({
      'auth.ui.accessToken': 'account-a-access',
      'auth.ui.refreshToken': 'account-a-refresh',
    });
    SharedPreferences.setMockInitialValues({
      DBKeys.authType.name: AuthType.uiLogin.index,
    });
    final prefs = await SharedPreferences.getInstance();
    storage = _ControlledSecureStorage();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        secureStorageProvider.overrideWithValue(storage),
        unauthenticatedGraphQlClientProvider.overrideWithValue(retryClient),
      ],
    );
    await container.read(authCredentialsStoreProvider.future);
    store = container.read(authCredentialsStoreProvider.notifier);
    link = _DelayedRefresh();
    client = GraphQLClient(link: link, cache: GraphQLCache());
  });

  tearDown(() {
    container.dispose();
    debugResetAuthCoordinatorSingleFlight();
  });

  test("a refresh for the next account saves its own token while the previous account's refresh fails", () async {
    final oldRefresh = container
        .read(authCoordinatorProvider.notifier)
        .refreshUiAccessToken(gqlClient: client);
    await link.requested.future;
    await store.retire();
    container.dispose();
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        secureStorageProvider.overrideWithValue(storage),
      ],
    );
    await container.read(authCredentialsStoreProvider.future);
    store = container.read(authCredentialsStoreProvider.notifier);
    await store.saveUiLoginTokens(
      accessToken: 'account-b-access',
      refreshToken: 'account-b-refresh',
    );
    var callsB = 0;
    final clientB = GraphQLClient(
      link: Link.function((request, [forward]) {
        callsB++;
        return Stream.value(_success('account-b-refreshed'));
      }),
      cache: GraphQLCache(),
    );
    final newRefresh = container
        .read(authCoordinatorProvider.notifier)
        .refreshUiAccessToken(gqlClient: clientB);
    await pumpEventQueue();
    link.response.complete(_success('account-a-refreshed'));
    final resultB = await newRefresh;
    expect(await oldRefresh, isA<RefreshTransientFailure>());
    expect(callsB, 1);
    expect(resultB, isA<RefreshSuccess>());
    expect(
      await storage.read(key: 'auth.ui.accessToken'),
      'account-b-refreshed',
    );
    expect(
      await storage.read(key: 'auth.ui.refreshToken'),
      'account-b-refresh',
    );
  });

  Future<void> expectAccountB() async {
    final credentials = await container.read(
      authCredentialsStoreProvider.future,
    );
    expect(credentials.uiAccessToken, 'account-b-access');
    expect(credentials.uiRefreshToken, 'account-b-refresh');
    final secure = container.read(secureStorageProvider);
    expect(await secure.read(key: 'auth.ui.accessToken'), 'account-b-access');
    expect(await secure.read(key: 'auth.ui.refreshToken'), 'account-b-refresh');
    expect(container.read(needsReauthProvider), isFalse);
  }

  Future<void> saveAccountB() => store.saveUiLoginTokens(
    accessToken: 'account-b-access',
    refreshToken: 'account-b-refresh',
    forEpoch: store.serverEpoch,
  );

  test(
    'login submitted during another identity change never sends credentials',
    () async {
      final entered = Completer<void>();
      final release = Completer<void>();
      final transition = store.withIdentityChange(() async {
        entered.complete();
        await release.future;
        await saveAccountB();
      });
      await entered.future;
      link.response.complete(
        Response(
          data: {
            '__typename': 'Mutation',
            'login': {
              '__typename': 'LoginPayload',
              'accessToken': 'A',
              'refreshToken': 'R-A',
            },
          },
          response: const {},
        ),
      );
      final attempted = container
          .read(authCoordinatorProvider.notifier)
          .loginUi(
            gqlClient: client,
            username: 'old-reader',
            password: 'old-password',
          );
      final rejected = expectLater(attempted, throwsStateError);
      release.complete();
      await Future.wait([transition, rejected]);
      expect(link.requested.isCompleted, isFalse);
      await expectAccountB();
    },
  );

  group('endpoint handover', () {
    test('a refresh due at launch waits for the server address to be chosen and survives the handover', () async {
      final selection = container.read(firstEndpointSelectionProvider)
        ..announce();
      var requests = 0;
      final launchClient = GraphQLClient(
        link: Link.function((request, [forward]) {
          requests++;
          return Stream.value(_success('account-a-refreshed'));
        }),
        cache: GraphQLCache(),
      );
      final refresh = container
          .read(authCoordinatorProvider.notifier)
          .refreshUiAccessToken(gqlClient: launchClient, trigger: 'timer');
      await pumpEventQueue();
      expect(requests, 0, reason: 'the selection may still switch address');

      // The selection hands over from the saved LAN address.
      await store.withIdentityChange(() async {}, preserveSession: true);
      selection.settle();

      final outcome = await refresh;
      expect(outcome, isA<RefreshSuccess>());
      expect(requests, 1, reason: 'sent once, after the handover');
      expect(
        await storage.read(key: 'auth.ui.accessToken'),
        'account-a-refreshed',
      );
    });

    test(
      'a fixed-URL refresh still retries after a handover during the hold',
      () async {
        final selection = container.read(firstEndpointSelectionProvider)
          ..announce();
        var staleCalls = 0;
        final staleClient = GraphQLClient(
          link: Link.function((request, [forward]) {
            staleCalls++;
            return Stream.error(Exception('stale LAN failed'));
          }),
          cache: GraphQLCache(),
        );
        final refresh = container
            .read(authCoordinatorProvider.notifier)
            .refreshUiAccessToken(
              gqlClient: staleClient,
              trigger: 'request-retry',
            );
        await pumpEventQueue();
        expect(staleCalls, 0);

        await store.withIdentityChange(() async {}, preserveSession: true);
        selection.settle();

        final outcome = await refresh;
        expect(outcome, isA<RefreshSuccess>());
        expect(staleCalls, 1);
        expect(
          await storage.read(key: 'auth.ui.accessToken'),
          'account-a-retried',
        );
      },
    );
  });
}
