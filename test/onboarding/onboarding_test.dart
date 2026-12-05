// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/about/data/hosted_web_update.dart';
import 'package:tsumiru/src/features/account/data/signed_out.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/auth/data/secure_credentials_provider.dart';
import 'package:tsumiru/src/features/onboarding/data/onboarding_complete.dart';
import 'package:tsumiru/src/features/settings/presentation/appearance/widgets/eink_mode/eink_mode_settings.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/credential_popup/credentials_popup.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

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

Future<ProviderContainer> _container(Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues(prefs);
  final sp = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [sharedPreferencesProvider.overrideWithValue(sp)],
  );
  addTearDown(c.dispose);
  return c;
}

void main() {
  Future<SharedPreferences> seeded(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues(prefs);
    final sp = await SharedPreferences.getInstance();
    await seedFirstRunPreferences(sp);
    return sp;
  }

  test('first-run completion predicate and Dark theme seed', () async {
    // Migration predicate: unset / empty / default loopback are not configured.
    expect(serverConfiguredForOnboarding(null), isFalse);
    expect(serverConfiguredForOnboarding(''), isFalse);
    expect(serverConfiguredForOnboarding('http://127.0.0.1'), isFalse);

    // A fresh install defaults to false, so the wizard shows.
    final c = await _container({});
    expect(c.read(onboardingCompleteProvider) ?? false, isFalse);

    // A fresh install starts onboarding in Dark.
    var sp = await seeded({});
    expect(sp.getBool('onboardingComplete'), isFalse);
    expect(sp.getInt('themeMode'), ThemeMode.dark.index);

    // A saved mode is never overwritten.
    sp = await seeded({'themeMode': ThemeMode.light.index});
    expect(sp.getInt('themeMode'), ThemeMode.light.index);
  });

  test(
    'hosted seed skips onboarding, sets Dark on first run, clears onboarding.step, and offers e-ink',
    () async {
      SharedPreferences.setMockInitialValues({});
      var sp = await SharedPreferences.getInstance();
      await seedFirstRunPreferences(sp, hosted: true);
      expect(sp.getBool(DBKeys.onboardingComplete.name), isTrue);
      expect(sp.getInt(DBKeys.themeMode.name), ThemeMode.dark.index);

      SharedPreferences.setMockInitialValues({
        DBKeys.themeMode.name: ThemeMode.light.index,
      });
      sp = await SharedPreferences.getInstance();
      await seedFirstRunPreferences(sp, hosted: true);
      expect(sp.getInt(DBKeys.themeMode.name), ThemeMode.light.index);

      SharedPreferences.setMockInitialValues({
        DBKeys.onboardingComplete.name: false,
        'onboarding.step': 2,
      });
      sp = await SharedPreferences.getInstance();
      await seedFirstRunPreferences(sp, hosted: true);
      expect(sp.getBool(DBKeys.onboardingComplete.name), isTrue);
      expect(sp.containsKey('onboarding.step'), isFalse);

      SharedPreferences.setMockInitialValues({});
      sp = await SharedPreferences.getInstance();
      await applyEinkDetectionResult(sp, {
        'brand': 'onyx',
        'model': 'GoColor7_2',
        'eink': 'true',
      }, hosted: true);
      expect(sp.getBool(DBKeys.einkOffer.name), isTrue);
      expect(sp.getBool(DBKeys.einkMode.name), isNot(isTrue));
    },
  );

  test(
    'hosted address repair clears credentials on foreign host, preserves them on same-host stale settings, and is a no-op when matching',
    () async {
      Future<ProviderContainer> makeContainer(Map<String, Object> prefs) async {
        SharedPreferences.setMockInitialValues(prefs);
        final sp = await SharedPreferences.getInstance();
        final c = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(sp),
            secureStorageProvider.overrideWithValue(_InMemorySecureStorage()),
            hostedWebProvider.overrideWithValue(true),
          ],
        );
        addTearDown(c.dispose);
        c.listen(serverExternalUrlProvider, (_, _) {}, fireImmediately: true);
        c.listen(serverUrlProvider, (_, _) {}, fireImmediately: true);
        c.listen(serverLanUrlProvider, (_, _) {}, fireImmediately: true);
        c.listen(serverPortToggleProvider, (_, _) {}, fireImmediately: true);
        c.listen(credentialsProvider, (_, _) {}, fireImmediately: true);
        await c.read(authCredentialsStoreProvider.future);
        await c.read(credentialsProvider.future);
        return c;
      }

      var c = await makeContainer({
        DBKeys.serverExternalUrl.name: 'http://foreign:4567',
        DBKeys.serverUrl.name: 'http://foreign:4567',
        DBKeys.serverLanUrl.name: 'http://192.168.1.5:4567',
        DBKeys.serverPortToggle.name: true,
      });
      await c.read(credentialsProvider.notifier).set('Basic foreign');
      await c
          .read(authCredentialsStoreProvider.notifier)
          .saveUiLoginTokens(
            accessToken: 'at',
            refreshToken: 'rt',
          );
      await repairHostedServerAddress(c, pageBase: 'http://hosted:4630');
      await Future<void>.delayed(Duration.zero);
      expect(c.read(serverExternalUrlProvider), 'http://hosted:4630');
      expect(c.read(serverUrlProvider), 'http://hosted:4630');
      expect(c.read(serverLanUrlProvider), isNull);
      expect(c.read(serverPortToggleProvider), isFalse);
      expect(c.read(signedOutProvider), isTrue);
      expect(await c.read(credentialsProvider.future), isNull);
      expect(
        (await c.read(authCredentialsStoreProvider.future)).uiAccessToken,
        isNull,
      );

      c = await makeContainer({
        DBKeys.serverExternalUrl.name: 'http://hosted:4630',
        DBKeys.serverUrl.name: 'http://192.168.1.5:4630',
        DBKeys.serverLanUrl.name: 'http://192.168.1.5:4630',
        DBKeys.serverPortToggle.name: true,
      });
      await c.read(credentialsProvider.notifier).set('Basic keep');
      await c
          .read(authCredentialsStoreProvider.notifier)
          .saveUiLoginTokens(
            accessToken: 'at',
            refreshToken: 'rt',
          );
      await repairHostedServerAddress(c, pageBase: 'http://hosted:4630');
      await Future<void>.delayed(Duration.zero);
      expect(c.read(serverExternalUrlProvider), 'http://hosted:4630');
      expect(c.read(serverUrlProvider), 'http://hosted:4630');
      expect(c.read(serverLanUrlProvider), isNull);
      expect(c.read(serverPortToggleProvider), isFalse);
      expect(c.read(signedOutProvider), isFalse);
      expect(await c.read(credentialsProvider.future), 'Basic keep');
      expect(
        (await c.read(authCredentialsStoreProvider.future)).uiAccessToken,
        'at',
      );

      c = await makeContainer({
        DBKeys.serverExternalUrl.name: 'http://hosted:4630',
        DBKeys.serverUrl.name: 'http://hosted:4630',
      });
      await c.read(credentialsProvider.notifier).set('Basic matching');
      await repairHostedServerAddress(c, pageBase: 'http://hosted:4630');
      expect(c.read(signedOutProvider), isFalse);
      expect(await c.read(credentialsProvider.future), 'Basic matching');
      expect(c.read(serverEndpointResolverProvider), 'http://hosted:4630');
      await expectLater(
        c.read(serverEndpointResolverProvider.notifier).firstSelection,
        completes,
      );
    },
  );
}
