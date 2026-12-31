// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/manga_book/data/manga_book/manga_book_repository.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/chapter_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter_batch/chapter_batch_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/update_status/update_status_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/controller/updates_filter_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/controller/updates_grouping_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/updates_screen.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/widgets/chapter_manga_list_tile.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/network/first_screen_load.dart';

ChapterWithMangaDto _row(
  int id, {
  int mangaId = 1,
  bool isRead = false,
  int lastPageRead = 0,
}) => Fragment$ChapterWithMangaDto(
  id: id,
  mangaId: mangaId,
  name: 'Chapter $id',
  chapterNumber: id.toDouble(),
  sourceOrder: id,
  scanlator: null,
  pageCount: 10,
  fetchedAt: '1700000000',
  uploadDate: '1700000000',
  url: '',
  meta: const <Fragment$ChapterWithMangaDto$meta>[],
  user: Fragment$ChapterWithMangaDto$user(
    isRead: isRead,
    isBookmarked: false,
    isDownloaded: false,
    lastPageRead: lastPageRead,
    lastReadAt: '0',
  ),
  manga: Fragment$MangaBaseDto(
    id: mangaId,
    title: 'Series $mangaId',
    genre: const [],
    initialized: true,
    status: Enum$MangaStatus.ONGOING,
    updateStrategy: Enum$UpdateStrategy.ALWAYS_UPDATE,
    url: '',
    sourceId: '1',
    chaptersLastFetchedAt: '0',
    lastFetchedAt: '0',
    meta: const [],
    user: Fragment$MangaBaseDto$user(
      inLibrary: true,
      inLibraryAt: '0',
      unreadCount: 1,
    ),
  ),
);

class _FakeUpdatesRepository extends UpdatesRepository {
  _FakeUpdatesRepository()
    : super(
        GraphQLClient(
          link: Link.function((request, [forward]) => const Stream.empty()),
          cache: GraphQLCache(),
        ),
        GraphQLClient(
          link: Link.function((request, [forward]) => const Stream.empty()),
          cache: GraphQLCache(),
        ),
      );

  final List<int> requestedOffsets = [];
  int _callCount = 0;

  @override
  Future<VisibleUpdatesPage?> getVisibleUpdatesPage({
    int offset = 0,
    UpdatesFilter filter = kNoUpdatesFilter,
  }) async {
    requestedOffsets.add(offset);
    _callCount++;
    if (_callCount == 1) {
      return (
        nodes: [
          for (var i = 10; i < 30; i++) _row(i, mangaId: i),
        ],
        hasNextPage: true,
        nextOffset: 20,
      );
    }
    return (
      nodes: [_row(30, mangaId: 30)],
      hasNextPage: false,
      nextOffset: offset + 1,
    );
  }
}

class _FixedListDisplayMode extends UpdatesDisplayModeNotifier {
  @override
  UpdatesDisplayMode? build() => UpdatesDisplayMode.list;
}

class _FixedGroupingMode extends UpdatesGroupingModeNotifier {
  @override
  UpdatesGroupingMode? build() => UpdatesGroupingMode.disabled;
}

void main() {
  testWidgets(
    'UpdatesScreen replays confirmed read updates after returning from offstage and shifts Unread pagination offset',
    (tester) async {
      SharedPreferences.setMockInitialValues(const {});
      final prefs = await SharedPreferences.getInstance();
      final updatesRepo = _FakeUpdatesRepository();
      final gqlClient = GraphQLClient(
        link: Link.function((request, [forward]) {
          final input = request.variables['input'] as Map<String, dynamic>;
          final id = input['id'] as int;
          return Stream.value(
            Response(
              data: {
                '__typename': 'Mutation',
                'updateChapter': {
                  '__typename': 'UpdateChapterPayload',
                  'chapter': _row(
                    id,
                    mangaId: id,
                    isRead: true,
                    lastPageRead: 9,
                  ).toJson(),
                },
              },
              response: const {},
            ),
          );
        }),
        cache: GraphQLCache(),
      );

      final visible = ValueNotifier<bool>(true);
      late ProviderContainer container;
      const unreadFilter = (
        downloaded: null,
        unread: true,
        started: null,
        bookmarked: null,
        categoriesInclude: SortedIds<String>.sorted(<String>[]),
        categoriesExclude: SortedIds<String>.sorted(<String>[]),
        mangaIdsInclude: null,
        mangaIdsExclude: null,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            graphQlClientProvider.overrideWithValue(gqlClient),
            updatesRepositoryProvider.overrideWithValue(updatesRepo),
            updatesFilterProvider.overrideWithValue(unreadFilter),
            updatesHasActiveFiltersProvider.overrideWithValue(true),
            updatesDisplayModeProvider.overrideWith(_FixedListDisplayMode.new),
            updatesGroupingModeProvider.overrideWith(_FixedGroupingMode.new),
            libraryLastUpdatedProvider.overrideWith((ref) async => null),
            updateProgressSocketProvider.overrideWith(
              (ref) => const Stream<UpdateProgressDto?>.empty(),
            ),
            updateProgressSummaryProvider.overrideWith((ref) async => null),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Builder(
              builder: (context) {
                container = ProviderScope.containerOf(context);
                return ValueListenableBuilder<bool>(
                  valueListenable: visible,
                  builder: (_, on, _) => TickerMode(
                    enabled: on,
                    child: const UpdatesScreen(),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(updatesRepo.requestedOffsets, [0]);
      // The first page is what launch work waits for when the app opens here.
      final firstScreen = container.read(firstScreenLoadProvider)
        ..shown(StartScreen.updates);
      expect(firstScreen.isSettled, isTrue);
      final tilesBefore = tester
          .widgetList<ChapterMangaListTile>(find.byType(ChapterMangaListTile))
          .toList();
      expect(tilesBefore.firstWhere((t) => t.chapterWithMangaDto.id == 10).chapterWithMangaDto.user.isRead, isFalse);
      expect(tilesBefore.firstWhere((t) => t.chapterWithMangaDto.id == 11).chapterWithMangaDto.user.isRead, isFalse);

      visible.value = false;
      await tester.pump();

      final repo = container.read(mangaBookRepositoryProvider);
      await repo.putChapter(
        chapterId: 10,
        patch: ChapterChange(isRead: true, lastPageRead: 9),
      );
      await repo.putChapter(
        chapterId: 11,
        patch: ChapterChange(isRead: true, lastPageRead: 9),
      );

      visible.value = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final tilesAfter = tester
          .widgetList<ChapterMangaListTile>(find.byType(ChapterMangaListTile))
          .toList();
      expect(tilesAfter.firstWhere((t) => t.chapterWithMangaDto.id == 10).chapterWithMangaDto.user.isRead, isTrue);
      expect(tilesAfter.firstWhere((t) => t.chapterWithMangaDto.id == 11).chapterWithMangaDto.user.isRead, isTrue);

      await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(updatesRepo.requestedOffsets, [0, 18]);
    },
  );
}
