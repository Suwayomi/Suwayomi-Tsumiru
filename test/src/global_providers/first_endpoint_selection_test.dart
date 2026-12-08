// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/auth/data/custom_headers_store.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/utils/network/first_endpoint_selection.dart';

const lan = 'http://192.168.1.10:4567';
const external = 'https://reader.test';

/// The active address, switched the way the endpoint resolver does.
class _ActiveUrl extends ServerUrl {
  @override
  String? build() => lan;
  void switchTo(String url) => state = url;
}

/// Records where requests go and fails them like an unreachable host.
class _RecordingHttpClient implements HttpClient {
  _RecordingHttpClient(this.opened);
  final List<Uri> opened;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    opened.add(url);
    return Future.error(const SocketException('No route to host'));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _RecordingOverrides extends HttpOverrides {
  final opened = <Uri>[];
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _RecordingHttpClient(opened);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _RecordingOverrides http;
  late ProviderContainer container;
  late GraphQLClient client;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      DBKeys.serverUrl.name: lan,
      DBKeys.serverLanUrl.name: lan,
      DBKeys.serverExternalUrl.name: external,
    });
    final prefs = await SharedPreferences.getInstance();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        serverUrlProvider.overrideWith(_ActiveUrl.new),
      ],
    );
    addTearDown(container.dispose);
    await container.read(customHttpHeadersProvider.future);
    http = _RecordingOverrides();
    // The client builds its HttpClient here, so the override sticks to it.
    client = HttpOverrides.runWithHttpOverrides(
      () => container.read(unauthenticatedGraphQlClientProvider),
      http,
    );
  });

  Future<QueryResult<Object?>> refresh() => client.mutate(
    MutationOptions(document: gql('mutation { refreshToken { accessToken } }')),
  );

  test('a request sent before the resolver starts waits for the announced '
      'selection and goes where it lands', () async {
    // A refresh due at launch: the app announced the selection, but the
    // resolver only starts once the account session is restored.
    final selection = container.read(firstEndpointSelectionProvider)
      ..announce();
    expect(container.read(serverEndpointResolverProvider.exists), isFalse);

    final sent = refresh();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      http.opened,
      isEmpty,
      reason:
          'sent now it would wait out the 8 s connect timeout on a LAN '
          'address mobile data cannot reach',
    );

    (container.read(serverUrlProvider.notifier) as _ActiveUrl).switchTo(
      external,
    );
    selection.settle();
    await sent;
    expect(http.opened.map((url) => url.host), ['reader.test']);
  });

  test('without an announced selection a request does not wait', () async {
    // Tests and background isolates never start a resolver.
    final watch = Stopwatch()..start();
    await refresh();
    expect(http.opened.map((url) => url.host), ['192.168.1.10']);
    expect(watch.elapsed, lessThan(kFirstSelectionBudget));
  });

  test(
    'a selection that never settles holds a request for the budget only',
    () async {
      container.read(firstEndpointSelectionProvider).announce();
      final watch = Stopwatch()..start();
      await refresh();
      expect(watch.elapsed, greaterThanOrEqualTo(kFirstSelectionBudget));
      expect(http.opened.map((url) => url.host), ['192.168.1.10']);
    },
  );
}
