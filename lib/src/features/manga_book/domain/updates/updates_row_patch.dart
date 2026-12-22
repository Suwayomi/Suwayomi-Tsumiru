// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:math';

import 'package:flutter/foundation.dart'; // debugPrint

import '../chapter/chapter_model.dart';
import '../chapter/graphql/__generated__/fragment.graphql.dart';
import 'updates_filter.dart';

/// Limit concurrency so returning from the reader cannot send a page of 50 requests at once.
const int kUpdatesRefreshBatchSize = 8;

/// Fetches at most [batchSize] chapters concurrently; individual failures are dropped.
Future<List<ChapterDto>> fetchChaptersInBatches({
  required List<int> ids,
  required Future<ChapterDto?> Function(int id) fetch,
  int batchSize = kUpdatesRefreshBatchSize,
}) async {
  final fetched = <ChapterDto>[];
  for (var start = 0; start < ids.length; start += batchSize) {
    final batch = ids.sublist(start, min(start + batchSize, ids.length));
    final results = await Future.wait([
      for (final id in batch)
        fetch(id).then<ChapterDto?>(
          (c) => c,
          onError: (Object e, StackTrace _) {
            debugPrint('Chapter fetch failed for chapter $id: $e');
            return null;
          },
        ),
    ]);
    fetched.addAll(results.nonNulls);
  }
  return fetched;
}

/// Unfetched rows stay unchanged; lagging refetches must not turn read rows unread.
/// [freshWins] applies the refetched read state verbatim after an explicit action.
List<ChapterWithMangaDto> patchRowsForManga({
  required List<ChapterWithMangaDto> rows,
  required int mangaId,
  required List<ChapterDto> chapters,
  bool freshWins = false,
}) {
  final fresh = {
    for (final chapter in chapters)
      if (chapter.mangaId == mangaId) chapter.id: chapter,
  };
  final patched = <ChapterWithMangaDto>[];
  for (final row in rows) {
    final chapter = row.mangaId == mangaId ? fresh[row.id] : null;
    patched.add(
      chapter == null
          ? row
          : row.copyWith(
              user: row.user.copyWith(
                isRead: freshWins
                    ? chapter.user.isRead
                    : chapter.user.isRead || row.user.isRead,
                isBookmarked: chapter.user.isBookmarked,
                isDownloaded: chapter.user.isDownloaded,
                lastPageRead: chapter.user.lastPageRead,
              ),
            ),
    );
  }
  return patched;
}

bool matchesUpdatesFilterRow(ChapterWithMangaDto row, UpdatesFilter filter) {
  if (filter.downloaded != null &&
      row.user.isDownloaded != filter.downloaded) {
    return false;
  }
  if (filter.unread != null && row.user.isRead == filter.unread) {
    return false;
  }
  if (filter.bookmarked != null &&
      row.user.isBookmarked != filter.bookmarked) {
    return false;
  }
  if (filter.started != null) {
    if (row.user.isRead) return false;
    final isStarted = row.user.lastPageRead > 0;
    if (isStarted != filter.started) return false;
  }
  return true;
}

int updatesFilterOffsetDelta(
  List<List<ChapterWithMangaDto>> before,
  List<List<ChapterWithMangaDto>> after,
  UpdatesFilter filter,
) {
  if (filter.downloaded == null &&
      filter.unread == null &&
      filter.bookmarked == null &&
      filter.started == null) {
    return 0;
  }
  final beforeMatches = <int, bool>{
    for (final page in before)
      for (final row in page) row.id: matchesUpdatesFilterRow(row, filter),
  };
  var delta = 0;
  for (final page in after) {
    for (final row in page) {
      final prev = beforeMatches[row.id];
      if (prev == null) continue;
      final next = matchesUpdatesFilterRow(row, filter);
      if (prev != next) delta += next ? 1 : -1;
    }
  }
  return delta;
}

({List<List<ChapterWithMangaDto>> pages, bool changed})
patchPagesForReadUpdate({
  required List<List<ChapterWithMangaDto>> pages,
  required Map<int, ({bool isRead, int lastPageRead})> chapters,
}) {
  if (chapters.isEmpty) return (pages: pages, changed: false);
  var changed = false;
  final nextPages = <List<ChapterWithMangaDto>>[
    for (final page in pages)
      [
        for (final row in page)
          if (chapters[row.id] case final update?
              when row.user.isRead != update.isRead ||
                  row.user.lastPageRead != update.lastPageRead)
            () {
              changed = true;
              return row.copyWith(
                user: row.user.copyWith(
                  isRead: update.isRead,
                  lastPageRead: update.lastPageRead,
                ),
              );
            }()
          else
            row,
      ],
  ];
  return (pages: changed ? nextPages : pages, changed: changed);
}
