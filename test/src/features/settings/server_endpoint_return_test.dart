// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// Which address the app uses after a selection made off screen, where Android
// keeps it from reaching the LAN.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/auth/data/custom_headers_store.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

class _RealHttpOverrides extends HttpOverrides {}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late String lan;
  late String external;
  late int lanProbes;
  late bool lanCut;
  Completer<void>? lanGate;

  Future<String> serve(Future<bool> Function() answers) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      if (await answers()) {
        request.response.write(
          jsonEncode({
            'data': {
              'aboutServer': {
                'name': 'Suwayomi-Server',
                'version': 'v2.0.0',
                'buildType': 'Stable',
              },
            },
          }),
        );
      }
      await request.response.close();
    });
    return 'http://127.0.0.1:${server.port}';
  }

  void states(List<AppLifecycleState> values) {
    for (final state in values) {
      binding.handleAppLifecycleStateChanged(state);
    }
  }

  void leave() => states([
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
  ]);
  void comeBack() => states([
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]);

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 400));
  Future<void> select() =>
      container.read(serverEndpointResolverProvider.notifier).refresh();
  String? active() => container.read(serverUrlProvider);

  setUp(() async {
    final previous = HttpOverrides.current;
    HttpOverrides.global = _RealHttpOverrides();
    addTearDown(() => HttpOverrides.global = previous);
    binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    lanProbes = 0;
    lanCut = false;
    lanGate = null;
    lan = await serve(() async {
      lanProbes++;
      final cut = lanCut;
      await lanGate?.future;
      return !cut;
    });
    external = await serve(() async => true);
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      DBKeys.serverUrl.name: lan,
      DBKeys.serverLanUrl.name: lan,
      DBKeys.serverExternalUrl.name: external,
    });
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(customHttpHeadersProvider.future);
    await container.read(authCredentialsStoreProvider.future);
    container.listen(serverEndpointResolverProvider, (_, _) {});
    await settle();
    expect(active(), lan);
  });

  test('a selection made off screen is made again on return', () async {
    leave();
    lanCut = true;
    await select();
    expect(active(), external);

    lanCut = false;
    comeBack();
    await settle();
    expect(active(), lan);

    // Once is enough.
    lanProbes = 0;
    leave();
    comeBack();
    await settle();
    expect(lanProbes, 0);
  });

  test('one still running when the app comes back is made again', () async {
    leave();
    lanCut = true;
    lanGate = Completer();
    final selecting = select();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    lanCut = false;
    comeBack();
    lanGate!.complete();
    await selecting;
    await settle();
    expect(active(), lan);
    expect(lanProbes, 3);
  });
}
