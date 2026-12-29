// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// A failed duplicate-chapters request must show an error with a retry, not an
// empty library.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/library/data/category_repository.dart';
import 'package:tsumiru/src/features/library/data/default_category.dart';
import 'package:tsumiru/src/features/library/domain/library_group.dart';
import 'package:tsumiru/src/features/library/presentation/library/category_manga_list.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_grouping.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/library/presentation/library/widgets/library_sections_view.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';
import 'package:tsumiru/src/features/settings/presentation/appearance/widgets/eink_mode/eink_mode_settings.dart';
import 'package:tsumiru/src/features/tracking/data/tracker_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/webui_meta/webui_settings.dart';

MangaDto _manga(int id) => Fragment$MangaDto(
  id: id,
  title: 'Manga $id',
  chapters: Fragment$MangaDto$chapters(totalCount: 0),
  genre: const [],
  initialized: true,
  meta: const [],
  sourceId: '1',
  status: Enum$MangaStatus.ONGOING,
  categories: Fragment$MangaDto$categories(
    nodes: [Fragment$MangaDto$categories$nodes(id: 1)],
  ),
  trackRecords: Fragment$MangaDto$trackRecords(nodes: const []),
  updateStrategy: Enum$UpdateStrategy.ALWAYS_UPDATE,
  url: '/manga/$id',
  user: Fragment$MangaDto$user(
    bookmarkCount: 0,
    downloadCount: 0,
    inLibrary: true,
    inLibraryAt: '0',
    unreadCount: 0,
  ),
);

class _Repository extends Fake implements CategoryRepository {
  bool fails = true;
  bool partial = false;
  int requests = 0;

  @override
  Future<Set<int>?> getLibraryDuplicateChapterIds() async {
    requests++;
    if (fails) throw StateError('duplicates failed');
    return partial ? null : {2};
  }
}

class _Session extends AuthCredentialsStore {
  @override
  Future<AuthCredentialsState> build() async => const AuthCredentialsState();
}

class _Query extends LibraryQueryDebounced {
  @override
  String? build() => null;
}

void main() {
  late _Repository repository;
  late ProviderContainer container;

  Future<void> start({bool offline = false, bool eink = false}) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    repository = _Repository();
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        authCredentialsStoreProvider.overrideWith(_Session.new),
        categoryRepositoryProvider.overrideWithValue(repository),
        defaultCategoryIdProvider.overrideWith((ref) async => 1),
        settledDefaultCategoryIdProvider.overrideWithValue(1),
        offlineEnabledProvider.overrideWithValue(false),
        offlineReadDatabaseProvider.overrideWithValue(null),
        loggedInTrackersProvider.overrideWithValue(const AsyncData([])),
        libraryTrackerNamesProvider.overrideWithValue(const {}),
        webUiBoolProvider('ignoreFilters').overrideWithValue(false),
        webUiBoolProvider('fuzzySearch').overrideWithValue(false),
        libraryQueryDebouncedProvider.overrideWith(_Query.new),
        libraryMangaListProvider.overrideWith(
          (ref) async => [_manga(1), _manga(2)],
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authCredentialsStoreProvider.future);
    if (offline) container.read(viewOfflineNowProvider.notifier).set(true);
    if (eink) container.read(eInkModeProvider.notifier).update(true);
    container.read(libraryDuplicateChaptersProvider.notifier).update(true);
  }

  group('the filtered lists', () {
    final byCategory = categoryMangaListWithQueryAndFilterProvider(
      categoryId: 1,
    );

    Future<AsyncValue<List<MangaDto>?>> read() async {
      container.listen(byCategory, (_, _) {});
      await pumpEventQueue();
      return container.read(byCategory);
    }

    test('fail with the request, whichever way the filter goes', () async {
      await start();
      expect((await read()).error, isA<StateError>());
      container.read(libraryDuplicateChaptersProvider.notifier).update(false);
      await pumpEventQueue();
      expect(container.read(byCategory).hasError, isTrue);
      expect(container.read(byCategory).hasValue, isFalse);
    });

    test('fail when only part of the answer came', () async {
      await start();
      repository
        ..fails = false
        ..partial = true;
      expect((await read()).hasError, isTrue);
    });

    test('keep the last ids when a later request fails', () async {
      await start();
      repository.fails = false;
      expect((await read()).value?.map((m) => m.id), [2]);
      repository.fails = true;
      container.invalidate(libraryMangaListProvider);
      await pumpEventQueue();
      expect(repository.requests, 2);
      expect(container.read(byCategory).value?.map((m) => m.id), [2]);
    });

    test('offline, count no series as having duplicates', () async {
      await start(offline: true);
      final list = await read();
      expect(list.hasError, isFalse);
      expect(list.value, isEmpty);
      expect(repository.requests, 0);
    });

    test('ask nothing while the filter is off', () async {
      await start();
      container.read(libraryDuplicateChaptersProvider.notifier).update(null);
      expect((await read()).value, hasLength(2));
      expect(repository.requests, 0);
    });
  });

  group('the usual error and its retry', () {
    Future<void> expectErrorThenRetry(WidgetTester tester, Widget view) async {
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: view),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('duplicates failed'), findsOneWidget);

      repository.fails = false;
      final before = repository.requests;
      await tester.tap(find.text('Refresh'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(repository.requests, before + 1);
      expect(find.textContaining('duplicates failed'), findsNothing);
      expect(find.text('Manga 2'), findsOneWidget);
      expect(find.text('Manga 1'), findsNothing);
    }

    testWidgets('show in a category tab', (tester) async {
      await start();
      await expectErrorThenRetry(
        tester,
        const CategoryMangaList(categoryId: 1),
      );
    });

    for (final eink in [false, true]) {
      testWidgets('show over all categories, e-ink: $eink', (tester) async {
        await start(eink: eink);
        await expectErrorThenRetry(
          tester,
          const LibrarySectionsView(
            sections: [(id: 1, name: 'Reading')],
            byCategory: true,
          ),
        );
      });
    }

    testWidgets('show over grouped sections', (tester) async {
      await start();
      container
          .read(libraryGroupTypeProvider.notifier)
          .update(LibraryGroup.byStatus);
      container.listen(libraryGroupedTabsProvider, (_, _) {});
      await tester.pump();
      final tabs = container.read(libraryGroupedTabsProvider).requireValue;
      await expectErrorThenRetry(
        tester,
        LibrarySectionsView(
          sections: [for (final t in tabs) (id: t.id, name: t.name)],
          byCategory: false,
        ),
      );
    });
  });
}
