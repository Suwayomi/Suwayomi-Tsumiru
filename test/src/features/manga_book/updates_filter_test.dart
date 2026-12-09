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
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/controller/updates_filter_controller.dart';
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

MangaDto _manga(int id, {List<int> categoryIds = const []}) =>
    Fragment$MangaDto(
      id: id,
      title: 'Series $id',
      chapters: Fragment$MangaDto$chapters(totalCount: 5),
      genre: const [],
      initialized: true,
      meta: const [],
      sourceId: '1',
      status: Enum$MangaStatus.ONGOING,
      categories: Fragment$MangaDto$categories(
        nodes: [
          for (final categoryId in categoryIds)
            Fragment$MangaDto$categories$nodes(id: categoryId),
        ],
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

      // updatesView.sq counts finished chapters as neither started nor not-started.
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
      libraryMangaListProvider.overrideWith(
        (ref) async => [
          _manga(1, categoryIds: [1]),
          _manga(2, categoryIds: [2]),
        ],
      ),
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
  final filterSub = container.listen(updatesFilterProvider, (_, _) {});
  addTearDown(filterSub.close);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Edit'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('One'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Two'));
  await tester.pumpAndSettle();
  expect(prefs.getStringList('updatesFilterCategoriesInclude'), ['1', '2']);
  expect(container.read(updatesFilterProvider).mangaIdsInclude?.values, [1, 2]);
  await tester.tap(find.text('Close'));
  await tester.pumpAndSettle();
  expect(find.text('+One, +Two'), findsOneWidget);
  expect(tester.takeException(), isNull);
});
}
