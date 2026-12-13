// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/app_sizes.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/browse_center/presentation/extension/controller/extension_update_badge.dart';
import 'package:tsumiru/src/features/history/data/graphql/__generated__/query.graphql.dart';
import 'package:tsumiru/src/features/history/domain/history_item.dart';
import 'package:tsumiru/src/features/history/presentation/history_controller.dart';
import 'package:tsumiru/src/features/history/presentation/history_screen.dart';
import 'package:tsumiru/src/features/history/presentation/widgets/history_item_tile.dart';
import 'package:tsumiru/src/features/library/data/default_category.dart';
import 'package:tsumiru/src/features/library/domain/category/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/library/presentation/category/controller/edit_category_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/library/presentation/library/library_screen.dart';
import 'package:tsumiru/src/features/library/presentation/library/widgets/category_tab_strip.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/presentation/downloads/downloads_screen.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/controller/updates_new_chapter_badge.dart';
import 'package:tsumiru/src/features/offline/data/offline_nav_status.dart';
import 'package:tsumiru/src/features/settings/presentation/appearance/widgets/navigation_bar/navigation_bar_settings.dart';
import 'package:tsumiru/src/features/settings/presentation/settings/settings_screen.dart';
import 'package:tsumiru/src/features/settings/presentation/syncyomi/data/syncyomi_settings_provider.dart';
import 'package:tsumiru/src/features/tracking/data/graphql/__generated__/query.graphql.dart';
import 'package:tsumiru/src/features/tracking/data/tracker_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/tsumiru_app.dart';
import 'package:tsumiru/src/widgets/desktop/desktop_page_frame.dart';
import 'package:tsumiru/src/widgets/desktop/desktop_top_bar.dart';
import 'package:tsumiru/src/widgets/desktop/desktop_view_switch.dart';
import 'package:tsumiru/src/widgets/manga_cover/grid/manga_cover_grid_tile.dart';
import 'package:tsumiru/src/widgets/shell/big_screen_navigation_bar.dart';
import 'package:tsumiru/src/widgets/shell/detail_navigation_shell_screen.dart';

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

Fragment$MangaDto _manga(int id) => Fragment$MangaDto(
  id: id,
  title: 'Series $id',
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
    downloadCount: 0,
    inLibrary: true,
    inLibraryAt: '0',
    unreadCount: 2,
  ),
);

final HistoryItemDto _historyItem = Fragment$HistoryChapterDto(
  id: 1,
  chapterNumber: 1,
  fetchedAt: '0',
  mangaId: 7,
  name: 'Chapter 1',
  pageCount: 10,
  sourceOrder: 1,
  uploadDate: '0',
  url: '/c/1',
  meta: const [],
  manga: Fragment$HistoryChapterDto$manga(
    id: 7,
    title: 'Series',
    meta: const [],
    user: Fragment$HistoryChapterDto$manga$user(
      inLibrary: true,
      unreadCount: 3,
    ),
  ),
  user: Fragment$HistoryChapterDto$user(
    isBookmarked: false,
    isDownloaded: false,
    isRead: false,
    lastPageRead: 4,
    lastReadAt: '${DateTime.now().millisecondsSinceEpoch ~/ 1000}',
  ),
);

class _FakeReadingHistory extends ReadingHistory {
  @override
  Future<List<HistoryItemDto>?> build() async => [_historyItem];
}

void main() {
  for (final (language, side, onRight) in [
    ('en', NavigationSide.right, true),
    ('ar', NavigationSide.left, false),
  ]) {
    for (final layout in [
      DesktopPageLayout.standard,
      DesktopPageLayout.fullBleed,
    ]) {
      testWidgets(
        '${layout.name} frame and page padding follow ${side.name} in $language',
        variant: const TargetPlatformVariant({TargetPlatform.android}),
        (tester) async {
          const width = 1100.0;
          tester.view.physicalSize = const Size(width, 800);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();
          final container = ProviderContainer(
            overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
          );
          addTearDown(container.dispose);
          final fullBleed = layout == DesktopPageLayout.fullBleed;
          const absoluteKey = ValueKey('absolute padding');
          const directionalKey = ValueKey('directional padding');
          const sliverKey = ValueKey('scrolling content');

          const scrollView = CustomScrollView(
            slivers: [
              DesktopSliverGutterClearance(
                sliver: SliverToBoxAdapter(
                  child: SizedBox(key: sliverKey, height: 1200),
                ),
              ),
            ],
          );
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: MaterialApp(
                locale: Locale(language),
                localizationsDelegates: const [
                  AppLocalizations.delegate,
                  ...GlobalMaterialLocalizations.delegates,
                ],
                supportedLocales: AppLocalizations.supportedLocales,
                scrollBehavior: const AppScrollBehavior(),
                home: Scaffold(
                  body: DesktopPageFrame(
                    child: DesktopPageLayoutScope(
                      layout: layout,
                      child: Builder(
                        builder: (context) => Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: kDesktopPageInset,
                              ).onDesktopPageLine(context),
                              child: const SizedBox(
                                key: absoluteKey,
                                height: 24,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsetsDirectional.symmetric(
                                horizontal: kDesktopPageInset,
                              ).onDesktopPageLine(context),
                              child: const SizedBox(
                                key: directionalKey,
                                height: 24,
                              ),
                            ),
                            Expanded(
                              child: fullBleed
                                  ? const DesktopFullBleedScroll(
                                      child: scrollView,
                                    )
                                  : scrollView,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );

          void expectLayout({required bool right}) {
            for (final key in [absoluteKey, directionalKey]) {
              final content = tester.getRect(find.byKey(key));
              expect(content.left, kDesktopPageInset);
              expect(width - content.right, kDesktopPageInset);
              expect(
                Directionality.of(tester.element(find.byKey(key))),
                language == 'ar' ? TextDirection.rtl : TextDirection.ltr,
              );
            }
            final contentElement = tester.element(find.byKey(absoluteKey));
            final pageLine = fullBleed ? kDesktopPageInset : 0.0;
            final flipped = (language == 'ar') != right;
            expect(
              desktopPageLineStart(contentElement, 13),
              flipped ? 13 : pageLine,
            );
            expect(
              desktopPageLineEnd(contentElement, 4),
              flipped ? max(4.0, pageLine) : 4,
            );
            final scrollBounds = tester.getRect(find.byType(Scrollbar));
            final sidebarInset = fullBleed ? 0 : kDesktopPageInset;
            expect(scrollBounds.left, right ? 0 : sidebarInset);
            expect(width - scrollBounds.right, right ? sidebarInset : 0);
            final content = tester.getRect(find.byKey(sliverKey));
            expect(
              content.left - scrollBounds.left,
              right ? kDesktopScrollbarGutter : 0,
            );
            expect(
              scrollBounds.right - content.right,
              right ? 0 : kDesktopScrollbarGutter,
            );
            expect(
              tester
                  .widget<Scrollbar>(find.byType(Scrollbar))
                  .scrollbarOrientation,
              right ? ScrollbarOrientation.left : ScrollbarOrientation.right,
            );
          }

          expectLayout(right: !onRight);
          container.read(navigationSideProvider.notifier).update(side);
          await tester.pumpAndSettle();
          expectLayout(right: onRight);
        },
      );
    }
  }

  testWidgets('desktop pages start on the shared page line', (tester) async {
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('window_manager'),
          (call) async => call.method == 'isMaximized' ? false : null,
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('window_manager'),
            null,
          ),
    );
    final categories = [_category(1, 'One'), _category(2, 'Two')];

    Future<void> pump(Widget page, {bool persistentSearch = false}) async {
      SharedPreferences.setMockInitialValues({
        DBKeys.libraryPersistentSearchBar.name: persistentSearch,
      });
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            downloadsPausedBadgeProvider.overrideWith((ref) => false),
            extensionUpdateBadgeCountProvider.overrideWith((ref) async => 0),
            updatesNewChapterCountProvider.overrideWith((ref) async => 0),
            failedUpdatesProvider.overrideWith((ref) async => []),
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
              AsyncData(categories),
            ),
            visibleCategoryListProvider.overrideWithValue(
              AsyncData(categories),
            ),
            categoryMangaListProvider.overrideWith(
              (ref, categoryId) async => <Fragment$MangaDto>[],
            ),
            libraryMangaListProvider.overrideWith(
              (ref) async => <Fragment$MangaDto>[],
            ),
            for (final id in [1, 2])
              categoryMangaListWithQueryAndFilterProvider(
                categoryId: id,
              ).overrideWithValue(
                AsyncData([for (var i = 1; i <= 6; i++) _manga(id * 100 + i)]),
              ),
            readingHistoryProvider.overrideWith(_FakeReadingHistory.new),
          ],
          child: MaterialApp(
            scrollBehavior: const AppScrollBehavior(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: DetailNavigationShellScreen(child: page),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
    }

    void expectOnLine(
      String page,
      Finder content, {
      double top = 0,
      double? centredWidth,
    }) {
      final sidebar = tester.getRect(find.byType(BigScreenNavigationBar));
      final topBar = tester.getRect(find.byType(DesktopTopBar));
      final rect = tester.getRect(content.first);
      final pageWidth = topBar.right - sidebar.right - kDesktopPageInset;
      final centring = centredWidth == null
          ? 0
          : max(0, (pageWidth - centredWidth) / 2);
      expect(
        rect.left - sidebar.right,
        kDesktopPageInset + centring,
        reason: '$page left edge',
      );
      expect(
        rect.top - topBar.bottom,
        top == 0 ? kDesktopPageInset : top,
        reason: '$page top edge',
      );
    }

    await pump(const LibraryScreen(categoryId: 1));
    expect(tester.takeException(), isNull);
    final tabLabel = find.text('All', findRichText: true);
    expect(
      tester.getRect(tabLabel).left -
          tester.getRect(find.byType(BigScreenNavigationBar)).right,
      kDesktopPageInset,
      reason: 'Library first category label',
    );
    final cover = find.descendant(
      of: find.byType(MangaCoverGridTile).first,
      matching: find.byType(Material),
    );
    expectOnLine(
      'Library grid',
      cover,
      top: kCategoryTabStripHeight + DesktopPageHeader.gap,
    );

    await pump(const LibraryScreen(categoryId: 1), persistentSearch: true);
    expect(tester.takeException(), isNull);
    expectOnLine(
      'Library persistent search grid',
      cover,
      top: kCategoryTabStripHeight + DesktopPageHeader.gap,
    );
    final coverRight = find.byType(MangaCoverGridTile).evaluate().map(
      (element) => tester.getRect(
        find.descendant(
          of: find.byWidget(element.widget),
          matching: find.byType(Material),
        ).first,
      ).right,
    ).reduce(max);
    expect(
      tester.view.physicalSize.width - coverRight,
      kDesktopScrollbarGutter,
      reason: 'Library persistent search covers clear the scrollbar thumb',
    );

    await pump(const HistoryScreen());
    expect(tester.takeException(), isNull);
    expectOnLine(
      'History heading',
      find.text('Today'),
      centredWidth: kDesktopListMaxWidth,
    );
    final thumbnail = find.descendant(
      of: find.byType(HistoryItemTile),
      matching: find.byType(ClipRRect),
    );
    expect(
      tester.getRect(thumbnail.first).left -
          tester.getRect(find.byType(BigScreenNavigationBar)).right,
      kDesktopPageInset,
      reason: 'History thumbnail',
    );

    await pump(const DownloadsScreen());
    expect(tester.takeException(), isNull);
    expectOnLine('Downloads', find.byType(DesktopViewSwitch));
    await tester.tap(find.text('On device'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    expectOnLine('Downloads on device', find.byType(DesktopViewSwitch));

    await pump(const SettingsScreen());
    expect(tester.takeException(), isNull);
    expectOnLine(
      'Settings',
      find.text('App'),
      centredWidth: kDesktopSettingsMaxWidth,
    );
  });

  testWidgets('staggered cover grid lays out inside the desktop bleed', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: MaterialApp(
          home: Scaffold(
            body: DesktopPageFrame(
              child: DesktopPageLayoutScope(
                layout: DesktopPageLayout.standard,
                child: CustomScrollView(
                  slivers: [
                    DesktopSliverBleed.coverGrid(
                      sliver: SliverMasonryGrid.count(
                        crossAxisCount: 4,
                        mainAxisSpacing: 2,
                        crossAxisSpacing: 2,
                        childCount: 10,
                        itemBuilder: (context, index) => SizedBox(
                          height: 100 + (index % 3) * 40.0,
                          child: Text('tile $index'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('tile 0'), findsOneWidget);
  });
}
