// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/controller/reader_load_ahead.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/utils/platform/platform_runtime.dart';

void main() {
  test('continuous prefetch limits online pages on cellular and keeps local files', () {
    final urls = [
      for (var i = 0; i < 10; i++)
        i == 8 ? 'file:///offline/p8.jpg' : '/api/v1/manga/1/chapter/1/page/$i',
    ];
    expect(
      buildContinuousPrefetchOrder(
        urls: urls,
        startGlobalIndex: 2,
        canLoadAhead: false,
      ),
      [2, 3, 4, 5, 6, 1, 8],
    );
    expect(
      buildContinuousPrefetchOrder(
        urls: urls,
        startGlobalIndex: 2,
        canLoadAhead: true,
      ),
      [2, 3, 4, 5, 6, 7, 8, 9, 1, 0],
    );
  });

  test('can load ahead respects platform, setting, and connectivity state', () async {
    SharedPreferences.setMockInitialValues(const {});
    final prefs = await SharedPreferences.getInstance();
    final previousAndroid = debugAndroidOverride;
    addTearDown(() => debugAndroidOverride = previousAndroid);

    debugAndroidOverride = false;
    final desktop = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(desktop.dispose);
    expect(desktop.read(readerCanLoadAheadProvider), isTrue);

    debugAndroidOverride = true;
    final controller = StreamController<List<ConnectivityResult>>();
    addTearDown(controller.close);
    final live = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        readerConnectivityProvider.overrideWith((ref) => controller.stream),
      ],
    );
    addTearDown(live.dispose);
    live.listen(readerCanLoadAheadProvider, (_, _) {});
    expect(live.read(readerCanLoadAheadProvider), isFalse);

    controller.add(const [ConnectivityResult.mobile]);
    await Future<void>.delayed(Duration.zero);
    expect(live.read(readerCanLoadAheadProvider), isFalse);

    controller.add(const [ConnectivityResult.wifi]);
    await Future<void>.delayed(Duration.zero);
    expect(live.read(readerCanLoadAheadProvider), isTrue);

    final errored = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        readerConnectivityProvider.overrideWith(
          (ref) => Stream<List<ConnectivityResult>>.error(Exception('no plugin')),
        ),
      ],
    );
    addTearDown(errored.dispose);
    errored.listen(readerCanLoadAheadProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(errored.read(readerCanLoadAheadProvider), isTrue);

    SharedPreferences.setMockInitialValues({
      DBKeys.readerLoadAheadOnlyOverWifi.name: false,
    });
    final prefOff = await SharedPreferences.getInstance();
    final cellularAllowed = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefOff),
        readerConnectivityProvider.overrideWith(
          (ref) => Stream.value(const [ConnectivityResult.mobile]),
        ),
      ],
    );
    addTearDown(cellularAllowed.dispose);
    expect(cellularAllowed.read(readerCanLoadAheadProvider), isTrue);
  });
}
