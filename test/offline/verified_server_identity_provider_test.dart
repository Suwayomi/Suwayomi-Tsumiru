import 'dart:async';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/domain/account_binding.dart';
import 'package:tsumiru/src/features/auth/data/auth_coordinator.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/offline/data/background/catchup_work_spec.dart';
import 'package:tsumiru/src/features/offline/data/offline_server_identity_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/utils/extensions/custom_extensions.dart';

class _IdentityRepository extends OfflineServerIdentityRepository {
  _IdentityRepository(super.client);

  Future<String> Function() resolveIdentity = () async => 'catalog-A';

  @override
  Future<String> resolve() => resolveIdentity();
}

class _Fixture {
  _Fixture(this.preferences, {this.active = address}) {
    repository = _IdentityRepository(
      GraphQLClient(
        link: Link.function((request, [forward]) async* {
          yield Response(
            response: const {},
            data: {
              '__typename': 'Query',
              'user': {
                '__typename': 'UserType',
                'id': userId,
                'username': 'reader-$userId',
                'permissions': <String>[],
                'roles': ['USER'],
              },
            },
          );
        }),
        cache: GraphQLCache(),
        defaultPolicies: DefaultPolicies(
          query: Policies(fetch: FetchPolicy.noCache),
        ),
      ),
    );
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        authTypeKeyProvider.overrideWithValue(AuthType.uiLogin),
        currentServerAddressProvider.overrideWithValue(active),
        serverIdentityAddressProvider.overrideWithValue(address),
        offlineServerIdentityRepositoryProvider.overrideWithValue(repository),
      ],
    );
  }

  /// The identity (external) address; [active] may be the LAN one.
  static const address = 'https://reader.test';
  static const lan = 'http://192.168.1.10:4567';
  final String active;
  final SharedPreferences preferences;
  late final _IdentityRepository repository;
  late final ProviderContainer container;
  int userId = 1;

  static AccountBinding binding(String account, int userId) => AccountBinding(
    address: address,
    userId: userId,
    username: 'reader-$userId',
    catalogId: 'catalog-$account',
  );

  static Future<_Fixture> create({String active = address}) async {
    FlutterSecureStorage.setMockInitialValues({
      'auth.ui.accessToken': 'A-access',
      'auth.ui.refreshToken': 'A-refresh',
      'auth.ui.accountBinding': binding(
        'A',
        1,
      ).encode(accessToken: 'A-access', refreshToken: 'A-refresh'),
    });
    SharedPreferences.setMockInitialValues({
      CatchupStateStore.identityAuthorizedKey: false,
    });
    final fixture = _Fixture(
      await SharedPreferences.getInstance(),
      active: active,
    );
    await fixture.container.read(authCredentialsStoreProvider.future);
    return fixture;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Fixture fixture;

  setUp(() async => fixture = await _Fixture.create());
  tearDown(() => fixture.container.dispose());

  test('offline access is granted only when the server matches the saved one', () async {
    expect(
      await fixture.container.read(verifiedServerInstanceIdProvider.future),
      'catalog-A',
    );
    expect(CatchupStateStore(fixture.preferences).identityAuthorized, isTrue);
    expect(
      fixture.preferences.getString(DBKeys.offlineLastServerId.name),
      'catalog-A',
    );
    expect(
      fixture.preferences.getString(DBKeys.offlineLastServerAddress.name),
      _Fixture.address,
    );

    for (final mismatch in ['account', 'catalogue']) {
      fixture.container.dispose();
      fixture = await _Fixture.create();
      await CatchupStateStore(fixture.preferences).setIdentityAuthorized(true);
      await fixture.preferences.setString(
        DBKeys.offlineLastServerId.name,
        'previous-verified',
      );
      if (mismatch == 'account') {
        fixture.userId = 2;
      } else {
        fixture.repository.resolveIdentity = () async => 'catalog-B';
      }
      await expectLater(
        fixture.container.read(verifiedServerInstanceIdProvider.future),
        throwsStateError,
      );
      expect(
        CatchupStateStore(fixture.preferences).identityAuthorized,
        isFalse,
      );
      expect(
        fixture.preferences.getString(DBKeys.offlineLastServerId.name),
        'previous-verified',
      );
      fixture.container.dispose();
    }
  });

  test('verifying over the LAN records the external address', () async {
    fixture.container.dispose();
    fixture = await _Fixture.create(active: _Fixture.lan);
    expect(
      await fixture.container.read(verifiedServerInstanceIdProvider.future),
      'catalog-A',
    );
    expect(CatchupStateStore(fixture.preferences).identityAuthorized, isTrue);
    expect(
      fixture.preferences.getString(DBKeys.offlineLastServerAddress.name),
      _Fixture.address,
    );
  });

  test('offline work waits until the server is verified after launch', () async {
    final controls = CatchupStateStore(fixture.preferences);
    await controls.setIdentityAuthorized(true);
    final epoch = controls.identityEpoch;
    await controls.setLaunchHold(true);
    // Holding new work leaves running work current.
    expect(controls.identityAuthorized, isTrue);
    expect(controls.identityEpoch, epoch);

    expect(
      await fixture.container.read(verifiedServerInstanceIdProvider.future),
      'catalog-A',
    );
    expect(controls.launchHold, isFalse);
    expect(controls.identityEpoch, epoch);
  });

  OperationMessageException refused(ServerException cause) =>
      OperationMessageException(OperationException(linkException: cause));
  final unanswered = <String, Object>{
    'the network is cut': const SocketException('Network is unreachable'),
    'the server does not answer': TimeoutException('No answer'),
    'the expired token cannot be renewed': refused(
      AccessTokenUnavailable(
        const RefreshTransientFailure(SocketException('No network')),
      ),
    ),
  };
  for (final MapEntry(key: name, value: error) in unanswered.entries) {
    test('background work goes on when $name', () async {
      final controls = CatchupStateStore(fixture.preferences);
      await controls.setIdentityAuthorized(true);
      final epoch = controls.identityEpoch;
      await controls.setLaunchHold(true);
      fixture.repository.resolveIdentity = () async => throw error;

      await expectLater(
        fixture.container.read(verifiedServerInstanceIdProvider.future),
        throwsA(anything),
      );
      expect(controls.identityAuthorized, isTrue);
      expect(controls.identityEpoch, epoch);
      // New work still waits for the first verification after a launch.
      expect(controls.launchHold, isTrue);
    });
  }

  test('no answer gives no authorization back', () async {
    final controls = CatchupStateStore(fixture.preferences);
    await controls.setIdentityAuthorized(false);
    fixture.repository.resolveIdentity = () async =>
        throw const SocketException('No network');
    await expectLater(
      fixture.container.read(verifiedServerInstanceIdProvider.future),
      throwsA(anything),
    );
    expect(controls.identityAuthorized, isFalse);
  });

  test('a session the server refuses stops background work', () async {
    final controls = CatchupStateStore(fixture.preferences);
    await controls.setIdentityAuthorized(true);
    fixture.repository.resolveIdentity = () async =>
        throw refused(AccessTokenUnavailable(const RefreshAuthFailure()));
    await expectLater(
      fixture.container.read(verifiedServerInstanceIdProvider.future),
      throwsA(anything),
    );
    expect(controls.identityAuthorized, isFalse);
  });

  test('a failed server check keeps offline work paused', () async {
    final controls = CatchupStateStore(fixture.preferences);
    await controls.setIdentityAuthorized(true);
    final epoch = controls.identityEpoch;
    await controls.setLaunchHold(true);
    fixture.repository.resolveIdentity = () async => 'catalog-B';

    await expectLater(
      fixture.container.read(verifiedServerInstanceIdProvider.future),
      throwsStateError,
    );
    expect(controls.launchHold, isTrue);
    expect(controls.identityAuthorized, isFalse);
    expect(controls.identityEpoch, epoch + 1);
  });
}
