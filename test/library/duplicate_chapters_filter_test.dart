// The duplicate-chapters filter reads ids from a complementary request; the
// library list itself no longer carries hasDuplicateChapters.

// ignore_for_file: prefer_const_constructors

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_controller.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';

Fragment$MangaDto _manga(int id, {bool? hasDuplicateChapters}) =>
    Fragment$MangaDto(
      id: id,
      title: 'Manga $id',
      chapters: Fragment$MangaDto$chapters(totalCount: 0),
      genre: const [],
      hasDuplicateChapters: hasDuplicateChapters,
      initialized: true,
      meta: const [],
      sourceId: '1',
      status: Enum$MangaStatus.ONGOING,
      categories: Fragment$MangaDto$categories(nodes: const []),
      trackRecords: Fragment$MangaDto$trackRecords(nodes: const []),
      updateStrategy: Enum$UpdateStrategy.ALWAYS_UPDATE,
      url: 'https://example.com/manga/$id',
      user: Fragment$MangaDto$user(
        bookmarkCount: 0,
        downloadCount: 0,
        inLibrary: true,
        inLibraryAt: '0',
        unreadCount: 0,
      ),
    );

List<int> _filter(
  List<Fragment$MangaDto> input, {
  bool? duplicateChapters,
  Set<int>? duplicateChapterIds,
}) => applyLibraryFilterSort(
  input,
  query: null,
  mangaFilterUnread: null,
  mangaFilterDownloaded: null,
  mangaFilterCompleted: null,
  mangaFilterStarted: null,
  mangaFilterBookmarked: null,
  mangaFilterOffline: null,
  offlineMangaIds: const {},
  mangaFilterLewd: null,
  mangaFilterMinRating: 0,
  filterCategories: false,
  filterCategoriesInclude: const {},
  filterCategoriesExclude: const {},
  filterTags: false,
  filterTagsInclude: const {},
  filterTagsExclude: const {},
  sortedBy: MangaSort.alphabetical,
  sortedDirection: true,
  duplicateChapters: duplicateChapters,
  duplicateChapterIds: duplicateChapterIds,
).map((m) => m.id).toList();

void main() {
  final library = [_manga(1), _manga(2), _manga(3)];

  test('the filter keeps the series the complementary ids name', () {
    expect(
      _filter(library, duplicateChapters: true, duplicateChapterIds: {2}),
      [2],
    );
    expect(
      _filter(library, duplicateChapters: false, duplicateChapterIds: {2}),
      [1, 3],
    );
  });

  test('without the ids, the series field decides and null counts as none', () {
    final withField = [
      _manga(1, hasDuplicateChapters: true),
      _manga(2),
      _manga(3, hasDuplicateChapters: false),
    ];
    expect(_filter(withField, duplicateChapters: true), [1]);
    expect(_filter(withField, duplicateChapters: false), [2, 3]);
  });

  test('the ids are ignored while the filter is off', () {
    expect(_filter(library, duplicateChapterIds: {2}), [1, 2, 3]);
  });
}
