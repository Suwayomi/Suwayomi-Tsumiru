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
import '../../../../utils/network/retry_on_socket_change.dart';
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

/// Filtered Updates page with the next raw server offset to resume from.
typedef VisibleUpdatesPage = ({
  List<ChapterWithMangaDto> nodes,
  bool hasNextPage,
  int nextOffset,
});

/// Batch size when fast-forwarding past hidden pre-library or filtered chapters.
const int _updatesFastForwardBatch = 500;
const int _updatesMaxFastForwardBatches = 20;

/// Splits a window fetched as [pageSize] + 1 rows into the page and whether
/// another one follows.
({List<T> nodes, bool hasNextPage}) splitPageWindow<T>(
  List<T> window,
  int pageSize,
) => (
  nodes: window.take(pageSize).toList(),
  hasNextPage: window.length > pageSize,
);

bool _isVisibleUpdateChapter(ChapterWithMangaDto chapter) => isVisibleInUpdates(
  fetchedAt: chapter.fetchedAt,
  inLibraryAt: chapter.manga.user.inLibraryAt,
  meta: [for (final m in chapter.manga.meta) (key: m.key, value: m.value)],
  scanlator: chapter.scanlator,
);

/// Scans raw server windows until at least one visible chapter is found or the feed ends.
Future<VisibleUpdatesPage?> collectVisibleUpdatesPage({
  required int startOffset,
  required Future<List<ChapterWithMangaDto>?> Function(int offset, int first)
  fetchWindow,
  int pageSize = updatesPageSize,
  int fastForwardBatch = _updatesFastForwardBatch,
  int maxFastForwardBatches = _updatesMaxFastForwardBatches,
}) async {
  var currentOffset = startOffset;
  var batchSize = pageSize;
  for (var step = 0; step <= maxFastForwardBatches; step++) {
    final window = await fetchWindow(currentOffset, batchSize + 1);
    if (window == null) return null;
    final split = splitPageWindow(window, batchSize);
    final visible = <ChapterWithMangaDto>[];
    var consumed = 0;
    for (final chapter in split.nodes) {
      consumed++;
      if (_isVisibleUpdateChapter(chapter)) {
        visible.add(chapter);
        if (visible.length >= pageSize) break;
      }
    }
    final hasMore = consumed < split.nodes.length || split.hasNextPage;
    currentOffset += consumed;
    if (visible.isNotEmpty || !hasMore) {
      return (nodes: visible, hasNextPage: hasMore, nextOffset: currentOffset);
    }
    batchSize = fastForwardBatch;
  }
  return (
    nodes: const <ChapterWithMangaDto>[],
    hasNextPage: false,
    nextOffset: currentOffset,
  );
}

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
  const UpdatesRepository(this.client, this._subscriptionClient);

  final GraphQLClient client;

  /// Read when subscribing: the socket client follows the active address, this repository does not.
  final GraphQLClient Function() _subscriptionClient;
  GraphQLClient get subscriptionClient => _subscriptionClient();


  /// Fetch one extra row to detect another page without the server cost of COUNT/pageInfo.
  /// Unfiltered by visibility so offline catchup does not stop early on short pages.
  Future<UpdatesPage?> getRecentChaptersPage({
    int pageNo = 0,
    UpdatesFilter filter = kNoUpdatesFilter,
  }) async {
    final filterInput = updatesFilterInput(filter);
    if (filterInput == null) {
      return (nodes: const <ChapterWithMangaDto>[], hasNextPage: false);
    }
    final page = await _getRecentChaptersWindow(
      offset: pageNo * updatesPageSize,
      first: updatesPageSize + 1,
      filterInput: filterInput,
    );
    return page == null ? null : splitPageWindow(page.nodes, updatesPageSize);
  }

  Future<VisibleUpdatesPage?> getVisibleUpdatesPage({
    int offset = 0,
    UpdatesFilter filter = kNoUpdatesFilter,
  }) async {
    final filterInput = updatesFilterInput(filter);
    if (filterInput == null) {
      return (
        nodes: const <ChapterWithMangaDto>[],
        hasNextPage: false,
        nextOffset: offset,
      );
    }
    return collectVisibleUpdatesPage(
      startOffset: offset,
      fetchWindow: (windowOffset, first) async {
        final page = await _getRecentChaptersWindow(
          offset: windowOffset,
          first: first,
          filterInput: filterInput,
        );
        return page?.nodes;
      },
    );
  }

  Future<ChapterPageWithMangaDto?> _getRecentChaptersWindow({
    required int offset,
    required int first,
    required Input$ChapterFilterInput filterInput,
  }) =>
      client
          .query$GetChapterWithMangaPage(
            Options$Query$GetChapterWithMangaPage(
              variables: Variables$Query$GetChapterWithMangaPage(
                filter: filterInput,
                first: first,
                offset: offset,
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
    // Not watched: the socket client is rebuilt on every LAN/external switch,
    // which would send every query of this repository again.
    () => ref.container.read(graphQlSubscriptionClientProvider));

/// One-shot fallback when [updateProgressSocketProvider] has not delivered data.
@riverpod
Future<UpdateProgressDto?> updateProgressSummary(Ref ref) =>
    retryOnSocketChange(
        ref, ref.watch(updatesRepositoryProvider).updateProgress);

@riverpod
Future<String?> libraryLastUpdated(Ref ref) =>
    retryOnSocketChange(
        ref, ref.watch(updatesRepositoryProvider).lastUpdateTimestamp);

/// Share one progress subscription across features to avoid duplicate server subscriptions.
@riverpod
Stream<UpdateProgressDto?> updateProgressSocket(Ref ref) {
  // Subscribes again on the socket of a new address.
  ref.watch(graphQlSubscriptionClientProvider);
  return ref.watch(updatesRepositoryProvider).updateProgressSubscription();
}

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
  return retryOnSocketChange(
      ref, ref.watch(updatesRepositoryProvider).failedUpdates);
}

@riverpod
Future<int> failedUpdateCount(Ref ref) async {
  ref.listen(updateRunningSocketProvider, (previous, next) {
    if (previous?.value == true && next.value == false) {
      ref.invalidateSelf();
    }
  });
  final count = await retryOnSocketChange(
      ref, ref.watch(updatesRepositoryProvider).failedUpdateCount);
  return count ?? 0;
}
