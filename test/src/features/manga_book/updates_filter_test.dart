// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/library/domain/category/category_model.dart';
import 'package:tsumiru/src/features/library/domain/category/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/library/presentation/category/controller/edit_category_controller.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/chapter_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/controller/updates_filter_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/controller/updates_new_chapter_badge.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/widgets/updates_filter_content.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';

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

class _Categories extends CategoryController {
  @override
  Future<List<CategoryDto>?> build() async => [
    _category(1, 'One'),
    _category(2, 'Two'),
  ];
}

ChapterWithMangaDto _chapterRow(
  int id, {
  required int fetchedAt,
  required int inLibraryAt,
}) => Fragment$ChapterWithMangaDto(
  chapterNumber: id.toDouble(),
  fetchedAt: '$fetchedAt',
  id: id,
  user: Fragment$ChapterWithMangaDto$user(
    isBookmarked: false,
    isDownloaded: false,
    isRead: false,
    lastPageRead: 0,
    lastReadAt: '0',
  ),
  mangaId: 1,
  name: 'Ch $id',
  pageCount: 10,
  scanlator: 'A',
  sourceOrder: id,
  uploadDate: '0',
  url: '/c/$id',
  meta: const [],
  manga: Fragment$MangaBaseDto(
    genre: const [],
    id: 1,
    initialized: true,
    meta: const [],
    sourceId: '1',
    status: Enum$MangaStatus.ONGOING,
    thumbnailUrl: null,
    thumbnailUrlLastFetched: '0',
    title: 'Series 1',
    updateStrategy: Enum$UpdateStrategy.ALWAYS_UPDATE,
    url: '/manga/1',
    user: Fragment$MangaBaseDto$user(
      inLibrary: true,
      inLibraryAt: '$inLibraryAt',
      unreadCount: 0,
    ),
  ),
);

void main() {
  group('updatesFilterInput', () {
    test('inverts unread into the server isRead field', () {
      final unread = updatesFilterInput((
        downloaded: null,
        unread: true,
        started: null,
        bookmarked: null,
        categoriesInclude: SortedIds(const []),
        categoriesExclude: SortedIds(const []),
        mangaIdsInclude: null,
        mangaIdsExclude: null,
      ))!;
      expect(unread.isRead?.equalTo, false);

      final read = updatesFilterInput((
        downloaded: null,
        unread: false,
        started: null,
        bookmarked: null,
        categoriesInclude: SortedIds(const []),
        categoriesExclude: SortedIds(const []),
        mangaIdsInclude: null,
        mangaIdsExclude: null,
      ))!;
      expect(read.isRead?.equalTo, true);

      // Komikku's updatesView.sq requires read = 0 on BOTH sides of started,
      // so a finished chapter is neither started nor not-started.
      final started = updatesFilterInput((
        downloaded: null,
        unread: null,
        started: true,
        bookmarked: null,
        categoriesInclude: SortedIds(const []),
        categoriesExclude: SortedIds(const []),
        mangaIdsInclude: null,
        mangaIdsExclude: null,
      ))!;
      expect(started.and, hasLength(2));
      expect(started.and!.first.isRead?.equalTo, false);
      expect(started.and!.last.lastPageRead?.greaterThan, 0);
    });

    test('chapters from hidden scanlators are dropped', () {
      List<({String key, String value})> metaFor(List<String>? preferred) => [
        if (preferred != null)
          (
            key: MangaMetaKeys.preferredScanlators.key,
            value: jsonEncode(preferred),
          ),
      ];
      expect(
        isHiddenByScanlatorFilter(meta: metaFor(['A']), scanlator: 'B'),
        isTrue,
      );
      expect(
        isHiddenByScanlatorFilter(meta: metaFor(['A']), scanlator: 'A'),
        isFalse,
      );
      expect(
        isHiddenByScanlatorFilter(meta: metaFor(null), scanlator: 'B'),
        isFalse,
      );
      expect(
        isHiddenByScanlatorFilter(meta: metaFor(['A']), scanlator: null),
        isTrue,
      );
    });
    test('collectVisibleUpdatesPage fast-forwards past large pre-library backlogs', () async {
      final feed = [
        for (var i = 0; i < 620; i++)
          _chapterRow(i, fetchedAt: 100, inLibraryAt: 100),
        for (var i = 620; i < 680; i++)
          _chapterRow(i, fetchedAt: 200, inLibraryAt: 100),
      ];
      var calls = 0;
      final firstPage = await collectVisibleUpdatesPage(
        startOffset: 0,
        fetchWindow: (offset, first) async {
          calls++;
          if (offset >= feed.length) return const [];
          return feed.skip(offset).take(first).toList();
        },
      );
      expect(firstPage, isNotNull);
      expect(firstPage!.nodes.map((c) => c.id), List.generate(50, (i) => 620 + i));
      expect(firstPage.hasNextPage, isTrue);
      expect(firstPage.nextOffset, 670);
      expect(calls, lessThanOrEqualTo(3));

      final secondPage = await collectVisibleUpdatesPage(
        startOffset: firstPage.nextOffset,
        fetchWindow: (offset, first) async =>
            offset >= feed.length ? const [] : feed.skip(offset).take(first).toList(),
      );
      expect(secondPage!.nodes.map((c) => c.id), List.generate(10, (i) => 670 + i));
      expect(secondPage.hasNextPage, isFalse);
    });

    test('countVisibleNewChapters paginates past hidden backlogs and caps at 100', () async {
      final feed = [
        for (var i = 0; i < 600; i++)
          (
            fetchedAt: '100',
            inLibraryAt: '100',
            meta: const <({String key, String value})>[],
            scanlator: 'A',
          ),
        for (var i = 0; i < 140; i++)
          (
            fetchedAt: '200',
            inLibraryAt: '100',
            meta: const <({String key, String value})>[],
            scanlator: 'A',
          ),
      ];
      final count = await countVisibleNewChapters(
        fetchPage: (offset, first) async =>
            offset >= feed.length ? const [] : feed.skip(offset).take(first).toList(),
      );
      expect(count, 100);
    });
  });

  testWidgets('Updates category dialog saves two picks and updates the summary', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        categoryControllerProvider.overrideWith(_Categories.new),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: UpdatesCategoryFilter()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('One'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Two'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('+One, +Two'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
