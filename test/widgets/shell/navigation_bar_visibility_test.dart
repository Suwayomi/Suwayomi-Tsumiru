// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/browse_center/presentation/extension/controller/extension_update_badge.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/controller/manga_details_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/widgets/manga_rating_bar.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/widgets/series_header.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/controller/updates_new_chapter_badge.dart';
import 'package:tsumiru/src/features/offline/data/offline_nav_status.dart';
import 'package:tsumiru/src/features/settings/presentation/appearance/widgets/navigation_bar/navigation_bar_settings.dart';
import 'package:tsumiru/src/features/settings/presentation/appearance/widgets/show_series_rating/show_series_rating_tile.dart';
import 'package:tsumiru/src/features/settings/presentation/more/more_screen.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/routes/router_config.dart';
import 'package:tsumiru/src/widgets/shell/big_screen_navigation_bar.dart';
import 'package:tsumiru/src/widgets/shell/small_screen_navigation_bar.dart';

class _FixedManga extends MangaWithId {
  _FixedManga(this._manga);
  final Fragment$MangaDto _manga;
  @override
  Future<Fragment$MangaDto?> build({required int mangaId}) async => _manga;
}

void main() {
  testWidgets(
    'nav bar hides Updates and Downloads, routes by branch index, and moves hidden tabs into More',
    (tester) async {
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({
        DBKeys.showNavUpdates.name: false,
        DBKeys.showNavDownloads.name: false,
        DBKeys.alwaysShowNavLabels.name: false,
      });
      final prefs = await SharedPreferences.getInstance();
      final selectedBranches = <int>[];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsPausedBadgeProvider.overrideWith((ref) => false),
            extensionUpdateBadgeCountProvider.overrideWith((ref) async => 0),
            updatesNewChapterCountProvider.overrideWith((ref) async => 0),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: const MoreScreen(),
              bottomNavigationBar: SmallScreenNavigationBar(
                selectedIndex: 1,
                onDestinationSelected: selectedBranches.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.destinations, hasLength(3));
      expect(
        bar.labelBehavior,
        NavigationDestinationLabelBehavior.onlyShowSelected,
      );
      expect(bar.selectedIndex, 2);

      await tester.tap(find.text('Browse'));
      await tester.pump();
      expect(selectedBranches, [3]);

      expect(
        find.descendant(
          of: find.byType(MoreScreen),
          matching: find.text('Updates'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(MoreScreen),
          matching: find.text('Downloads'),
        ),
        findsOneWidget,
      );

      tester.view.physicalSize = const Size(800, 400);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsPausedBadgeProvider.overrideWith((ref) => false),
            extensionUpdateBadgeCountProvider.overrideWith((ref) async => 0),
            updatesNewChapterCountProvider.overrideWith((ref) async => 0),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Row(
                children: [
                  BigScreenNavigationBar(
                    selectedIndex: 4,
                    onDestinationSelected: selectedBranches.add,
                  ),
                  const Expanded(child: SizedBox.expand()),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final rail = tester.widget<NavigationRail>(find.byType(NavigationRail));
      expect(rail.destinations, hasLength(4));
      expect(rail.labelType, NavigationRailLabelType.selected);
      expect(rail.selectedIndex, isNull);
    },
  );

  testWidgets('series header hides rating bar when Show rating is off', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final manga = Fragment$MangaDto(
      id: 42,
      title: 'Test Series',
      chapters: Fragment$MangaDto$chapters(totalCount: 0),
      genre: const [],
      initialized: true,
      meta: const [],
      sourceId: '1',
      status: Enum$MangaStatus.ONGOING,
      categories: Fragment$MangaDto$categories(nodes: const []),
      trackRecords: Fragment$MangaDto$trackRecords(nodes: const []),
      updateStrategy: Enum$UpdateStrategy.ALWAYS_UPDATE,
      url: '/manga/42',
      user: Fragment$MangaDto$user(
        bookmarkCount: 0,
        downloadCount: 0,
        inLibrary: true,
        inLibraryAt: '0',
        unreadCount: 0,
      ),
    );

    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        mangaWithIdProvider(mangaId: 42).overrideWith(() => _FixedManga(manga)),
        firstUnreadInFilteredChapterListProvider(
          mangaId: 42,
        ).overrideWithValue(null),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SeriesHeader(manga: manga, onLibraryPressed: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MangaRatingBar), findsOneWidget);

    container.read(showSeriesRatingProvider.notifier).update(false);
    await tester.pumpAndSettle();
    expect(find.byType(MangaRatingBar), findsNothing);
  });

  testWidgets(
    'History can be pinned on phones up to 5 tabs and hides from More',
    (tester) async {
      tester.view.physicalSize = const Size(412, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final selectedBranches = <int>[];

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsPausedBadgeProvider.overrideWith((ref) => false),
            extensionUpdateBadgeCountProvider.overrideWith((ref) async => 0),
            updatesNewChapterCountProvider.overrideWith((ref) async => 0),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Column(
                children: const [
                  ShowNavUpdatesTile(),
                  ShowNavHistoryTile(),
                  ShowNavDownloadsTile(),
                  Expanded(child: MoreScreen()),
                ],
              ),
              bottomNavigationBar: SmallScreenNavigationBar(
                selectedIndex: 0,
                onDestinationSelected: selectedBranches.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final moreHistory = find.descendant(
        of: find.byType(MoreScreen),
        matching: find.text('History'),
      );
      expect(moreHistory, findsOneWidget);
      expect(find.text('Turn off another tab to add this one'), findsOneWidget);
      await tester.tap(find.text('Show History in navigation bar'));
      await tester.pumpAndSettle();
      var bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.destinations, hasLength(5));

      await tester.tap(find.text('Show Downloads in navigation bar'));
      await tester.pumpAndSettle();
      expect(find.text('Turn off another tab to add this one'), findsNothing);

      await tester.tap(find.text('Show History in navigation bar'));
      await tester.pumpAndSettle();
      bar = tester.widget<NavigationBar>(find.byType(NavigationBar));
      expect(bar.destinations, hasLength(5));
      expect(find.text('Turn off another tab to add this one'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('History'),
        ),
      );
      await tester.pump();
      expect(selectedBranches, [2]);
      expect(moreHistory, findsNothing);
    },
  );

  test('router launches on the configured StartScreen', () async {
    SharedPreferences.setMockInitialValues({
      DBKeys.onboardingComplete.name: true,
      DBKeys.startScreen.name: StartScreen.history.index,
    });
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
    );
    addTearDown(container.dispose);

    final router = container.read(routerConfigProvider);
    expect(
      router.routeInformationProvider.value.uri.toString(),
      startScreenLocation(StartScreen.history),
    );
  });
}
