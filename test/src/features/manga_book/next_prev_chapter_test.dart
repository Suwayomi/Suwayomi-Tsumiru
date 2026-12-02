// Regression tests: a chapter absent from the filtered list (e.g. unread-only
// filter while re-reading) must resolve to NO neighbours, not an arbitrary one.

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/chapter_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/controller/manga_details_controller.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

ChapterDto _chapter({
  required int id,
  required String name,
  int sourceOrder = 0,
  double number = 0,
  String? scanlator,
}) => Fragment$ChapterDto(
  chapterNumber: number,
  fetchedAt: '0',
  id: id,
  mangaId: 1,
  name: name,
  pageCount: 0,
  sourceOrder: sourceOrder,
  uploadDate: '0',
  url: '',
  scanlator: scanlator,
  meta: const [],
  user: Fragment$ChapterDto$user(
    isBookmarked: false,
    isDownloaded: false,
    isRead: false,
    lastPageRead: 0,
    lastReadAt: '0',
  ),
);

class _FakeChapterList extends MangaChapterList {
  _FakeChapterList(this.chapters);
  final List<ChapterDto> chapters;

  @override
  Future<List<ChapterDto>?> build({required int mangaId}) async => chapters;
}

class _FixedPreferredScanlators extends MangaPreferredScanlators {
  _FixedPreferredScanlators(this.groups);
  final List<String> groups;
  @override
  List<String> build({required int mangaId}) => groups;
}

Future<ProviderContainer> _container(
  List<ChapterDto> chapters, {
  List<String> preferred = const [],
}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      mangaChapterListProvider(
        mangaId: 1,
      ).overrideWith(() => _FakeChapterList(chapters)),
      mangaPreferredScanlatorsProvider(
        mangaId: 1,
      ).overrideWith(() => _FixedPreferredScanlators(preferred)),
    ],
  );
  addTearDown(c.dispose);
  await c.read(mangaChapterListProvider(mangaId: 1).future);
  return c;
}

void main() {
  final chapters = [
    _chapter(id: 1, name: 'One', number: 1, sourceOrder: 1),
    _chapter(id: 2, name: 'Two', number: 2, sourceOrder: 2),
    _chapter(id: 3, name: 'Three', number: 3, sourceOrder: 3),
  ];

  test('a chapter absent from the filtered list has NO neighbours', () async {
    final c = await _container(chapters);
    final pair = c.read(
      getNextAndPreviousChaptersProvider(mangaId: 1, chapterId: 9999),
    );
    expect(pair, isNotNull);
    // Before the fix, indexWhere == -1 resolved one side to filteredList[0].
    expect(pair!.first, isNull);
    expect(pair.second, isNull);
  });

  test(
    'preferred group set: open non-preferred chapter is kept, neighbours are preferred-only',
    () async {
      final rows = [
        _chapter(id: 1, name: 'Ch. 3', number: 3, sourceOrder: 0, scanlator: 'official'),
        _chapter(id: 2, name: 'Ch. 4', number: 4, sourceOrder: 1, scanlator: 'official'),
        _chapter(id: 3, name: 'Ch. 5', number: 5, sourceOrder: 2, scanlator: 'official'),
        _chapter(id: 4, name: 'Ch. 4', number: 4, sourceOrder: 3, scanlator: 'unofficial'),
        _chapter(id: 5, name: 'Ch. 5', number: 5, sourceOrder: 4, scanlator: 'unofficial'),
      ];
      final c = await _container(rows, preferred: const ['unofficial']);
      final list = c
          .read(
            mangaChapterListWithFilterProvider(
              mangaId: 1,
              keepChapterId: 2,
              readerScanlatorGroup: 'official',
            ),
          )
          .value!;
      expect(list.map((e) => e.id), [5, 2]);
      final pair = c.read(
        getNextAndPreviousChaptersProvider(
          mangaId: 1,
          chapterId: 2,
          readerScanlatorGroup: 'official',
        ),
      );
      expect(pair!.first?.id, 5);
      expect(pair.second, isNull);
    },
  );

  test(
    'differently named copies with the same number are skipped in the reader',
    () async {
      final rows = [
        _chapter(id: 1, name: 'Ch. 4', number: 4, sourceOrder: 0, scanlator: 'official'),
        _chapter(id: 2, name: 'Ch. 4 - Title', number: 4, sourceOrder: 1, scanlator: 'unofficial'),
        _chapter(id: 3, name: 'Ch. 5', number: 5, sourceOrder: 2, scanlator: 'official'),
        _chapter(id: 4, name: 'Ch. 5 - Title', number: 5, sourceOrder: 3, scanlator: 'unofficial'),
      ];
      final c = await _container(rows);
      final list = c
          .read(
            mangaChapterListWithFilterProvider(
              mangaId: 1,
              keepChapterId: 1,
              readerScanlatorGroup: 'official',
            ),
          )
          .value!;
      expect(list.map((e) => e.id), [3, 1]);
      final pair = c.read(
        getNextAndPreviousChaptersProvider(
          mangaId: 1,
          chapterId: 1,
          readerScanlatorGroup: 'official',
        ),
      );
      expect(pair!.first?.id, 3);
      expect(pair.second, isNull);
    },
  );
}
