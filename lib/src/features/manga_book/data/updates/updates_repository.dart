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
import '../../domain/chapter/chapter_model.dart';
import '../../domain/chapter_page/chapter_page_model.dart';
import '../../domain/manga/manga_model.dart';
import '../../domain/update_status/update_status_model.dart';
import '../../domain/updates/updates_filter.dart';
import './graphql/__generated__/query.graphql.dart';

part 'updates_repository.g.dart';

/// Pagination offsets must advance by this size to avoid overlapping pages.
const int updatesPageSize = 50;

/// At most [updatesPageSize] chapters, newest first, with a flag for another page.
typedef UpdatesPage = ({List<ChapterWithMangaDto> nodes, bool hasNextPage});

/// Splits a window fetched as [pageSize] + 1 rows into the page and whether
/// another one follows.
({List<T> nodes, bool hasNextPage}) splitPageWindow<T>(
  List<T> window,
  int pageSize,
) => (
  nodes: window.take(pageSize).toList(),
  hasNextPage: window.length > pageSize,
);

bool _isBeforeLibraryChapter(ChapterWithMangaDto chapter) =>
    (int.tryParse(chapter.fetchedAt) ?? 0) <=
    (int.tryParse(chapter.manga.user.inLibraryAt) ?? 0);

bool _isHiddenScanlatorChapter(ChapterWithMangaDto chapter) =>
    isHiddenByScanlatorFilter(
      meta: [
        for (final m in chapter.manga.meta) (key: m.key, value: m.value),
      ],
      scanlator: chapter.scanlator,
    );

Input$BooleanFilterInput? _equals(bool? value) =>
    value == null ? null : Input$BooleanFilterInput(equalTo: value);

/// Null means the include selection matches no library manga.
Input$ChapterFilterInput? updatesFilterInput(UpdatesFilter filter) {
  if (filter.categoriesInclude.values.isNotEmpty &&
      (filter.mangaIdsInclude?.values ?? const <int>[]).isEmpty) {
    return null;
  }
  final include = filter.mangaIdsInclude?.values;
  final exclude = filter.mangaIdsExclude?.values;
  final includeIds = include != null && include.isNotEmpty ? include : null;
  final excludeIds = exclude != null && exclude.isNotEmpty ? exclude : null;
  return Input$ChapterFilterInput(
    inLibrary: Input$BooleanFilterInput(equalTo: true),
    isDownloaded: _equals(filter.downloaded),
    isRead: filter.unread == null ? null : _equals(!filter.unread!),
    isBookmarked: _equals(filter.bookmarked),
    // Finished chapters count as neither started nor not-started (updatesView.sq).
    and: filter.started == null
        ? null
        : [
            Input$ChapterFilterInput(isRead: _equals(false)),
            Input$ChapterFilterInput(
              lastPageRead: filter.started!
                  ? Input$IntFilterInput(greaterThan: 0)
                  : Input$IntFilterInput(equalTo: 0),
            ),
          ],
    mangaId: includeIds == null && excludeIds == null
        ? null
        : Input$IntFilterInput($in: includeIds, notIn: excludeIds),
  );
}

class UpdatesRepository {
  const UpdatesRepository(this.client, this.subscriptionClient);

  final GraphQLClient client;
  final GraphQLClient subscriptionClient;


  /// Fetch one extra row to detect another page without the server cost of COUNT/pageInfo.
  Future<UpdatesPage?> getRecentChaptersPage({
    int pageNo = 0,
    UpdatesFilter filter = kNoUpdatesFilter,
  }) async {
    final filterInput = updatesFilterInput(filter);
    if (filterInput == null) {
      return (nodes: const <ChapterWithMangaDto>[], hasNextPage: false);
    }
    final page = await _getRecentChaptersWindow(pageNo, filterInput);
    if (page == null) return null;
    final split = splitPageWindow(page.nodes, updatesPageSize);
    return (
      nodes: [
        for (final chapter in split.nodes)
          if (!_isBeforeLibraryChapter(chapter) &&
              !_isHiddenScanlatorChapter(chapter))
            chapter,
      ],
      hasNextPage: split.hasNextPage,
    );
  }

  Future<ChapterPageWithMangaDto?> _getRecentChaptersWindow(
    int pageNo,
    Input$ChapterFilterInput filterInput,
  ) =>
      client
          .query$GetChapterWithMangaPage(
            Options$Query$GetChapterWithMangaPage(
              variables: Variables$Query$GetChapterWithMangaPage(
                filter: filterInput,
                first: updatesPageSize + 1,
                offset: pageNo * updatesPageSize,
                order: [
                  Input$ChapterOrderInput(
                    by: Enum$ChapterOrderBy.FETCHED_AT,
                    byType: Enum$SortOrder.DESC,
                  ),
                  Input$ChapterOrderInput(
                    by: Enum$ChapterOrderBy.SOURCE_ORDER,
                    byType: Enum$SortOrder.DESC,
                  ),
                ],
              ),
            ),
          )
          .getData((data) => data.chapters);

  Future<List<ChapterWithMangaDto>> getChaptersInRange({
    required DateTime start,
    required DateTime end,
  }) async {
    const pageSize = 200;
    final chapters = <ChapterWithMangaDto>[];
    for (var offset = 0; ; offset += pageSize) {
      final page =
          await client
              .query$GetChapterWithMangaPage(
                Options$Query$GetChapterWithMangaPage(
                  variables: Variables$Query$GetChapterWithMangaPage(
                    filter: Input$ChapterFilterInput(
                      inLibrary: Input$BooleanFilterInput(equalTo: true),
                      fetchedAt: Input$LongFilterInput(
                        greaterThanOrEqualTo:
                            '${start.millisecondsSinceEpoch ~/ 1000}',
                        lessThan: '${end.millisecondsSinceEpoch ~/ 1000}',
                      ),
                    ),
                    first: pageSize,
                    offset: offset,
                    order: [
                      Input$ChapterOrderInput(
                        by: Enum$ChapterOrderBy.FETCHED_AT,
                        byType: Enum$SortOrder.DESC,
                      ),
                      Input$ChapterOrderInput(
                        by: Enum$ChapterOrderBy.ID,
                        byType: Enum$SortOrder.DESC,
                      ),
                    ],
                  ),
                ),
              )
              .getData((data) => data.chapters.nodes) ??
          const <ChapterWithMangaDto>[];
      chapters.addAll(page);
      if (page.length < pageSize) return chapters;
    }
  }

  Future<void> fetchUpdates({
    int? categoryId,
  }) async {
    if (categoryId != null) {
      await client.mutate$UpdateCategoryMangas(
        Options$Mutation$UpdateCategoryMangas(
          variables: Variables$Mutation$UpdateCategoryMangas(
            input: Input$UpdateCategoryMangaInput(categories: [categoryId]),
          ),
        ),
      );
    } else {
      await client.mutate$UpdateLibraryMangas(
        Options$Mutation$UpdateLibraryMangas(
          variables: Variables$Mutation$UpdateLibraryMangas(
            input: Input$UpdateLibraryMangaInput(),
          ),
        ),
      );
    }
  }

  Future<void> stopUpdates() => client.mutate$StopCategoryUpdate(
        Options$Mutation$StopCategoryUpdate(
          variables: Variables$Mutation$StopCategoryUpdate(
            input: Input$UpdateStopInput(),
          ),
        ),
      );

  Future<UpdateProgressDto?> updateProgress() async => client
      .query$UpdateProgress(Options$Query$UpdateProgress())
      .getData((data) => data.libraryUpdateStatus.jobsInfo);

  /// Reads current failure status; the deprecated updateStatus job lists can hang.
  Future<List<MangaDto>> failedUpdates() async =>
      (await client
          .query$LibraryUpdateFailures(
            Options$Query$LibraryUpdateFailures(
              variables: Variables$Query$LibraryUpdateFailures(
                withLibraryFields: false,
                withFirstUnread: false,
              ),
            ),
          )
          .getData((data) => [
                for (final update in data.libraryUpdateStatus.mangaUpdates)
                  if (update.status == Enum$MangaJobStatus.FAILED) update.manga,
              ])) ??
      const [];

  Future<int?> failedUpdateCount() async => client
      .query$LibraryUpdateFailureCount(
        Options$Query$LibraryUpdateFailureCount(),
      )
      .getData(
        (data) => data.libraryUpdateStatus.mangaUpdates
            .where((update) => update.status == Enum$MangaJobStatus.FAILED)
            .length,
      );

  /// Epoch-millis (as a string) of the last global library update, or null.
  Future<String?> lastUpdateTimestamp() async => client
      .query$LastUpdateTimestamp(Options$Query$LastUpdateTimestamp())
      .getData((data) => data.lastUpdateTimestamp.timestamp);

  /// Live progress is pushed at most once a second from server memory, without a query.
  Stream<UpdateProgressDto?> updateProgressSubscription() => subscriptionClient
      .subscribe$UpdateProgressChange(
        Options$Subscription$UpdateProgressChange(),
      )
      .getData((data) => data.libraryUpdateStatusChanged.jobsInfo);
}

@riverpod
UpdatesRepository updatesRepository(Ref ref) => UpdatesRepository(
    ref.watch(graphQlClientProvider),
    ref.watch(graphQlSubscriptionClientProvider));

/// One-shot fallback when [updateProgressSocketProvider] has not delivered data.
@riverpod
Future<UpdateProgressDto?> updateProgressSummary(Ref ref) =>
    ref.watch(updatesRepositoryProvider).updateProgress();

@riverpod
Future<String?> libraryLastUpdated(Ref ref) =>
    ref.watch(updatesRepositoryProvider).lastUpdateTimestamp();

/// Share one progress subscription across features to avoid duplicate server subscriptions.
@riverpod
Stream<UpdateProgressDto?> updateProgressSocket(Ref ref) =>
    ref.watch(updatesRepositoryProvider).updateProgressSubscription();

/// Emits running-state changes from the progress socket, ignoring count-only ticks.
@riverpod
AsyncValue<bool?> updateRunningSocket(Ref ref) => ref.watch(
  updateProgressSocketProvider.select(
    (progress) => progress.whenData((value) => value?.isRunning),
  ),
);

@riverpod
Future<List<MangaDto>> failedUpdates(Ref ref) {
  ref.listen(updateRunningSocketProvider, (previous, next) {
    if (previous?.value == true && next.value == false) {
      ref.invalidateSelf();
    }
  });
  return ref.watch(updatesRepositoryProvider).failedUpdates();
}

@riverpod
Future<int> failedUpdateCount(Ref ref) async {
  ref.listen(updateRunningSocketProvider, (previous, next) {
    if (previous?.value == true && next.value == false) {
      ref.invalidateSelf();
    }
  });
  return await ref.watch(updatesRepositoryProvider).failedUpdateCount() ?? 0;
}
