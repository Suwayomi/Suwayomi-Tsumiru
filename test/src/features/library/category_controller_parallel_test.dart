// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:tsumiru/src/features/library/data/category_repository.dart';
import 'package:tsumiru/src/features/library/data/default_category.dart';
import 'package:tsumiru/src/features/library/domain/category/category_model.dart';
import 'package:tsumiru/src/features/library/presentation/category/controller/edit_category_controller.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';

class _Repository extends CategoryRepository {
  _Repository()
    : super(
        GraphQLClient(
          link: Link.function((request, [forward]) => const Stream.empty()),
          cache: GraphQLCache(),
        ),
      );

  int calls = 0;
  final response = Completer<List<CategoryDto>?>();

  @override
  Future<List<CategoryDto>?> getCategoryList() {
    calls++;
    return response.future;
  }
}

void main() {
  ProviderContainer containerFor(
    _Repository repository,
    Completer<int?> defaultId, {
    required bool offline,
  }) {
    final container = ProviderContainer(
      overrides: [
        categoryRepositoryProvider.overrideWithValue(repository),
        defaultCategoryIdProvider.overrideWith((ref) => defaultId.future),
        viewOfflineNowProvider.overrideWithValue(offline),
        serverUnreachableProvider.overrideWithValue(false),
        offlineReadDatabaseProvider.overrideWithValue(null),
        offlineSyncProvider.overrideWithValue(null),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('requests categories while the default id is still resolving', () async {
    final repository = _Repository();
    final defaultId = Completer<int?>();
    final container = containerFor(repository, defaultId, offline: false);
    container.listen(categoryControllerProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);

    expect(repository.calls, 1, reason: 'must not wait for the default id');

    repository.response.complete(const []);
    defaultId.complete(0);
    expect(await container.read(categoryControllerProvider.future), isEmpty);
    expect(repository.calls, 1, reason: 'the eager request is reused');
  });

  test('offline-first reads keep requesting lazily', () async {
    final repository = _Repository();
    final defaultId = Completer<int?>();
    final container = containerFor(repository, defaultId, offline: true);
    container.listen(categoryControllerProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);

    expect(repository.calls, 0);

    defaultId.complete(0);
    repository.response.complete(const []);
    expect(await container.read(categoryControllerProvider.future), isEmpty);
    expect(repository.calls, 1);
  });

  test('an eager request failure reaches the controller', () async {
    final repository = _Repository();
    final defaultId = Completer<int?>();
    final container = containerFor(repository, defaultId, offline: false);
    container.listen(categoryControllerProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);

    repository.response.completeError(StateError('server error'));
    defaultId.complete(0);
    await expectLater(
      container.read(categoryControllerProvider.future),
      throwsStateError,
    );
  });
}
