// A server switch must clear stored credentials so A's secrets never reach B.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/auth/data/secure_credentials_provider.dart';
import 'package:tsumiru/src/features/local_server/data/local_server_controller.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/credential_popup/credentials_popup.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/utils/network/endpoint_selection.dart';
import 'package:tsumiru/src/utils/network/server_instance_lock.dart';
import 'package:tsumiru/src/utils/network/server_instance_pin.dart';

class _InMemorySecureStorage implements FlutterSecureStorage {
  final _store = <String, String>{};
  @override
  Future<void> write({
    required String key,
    required String? value,
    iOptions,
    aOptions,
    lOptions,
    webOptions,
    mOptions,
    wOptions,
  }) async {
    value == null ? _store.remove(key) : _store[key] = value;
  }

  @override
  Future<String?> read({
    required String key,
    iOptions,
    aOptions,
    lOptions,
    webOptions,
    mOptions,
    wOptions,
  }) async => _store[key];

  @override
  Future<void> delete({
    required String key,
    iOptions,
    aOptions,
    lOptions,
    webOptions,
    mOptions,
    wOptions,
  }) async {
    _store.remove(key);
  }

  @override
  noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName} not stubbed');
}

Future<ProviderContainer> _container({bool localServer = false}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [
      secureStorageProvider.overrideWithValue(_InMemorySecureStorage()),
      sharedPreferencesProvider.overrideWithValue(prefs),
      if (localServer) localServerEnabledProvider.overrideWithValue(true),
    ],
  );
  addTearDown(c.dispose);
  await c.read(authCredentialsStoreProvider.future);
  return c;
}

void main() {
  test(
    'a host or port switch clears credentials; same-host edits keep them',
    () async {
      final c = await _container();
      // Keep providers alive across updates (real watchers would in the app).
      c.listen(serverUrlProvider, (_, _) {}, fireImmediately: true);
      c.listen(credentialsProvider, (_, _) {}, fireImmediately: true);
      c.listen(serverPortProvider, (_, _) {}, fireImmediately: true);
      c.listen(serverLanUrlProvider, (_, _) {}, fireImmediately: true);
      final store = c.read(authCredentialsStoreProvider.notifier);
      final serverUrl = c.read(serverUrlProvider.notifier);

      // Establish host A, then seed credentials against it.
      await serverUrl.update('http://192.168.1.10:4567');
      await store.saveSimpleLoginCookie('JSESSIONID=abc', password: 'hunter2');
      await c.read(credentialsProvider.notifier).set('Basic abc123');
      c.read(serverLanUrlProvider.notifier).update('http://192.168.1.20:4567');

      // Same host (trailing slash / path change) — credentials survive.
      await serverUrl.update('http://192.168.1.10:4567/manga');
      await Future<void>.delayed(Duration.zero);
      var state = await c.read(authCredentialsStoreProvider.future);
      expect(state.simpleLoginCookie, 'JSESSIONID=abc');
      expect(await c.read(credentialsProvider.future), 'Basic abc123');
      expect(c.read(serverLanUrlProvider), 'http://192.168.1.20:4567');

      // Different host — every credential cleared, including the Basic header.
      await serverUrl.update('http://10.0.0.5:4567');
      await Future<void>.delayed(Duration.zero);
      state = await c.read(authCredentialsStoreProvider.future);
      expect(state.simpleLoginCookie, isNull);
      expect(store.simpleLoginPassword, isNull);
      expect(await c.read(credentialsProvider.future), isNull);
      expect(c.read(serverLanUrlProvider), isNull);

      // Changing the server port also clears them.
      final port = c.read(serverPortProvider.notifier);
      await port.update(4567);
      await store.saveSimpleLoginCookie('JSESSIONID=pw');
      await port.update(4568);
      await Future<void>.delayed(Duration.zero);
      state = await c.read(authCredentialsStoreProvider.future);
      expect(state.simpleLoginCookie, isNull);
    },
  );

  test(
    'accepting another server at the address keeps the addresses only',
    () async {
      const url = 'http://192.168.1.10:4567';
      final c = await _container();
      c.listen(serverExternalUrlProvider, (_, _) {}, fireImmediately: true);
      c.listen(credentialsProvider, (_, _) {}, fireImmediately: true);
      final external = c.read(serverExternalUrlProvider.notifier);
      await external.update(url);
      final prefs = c.read(sharedPreferencesProvider);
      c.listen(serverLanUrlProvider, (_, _) {}, fireImmediately: true);
      c.read(serverLanUrlProvider.notifier).update('http://192.168.1.20:4567');
      await pinServerInstanceId(prefs, url, 'server-a');
      await keepProvenCatalogueId(prefs, url, 'catalog-A');
      final store = c.read(authCredentialsStoreProvider.notifier);
      await store.saveSimpleLoginCookie('JSESSIONID=abc');
      await c.read(credentialsProvider.notifier).set('Basic abc123');

      await external.acceptServerAtAddress();

      final state = await c.read(authCredentialsStoreProvider.future);
      expect(state.simpleLoginCookie, isNull);
      expect(await c.read(credentialsProvider.future), isNull);
      expect(pinnedServerInstanceId(prefs, url), isNull);
      expect(provenCatalogueId(prefs, url, lastSeen: 'catalog-A'), isNull);
      expect(c.read(serverExternalUrlProvider), url);
      expect(c.read(serverLanUrlProvider), 'http://192.168.1.20:4567');
    },
  );

  group('a change of sign-in mode', () {
    const url = 'http://192.168.1.10:4567';
    Future<bool> recordKept(AuthType mode, {bool localServer = false}) async {
      final c = await _container(localServer: localServer);
      final prefs = c.read(sharedPreferencesProvider);
      await prefs.setString('serverExternalUrl', url);
      await prefs.setBool('serverPortToggle', false);
      await pinServerInstanceId(prefs, url, 'server-a');
      ServerInstanceLock.instance
        ..configure(preferences: prefs)
        ..record(
          url,
          const ServerProbe(confirmed: true, instanceId: 'server-b'),
        );
      addTearDown(ServerInstanceLock.instance.reset);
      expect(ServerInstanceLock.instance.otherServerAt(url), isTrue);

      c.read(authTypeKeyProvider.notifier).update(mode);
      final kept = pinnedServerInstanceId(prefs, url) != null;
      expect(ServerInstanceLock.instance.otherServerAt(url), kept);
      return kept;
    }

    test('to Basic forgets the server, whose id is now hidden', () async {
      expect(await recordKept(AuthType.basic), isFalse);
    });

    test('to another mode keeps it', () async {
      expect(await recordKept(AuthType.simpleLogin), isTrue);
      expect(await recordKept(AuthType.uiLogin), isTrue);
    });

    test('of the local server keeps the remote one\'s record', () async {
      expect(await recordKept(AuthType.basic, localServer: true), isTrue);
    });
  });

  test('a delayed token write with a stale epoch is discarded', () async {
    final c = await _container();
    final store = c.read(authCredentialsStoreProvider.notifier);

    final epochBefore = store.serverEpoch;
    await store.clearAllForServerSwitch(); // simulates a server switch
    // A refresh/worker that started before the switch tries to write back.
    await store.updateUiLoginAccessToken(
      'tokenFromOldServer',
      forEpoch: epochBefore,
    );

    final state = await c.read(authCredentialsStoreProvider.future);
    expect(state.uiAccessToken, isNull);
  });
}
