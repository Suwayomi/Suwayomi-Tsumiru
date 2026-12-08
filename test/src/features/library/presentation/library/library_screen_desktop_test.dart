// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/auth/data/auth_state.dart';
import 'package:tsumiru/src/features/library/data/default_category.dart';
import 'package:tsumiru/src/features/library/domain/category/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/library/presentation/category/controller/edit_category_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/library/presentation/library/library_screen.dart';
import 'package:tsumiru/src/features/library/presentation/library/widgets/desktop_library_toolbar.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/offline/data/offline_download_providers.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';
import 'package:tsumiru/src/features/settings/presentation/syncyomi/data/syncyomi_settings_provider.dart';
import 'package:tsumiru/src/features/tracking/data/graphql/__generated__/query.graphql.dart';
import 'package:tsumiru/src/features/tracking/data/tracker_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/tsumiru_app.dart';
import 'package:tsumiru/src/utils/webui_meta/webui_settings.dart';
import 'package:tsumiru/src/widgets/desktop/desktop_top_bar.dart';

Fragment$CategoryDto _category(int id, String name) => Fragment$CategoryDto(
  defaultCategory: false,
  id: id,
  includeInDownload: Enum$IncludeOrExclude.UNSET,
  includeInUpdate: Enum$IncludeOrExclude.UNSET,
  name: name,
  order: id,
  mangas: Fragment$CategoryDto$mangas(totalCount: 0),
  meta: const [],
);

Fragment$MangaDto _manga(int id, String title) => Fragment$MangaDto(
  id: id,
  title: title,
  thumbnailUrl: null,
  chapters: Fragment$MangaDto$chapters(totalCount: 4),
  genre: const [],
  initialized: true,
  meta: const [],
  sourceId: '1',
  status: Enum$MangaStatus.ONGOING,
  categories: Fragment$MangaDto$categories(nodes: const []),
  trackRecords: Fragment$MangaDto$trackRecords(nodes: const []),
  updateStrategy: Enum$UpdateStrategy.ALWAYS_UPDATE,
  url: '/manga/$id',
  user: Fragment$MangaDto$user(
    bookmarkCount: 0,
    downloadCount: 1,
    inLibrary: true,
    inLibraryAt: '0',
    unreadCount: 2,
  ),
);

/// Pumps the real [LibraryScreen] with two empty categories by default. Phone
/// widths take the legacy app bar; desktop widths take the toolbar + tab strip.
Future<ProviderContainer> _pumpLibrary(
  WidgetTester tester, {
  required Size surface,
  bool withManga = false,
  List<Fragment$CategoryDto>? categories,
  bool categoriesLoading = false,
  void Function()? onLibraryBuild,
}) async {
  final visibleCategories =
      categories ?? [_category(1, 'One'), _category(2, 'Two')];
  SharedPreferences.setMockInitialValues({});
  final sp = await SharedPreferences.getInstance();
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(sp),
      // Never hit the network in widget tests.
      loggedInTrackersProvider.overrideWithValue(
        const AsyncData(<Fragment$TrackerDto>[]),
      ),
      updateRunningSocketProvider.overrideWithValue(
        const AsyncData<bool?>(null),
      ),
      failedUpdateCountProvider.overrideWithValue(const AsyncData(0)),
      syncYomiSettingsProvider.overrideWithValue(const AsyncData(null)),
      settledDefaultCategoryIdProvider.overrideWithValue(1),
      nonZeroCategoryListProvider.overrideWithValue(
        categoriesLoading
            ? const AsyncLoading()
            : AsyncData(visibleCategories),
      ),
      visibleCategoryListProvider.overrideWithValue(
        categoriesLoading
            ? const AsyncLoading()
            : AsyncData(visibleCategories),
      ),
      categoryMangaListProvider.overrideWith(
        (ref, categoryId) async => <Fragment$MangaDto>[],
      ),
      // The sticky search bar gates on the whole-library list being loaded.
      libraryMangaListProvider.overrideWith((ref) async {
        onLibraryBuild?.call();
        return <Fragment$MangaDto>[];
      }),
      categoryMangaListWithQueryAndFilterProvider(
        categoryId: 1,
      ).overrideWithValue(
        AsyncData([
          for (var i = 1; i <= 30; i++)
            if (withManga) _manga(i, 'Alpha $i'),
        ]),
      ),
      categoryMangaListWithQueryAndFilterProvider(
        categoryId: 2,
      ).overrideWithValue(
        AsyncData([
          for (var i = 1; i <= 30; i++)
            if (withManga) _manga(100 + i, 'Beta $i'),
        ]),
      ),
    ],
  );
  addTearDown(container.dispose);
  tester.view.physicalSize = surface;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('window_manager'), (
        call,
      ) async {
        if (call.method == 'isMaximized') return false;
        return null;
      });
  addTearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('window_manager'), null),
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        scrollBehavior: const AppScrollBehavior(),
        // Native desktop draws the toolbar in the shell bar above the
        // page; narrower surfaces keep the page on its own.
        home: Builder(
          builder: (context) => showsMergedTopBar(context)
              ? const Scaffold(
                  body: Column(
                    children: [
                      DesktopTopBar(),
                      Expanded(child: LibraryScreen(categoryId: 1)),
                    ],
                  ),
                )
              : const LibraryScreen(categoryId: 1),
        ),
      ),
    ),
  );
  if (categoriesLoading) {
    await tester.pump();
  } else {
    await tester.pumpAndSettle();
  }
  return container;
}

void main() {
  testWidgets('asks for the library while categories are still loading', (
    tester,
  ) async {
    var libraryBuilds = 0;
    await _pumpLibrary(
      tester,
      surface: const Size(400, 900),
      categoriesLoading: true,
      onLibraryBuild: () => libraryBuilds++,
    );
    expect(libraryBuilds, 1);
  });

  testWidgets('refreshes the library on resume only after a background pause', (
    tester,
  ) async {
    var now = DateTime(2026, 12, 6, 9, 0);
    libraryResumeClock = () => now;
    addTearDown(() => libraryResumeClock = DateTime.now);

    var libraryBuilds = 0;
    final container = await _pumpLibrary(
      tester,
      surface: const Size(400, 900),
      onLibraryBuild: () => libraryBuilds++,
    );
    expect(libraryBuilds, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    now = now.add(const Duration(minutes: 5));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(libraryBuilds, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(seconds: 10));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(libraryBuilds, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(seconds: 35));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(libraryBuilds, 2);

    container.read(viewOfflineNowProvider.notifier).set(true);
    await tester.pump();
    final buildsOffline = libraryBuilds;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    now = now.add(const Duration(minutes: 2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(libraryBuilds, buildsOffline);

    container.read(viewOfflineNowProvider.notifier).set(false);
    await tester.pump();
    container.read(needsReauthProvider.notifier).set(true);
    final buildsReauth = libraryBuilds;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(minutes: 2));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(libraryBuilds, buildsReauth);

    SharedPreferences.setMockInitialValues({});
    final sp = await SharedPreferences.getInstance();
    var fetchCall = 0;
    final reloadGate = Completer<List<Fragment$MangaDto>?>();
    final reloadContainer = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(sp),
        defaultCategoryIdProvider.overrideWith((ref) async => 1),
        loggedInTrackersProvider.overrideWithValue(
          const AsyncData(<Fragment$TrackerDto>[]),
        ),
        offlineDeviceMangaIdsProvider.overrideWith(
          (ref) => Stream.value(const <int>{}),
        ),
        webUiBoolProvider.overrideWith((ref, key) => false),
        libraryMangaListProvider.overrideWith((ref) async {
          fetchCall++;
          if (fetchCall == 1) return [_manga(2, 'Zeta'), _manga(1, 'Alpha')];
          if (fetchCall == 2) return reloadGate.future;
          return [
            _manga(2, 'Zeta').copyWith(
              user: _manga(2, 'Zeta').user.copyWith(unreadCount: 9),
            ),
            _manga(1, 'Alpha'),
          ];
        }),
      ],
    );
    addTearDown(reloadContainer.dispose);
    final sub = reloadContainer.listen(
      categoryMangaListWithQueryAndFilterProvider(categoryId: 1),
      (_, _) {},
    );
    addTearDown(sub.close);
    await reloadContainer.read(categoryMangaListProvider(1).future);
    expect(
      reloadContainer
          .read(categoryMangaListWithQueryAndFilterProvider(categoryId: 1))
          .value
          ?.map((m) => m.title)
          .toList(),
      ['Alpha', 'Zeta'],
    );

    reloadContainer.invalidate(libraryMangaListProvider);
    await tester.pump();
    final midReload = reloadContainer.read(
      categoryMangaListWithQueryAndFilterProvider(categoryId: 1),
    );
    expect(midReload.isLoading, isFalse);
    expect(midReload.value?.map((m) => m.title).toList(), ['Alpha', 'Zeta']);

    reloadGate.completeError(StateError('transient blip'));
    await tester.pump();
    final afterError = reloadContainer.read(
      categoryMangaListWithQueryAndFilterProvider(categoryId: 1),
    );
    expect(afterError.hasError, isFalse);
    expect(afterError.value?.map((m) => m.title).toList(), ['Alpha', 'Zeta']);

    reloadContainer.invalidate(libraryMangaListProvider);
    await reloadContainer.read(categoryMangaListProvider(1).future);
    await tester.pump();
    expect(
      reloadContainer
          .read(categoryMangaListWithQueryAndFilterProvider(categoryId: 1))
          .value
          ?.last
          .user
          .unreadCount,
      9,
    );
  });

  test('series-exit refresh handles Updates visits and skips Browse entries', () {
    final listed = _manga(1, 'Series');
    final unchanged = _manga(1, 'Series');
    final newChapter = listed.copyWith(
      user: listed.user.copyWith(unreadCount: 3),
    );
    final browseOnly = listed.copyWith(
      user: listed.user.copyWith(inLibrary: false),
    );

    expect(
      shouldRefreshLibraryOnMangaExit(
        categoryId: null,
        listed: null,
        fresh: browseOnly,
      ),
      isFalse,
    );
    expect(
      shouldRefreshLibraryOnMangaExit(
        categoryId: null,
        listed: null,
        fresh: null,
      ),
      isFalse,
    );
    expect(
      shouldRefreshLibraryOnMangaExit(
        categoryId: null,
        listed: listed,
        fresh: unchanged,
      ),
      isFalse,
    );
    expect(
      shouldRefreshLibraryOnMangaExit(
        categoryId: null,
        listed: listed,
        fresh: newChapter,
      ),
      isTrue,
    );
    expect(
      shouldRefreshLibraryOnMangaExit(
        categoryId: null,
        listed: null,
        fresh: listed,
      ),
      isTrue,
    );
  });

  group('LibraryScreen responsive header', () {
    testWidgets('desktop shows the toolbar, phone keeps the AppBar', (
      tester,
    ) async {
      await _pumpLibrary(tester, surface: const Size(1400, 980));

      expect(tester.takeException(), isNull);
      expect(find.byType(DesktopLibraryToolbar), findsOneWidget);
      expect(find.byType(AppBar), findsNothing);
      expect(find.text('Library'), findsNothing);
      // Both categories fit: the strip shows them, no More control.
      expect(find.text('One', findRichText: true), findsOneWidget);
      expect(find.text('Two', findRichText: true), findsOneWidget);
      expect(find.textContaining('More (', findRichText: true), findsNothing);

      // Crossing the breakpoint re-renders the same screen as the phone
      // layout, so both branches are checked without remounting the tree.
      tester.view.physicalSize = const Size(412, 800);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(DesktopLibraryToolbar), findsNothing);
      expect(find.widgetWithText(AppBar, 'Library'), findsOneWidget);
    });

    testWidgets('desktop keeps the top bar search with no visible categories', (
      tester,
    ) async {
      await _pumpLibrary(
        tester,
        surface: const Size(1400, 980),
        categories: const [],
      );

      expect(tester.takeException(), isNull);
      expect(find.text('No visible categories'), findsOneWidget);
      expect(find.text('Search title or author...'), findsOneWidget);
    });
  });
}
