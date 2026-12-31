// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/manga_book/data/downloads/downloads_repository.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/presentation/downloads/controller/downloads_controller.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

final _addressProvider = NotifierProvider<_Address, int>(_Address.new);

class _Address extends Notifier<int> {
  @override
  int build() => 0;
  void switchAddress() => state++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The socket client follows the active address, as on a LAN/external switch.
  Future<(ProviderContainer, List<int>)> setup() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final subscribedOn = <int>[];
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        graphQlClientProvider.overrideWithValue(
          GraphQLClient(
            link: Link.function((request, [forward]) => const Stream.empty()),
            cache: GraphQLCache(),
          ),
        ),
        graphQlSubscriptionClientProvider.overrideWith((ref) {
          final address = ref.watch(_addressProvider);
          return GraphQLClient(
            link: Link.function((request, [forward]) {
              subscribedOn.add(address);
              return const Stream.empty();
            }),
            cache: GraphQLCache(),
          );
        }),
      ],
    );
    addTearDown(container.dispose);
    return (container, subscribedOn);
  }

  test('an address switch resubscribes to update progress only', () async {
    final (container, subscribedOn) = await setup();
    container.listen(updatesRepositoryProvider, (_, _) {});
    container.listen(updateProgressSocketProvider, (_, _) {});
    await pumpEventQueue();
    final repository = container.read(updatesRepositoryProvider);

    container.read(_addressProvider.notifier).switchAddress();
    await pumpEventQueue();

    expect(container.read(updatesRepositoryProvider), same(repository));
    expect(subscribedOn, [0, 1]);
  });

  test('an address switch resubscribes to download status only', () async {
    final (container, subscribedOn) = await setup();
    container.listen(downloadsRepositoryProvider, (_, _) {});
    container.listen(downloadUpdatesProvider, (_, _) {});
    await pumpEventQueue();
    final repository = container.read(downloadsRepositoryProvider);

    container.read(_addressProvider.notifier).switchAddress();
    await pumpEventQueue();

    expect(container.read(downloadsRepositoryProvider), same(repository));
    expect(subscribedOn, [0, 1]);
  });
}
