// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../global_providers/global_providers.dart';
import '../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/webui_meta/webui_chapter_filter_meta.dart';
import '../../../../utils/webui_meta/webui_meta_codec.dart';
import '../../../../utils/webui_meta/webui_meta_repository.dart';
import '../../../library/domain/category/category_model.dart';
import '../../../offline/data/offline_database.dart';
import '../../../offline/data/offline_repository.dart';
import '../../../offline/data/webui_chapter_sort_meta.dart';
import '../../domain/chapter/chapter_model.dart';
import '../../domain/chapter_batch/chapter_batch_model.dart';
import '../../domain/chapter_page/chapter_page_model.dart';
import '../../domain/manga/manga_model.dart';
import '../downloads/downloads_repository.dart';
import './__generated__/query.graphql.dart';

part 'manga_book_repository.g.dart';

typedef ConfirmedChapterReadState = ({bool isRead, int lastPageRead});

typedef ConfirmedChapterReadUpdate = ({
  int revision,
  Map<int, ConfirmedChapterReadState> chapters,
});

const _kMaxConfirmedReadHistory = 200;

final confirmedChapterReadUpdatesProvider =
    NotifierProvider<
      ConfirmedChapterReadUpdates,
      List<ConfirmedChapterReadUpdate>
    >(ConfirmedChapterReadUpdates.new);

class ConfirmedChapterReadUpdates
    extends Notifier<List<ConfirmedChapterReadUpdate>> {
  int _revision = 0;

  @override
  List<ConfirmedChapterReadUpdate> build() => const [];

  void record(Map<int, ConfirmedChapterReadState> chapters) {
    if (chapters.isEmpty) return;
    final next = <ConfirmedChapterReadUpdate>[
      ...state,
      (
        revision: ++_revision,
        chapters: Map<int, ConfirmedChapterReadState>.unmodifiable(chapters),
      ),
    ];
    state = next.length > _kMaxConfirmedReadHistory
        ? next.sublist(next.length - _kMaxConfirmedReadHistory)
        : next;
  }
}

class MangaBookRepository {
  const MangaBookRepository(
    this.client, {
    this.readOfflineDb,
    this.onReadStateConfirmed,
  });
  final GraphQLClient client;
  final OfflineDatabase? Function()? readOfflineDb;
  final void Function(Map<int, ConfirmedChapterReadState> chapters)?
  onReadStateConfirmed;

  Future<MangaDto?> addMangaToLibrary(int mangaId) => client
      .mutate$UpdateManga(
        Options$Mutation$UpdateManga(
          variables: Variables$Mutation$UpdateManga(
            withLibraryFields: false,
            input: Input$UpdateMangaInput(
              id: mangaId,
              patch: Input$UpdateMangaPatchInput(inLibrary: true),
            ),
          ),
        ),
      )
      .getData((data) => data.updateManga?.manga);

  /// Returns only server-confirmed IDs; a partial apply may return fewer than [mangaIds].
  Future<List<int>> addMangasToLibrary(List<int> mangaIds) => client
      .mutate$UpdateMangas(
        Options$Mutation$UpdateMangas(
          variables: Variables$Mutation$UpdateMangas(
            input: Input$UpdateMangasInput(
              ids: mangaIds,
              patch: Input$UpdateMangaPatchInput(inLibrary: true),
            ),
          ),
        ),
      )
      .getData((data) => data.updateMangas?.mangas.map((m) => m.id).toList())
      .then((ids) => ids ?? const []);

  Future<void> removeMangaFromLibrary(int mangaId) async {
    final metas = await WebUiMetaRepository(client).readGlobalMetas();
    final forget = readWebUiValue(metas, 'removeMangaFromCategories');
    final removed = await client
      .mutate$UpdateManga(
        Options$Mutation$UpdateManga(
          variables: Variables$Mutation$UpdateManga(
              withLibraryFields: false,
            input: Input$UpdateMangaInput(
              id: mangaId,
              patch: Input$UpdateMangaPatchInput(inLibrary: false),
            ),
          ),
        ),
      )
      .getData((data) => data.updateManga?.manga);
    if (removed == null || removed.user.inLibrary) {
      throw StateError('Library removal was not confirmed');
    }
    await cancelQueuedDownloadsForManga(client, mangaId).catchError((_) {});
    if (forget != null && decodeWebUiBool(forget)) {
      await updateMangasCategories([mangaId], clearCategories: true);
    }
  }

  Future<void> modifyBulkChapters(ChapterBatch batch) async {
    final updated = await client
        .mutate$UpdateChapters(
          Options$Mutation$UpdateChapters(
            variables: Variables$Mutation$UpdateChapters(input: batch),
          ),
        )
        .getData((data) => data.updateChapters?.chapters);
    if (batch.patch.isRead != null && updated != null && updated.isNotEmpty) {
      onReadStateConfirmed?.call({
        for (final chapter in updated)
          chapter.id: (
            isRead: chapter.user.isRead,
            lastPageRead: chapter.user.lastPageRead,
          ),
      });
    }
  }

  Future<void> deleteChapters(List<int> chapterIds) => client
      .mutate$DeleteDownloadedChapters(
        Options$Mutation$DeleteDownloadedChapters(
          variables: Variables$Mutation$DeleteDownloadedChapters(
            input: Input$DeleteDownloadedChaptersInput(ids: chapterIds),
          ),
        ),
      )
      // Throw on server failure so callers do not delete the device copy.
      .getData((data) {});

  Future<MangaDto?> getManga({
    required int mangaId,
  }) =>
      client
          .query$GetManga(Options$Query$GetManga(
          variables: Variables$Query$GetManga(
            withLibraryFields: false,
            id: mangaId,
          ),
          ))
          .getData((data) => data.manga);

  Future<List<CategoryDto>?> getMangaCategoryList({
    required int mangaId,
  }) async =>
      client
          .query$GetMangaCategories(
            Options$Query$GetMangaCategories(
              variables: Variables$Query$GetMangaCategories(id: mangaId),
            ),
          )
          .getData((data) => data.manga.categories.nodes);

  Future<void> addMangaToCategory(int mangaId, int categoryId) => client
      .mutate$UpdateMangaCategories(
        Options$Mutation$UpdateMangaCategories(
          variables: Variables$Mutation$UpdateMangaCategories(
            updateCategoryInput: Input$UpdateMangaCategoriesInput(
              id: mangaId,
              patch: Input$UpdateMangaCategoriesPatchInput(
                addToCategories: [categoryId],
              ),
            ),
          ),
        ),
      )
      .getData((data) {});

  Future<void> removeMangaFromCategory(int mangaId, int categoryId) => client
      .mutate$UpdateMangaCategories(
        Options$Mutation$UpdateMangaCategories(
          variables: Variables$Mutation$UpdateMangaCategories(
            updateCategoryInput: Input$UpdateMangaCategoriesInput(
              id: mangaId,
              patch: Input$UpdateMangaCategoriesPatchInput(
                removeFromCategories: [categoryId],
              ),
            ),
          ),
        ),
      )
      .getData((data) {});

  /// Empty [addTo] and [removeFrom] lists are no-ops.
  Future<void> updateMangasCategories(
    List<int> mangaIds, {
    List<int> addTo = const [],
    List<int> removeFrom = const [],
    bool clearCategories = false,
  }) =>
      client
          .mutate$UpdateMangasCategories(
            Options$Mutation$UpdateMangasCategories(
              variables: Variables$Mutation$UpdateMangasCategories(
                input: Input$UpdateMangasCategoriesInput(
                  ids: mangaIds,
                  patch: Input$UpdateMangaCategoriesPatchInput(
                clearCategories: clearCategories,
                    addToCategories: addTo,
                    removeFromCategories: removeFrom,
                  ),
                ),
              ),
            ),
          )
          .getData((data) {});


  Future<ChapterDto?> getChapter({
    required int chapterId,
  }) async =>
      client
          .query$GetChapter(
            Options$Query$GetChapter(
              variables: Variables$Query$GetChapter(
                id: chapterId,
              ),
            ),
          )
          .getData((data) => data.chapter);

  Future<ChapterPagesDto?> getChapterPages({
    required int chapterId,
  }) async =>
      client
          .mutate$GetChapterPages(
            Options$Mutation$GetChapterPages(
              variables: Variables$Mutation$GetChapterPages(
                  input: Input$FetchChapterPagesInput(chapterId: chapterId)),
            ),
          )
          .getData((data) => data.fetchChapterPages);

  Future<void> putChapter({
    required int chapterId,
    required ChapterChange patch,
  }) async {
    final updated = await client
        .mutate$UpdateChapter(
          Options$Mutation$UpdateChapter(
            variables: Variables$Mutation$UpdateChapter(
              input: Input$UpdateChapterInput(
                id: chapterId,
                patch: patch,
              ),
            ),
          ),
        )
        // Throw on failure so offline callers keep the change pending.
        .getData((data) => data.updateChapter?.chapter);
    if (patch.isRead != null && updated != null) {
      onReadStateConfirmed?.call({
        updated.id: (
          isRead: updated.user.isRead,
          lastPageRead: updated.user.lastPageRead,
        ),
      });
    }
  }

  Future<void> patchMangaMeta({
    required int mangaId,
    required String key,
    required dynamic value,
  }) async {
    if ({
      kWebUiSortByMetaKey,
      kWebUiReverseMetaKey,
      kWebUiUnreadMetaKey,
      kWebUiDownloadedMetaKey,
      kWebUiBookmarkedMetaKey,
    }.contains(key)) {
      await WebUiMetaRepository(
        client,
        readOfflineDb: readOfflineDb,
      ).writeMangaValue(
        mangaId,
        key.substring('webUI_'.length),
        value as String,
      );
      return;
    }
    await client
          .mutate$SetMangaMeta(
            Options$Mutation$SetMangaMeta(
              variables: Variables$Mutation$SetMangaMeta(
                input: Input$SetMangaMetaInput(
                  meta: Input$MangaMetaTypeInput(
                    key: key,
                    mangaId: mangaId,
                    value: value,
                  ),
                ),
              ),
            ),
          )
          .getData((data) {});
    await mirrorMangaMeta(readOfflineDb, mangaId, key, '$value');
  }

  /// Server-side key/value on a chapter; other clients ignore unknown keys.
  Future<void> setChapterMeta({
    required int chapterId,
    required String key,
    required String value,
  }) async => client
      .mutate$SetChapterMeta(
        Options$Mutation$SetChapterMeta(
          variables: Variables$Mutation$SetChapterMeta(
            input: Input$SetChapterMetaInput(
              meta: Input$ChapterMetaTypeInput(
                chapterId: chapterId,
                key: key,
                value: value,
              ),
            ),
          ),
        ),
      )
      .getData<Object>((data) => null);

  Future<void> setCustomCover({
    required int mangaId,
    required String coverUrl,
  }) => patchMangaMeta(
    mangaId: mangaId,
    key: MangaMetaKeys.customCover.key,
    value: coverUrl,
  );

  Future<void> clearCustomCover({required int mangaId}) => deleteMangaMeta(
    mangaId: mangaId,
    key: MangaMetaKeys.customCover.key,
  );

  /// Removes a per-series meta override so the app-wide default applies again.
  Future<void> deleteMangaMeta({
    required int mangaId,
    required String key,
  }) async =>
      client
          .mutate$DeleteMangaMeta(
            Options$Mutation$DeleteMangaMeta(
              variables: Variables$Mutation$DeleteMangaMeta(
                input: Input$DeleteMangaMetaInput(
                  key: key,
                  mangaId: mangaId,
                ),
              ),
            ),
          )
          .getData<Object>((data) => null)
          .then((_) => mirrorMangaMeta(readOfflineDb, mangaId, key));

  Future<void> deleteMangaMetas({
    required Iterable<int> mangaIds,
    required Iterable<String> keys,
  }) async => client
      .mutate$DeleteMangaMetas(
        Options$Mutation$DeleteMangaMetas(
          variables: Variables$Mutation$DeleteMangaMetas(
            input: Input$DeleteMangaMetasInput(
              items: [
                Input$DeleteMangaMetasItemInput(
                  mangaIds: mangaIds.toList(),
                  keys: keys.toList(),
                ),
              ],
            ),
          ),
        ),
      )
      .getData<Object>((data) => null)
      .then((_) async {
        for (final mangaId in mangaIds) {
          for (final key in keys) {
            await mirrorMangaMeta(readOfflineDb, mangaId, key);
          }
        }
      });

  /// Re-scrapes the source; fall back to [getStoredChapterList] if the source is unavailable.
  Future<List<ChapterDto>?> getChapterList(int mangaId) async => client
      .mutate$GetChaptersByMangaId(
        Options$Mutation$GetChaptersByMangaId(
          variables: Variables$Mutation$GetChaptersByMangaId(
            input: Input$FetchChaptersInput(
              mangaId: mangaId,
            ),
          ),
        ),
      )
      .getData((data) => data.fetchChapters?.chapters);

  /// Fetches metadata and chapters; Tachiyomix 1.6+ chapters-only fetches do not populate metadata.
  Future<List<ChapterDto>?> getMangaAndChapterList(int mangaId) async => client
      .mutate$GetMangaAndChaptersByMangaId(
        Options$Mutation$GetMangaAndChaptersByMangaId(
          variables: Variables$Mutation$GetMangaAndChaptersByMangaId(
            input: Input$FetchMangaAndChaptersInput(
              id: mangaId,
              fetchManga: true,
              fetchChapters: true,
            ),
          ),
        ),
      )
      .getData((data) => data.fetchMangaAndChapters?.chapters);

  /// Reads stored server chapters without contacting the source.
  Future<List<ChapterDto>?> getStoredChapterList(int mangaId) async => client
      .query$GetChapterPage(
        Options$Query$GetChapterPage(
          variables: Variables$Query$GetChapterPage(
            condition: Input$ChapterConditionInput(mangaId: mangaId),
            order: [
              Input$ChapterOrderInput(
                by: Enum$ChapterOrderBy.SOURCE_ORDER,
                byType: Enum$SortOrder.ASC,
              ),
            ],
          ),
        ),
      )
      .getData((data) => data.chapters.nodes);

  /// The chapters [ids] as the server stores them now.
  Future<List<ChapterDto>?> getStoredChapters(List<int> ids) async => client
      .query$GetChapterPage(
        Options$Query$GetChapterPage(
          variables: Variables$Query$GetChapterPage(
            filter: Input$ChapterFilterInput(
              id: Input$IntFilterInput($in: ids),
            ),
          ),
        ),
      )
      .getData((data) => data.chapters.nodes);
}

// Keep the repository alive across in-flight progress writes.
@Riverpod(keepAlive: true)
MangaBookRepository mangaBookRepository(Ref ref) => MangaBookRepository(
  ref.watch(graphQlClientProvider),
  readOfflineDb: () => ref.read(offlineReadDatabaseProvider),
  onReadStateConfirmed: (chapters) {
    if (!ref.mounted) return;
    ref.read(confirmedChapterReadUpdatesProvider.notifier).record(chapters);
  },
);
