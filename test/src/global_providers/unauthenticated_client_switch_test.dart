// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/auth/data/custom_headers_store.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

const lan = 'http://192.168.1.10:4567';
const external = 'https://reader.test';

/// The active address, switched the way the endpoint resolver does.
class _ActiveUrl extends ServerUrl {
  @override
  String? build() => lan;
  void switchTo(String url) => state = url;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a LAN/external switch keeps the unauthenticated client', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      DBKeys.serverUrl.name: lan,
      DBKeys.serverLanUrl.name: lan,
      DBKeys.serverExternalUrl.name: external,
    });
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        serverUrlProvider.overrideWith(_ActiveUrl.new),
      ],
    );
    addTearDown(container.dispose);
    await container.read(customHttpHeadersProvider.future);
    final client = container.read(unauthenticatedGraphQlClientProvider);

    // A rebuild would close the client's HTTP connection and cut a sign-in
    // or session adoption in flight.
    (container.read(serverUrlProvider.notifier) as _ActiveUrl).switchTo(
      external,
    );
    expect(container.read(serverUrlProvider), external);
    expect(container.read(unauthenticatedGraphQlClientProvider), same(client));

    // Changing a configured address is a different server: it rebuilds.
    container
        .read(serverLanUrlProvider.notifier)
        .update('http://192.168.1.20:4567');
    expect(
      container.read(unauthenticatedGraphQlClientProvider),
      isNot(same(client)),
    );
  });
}
