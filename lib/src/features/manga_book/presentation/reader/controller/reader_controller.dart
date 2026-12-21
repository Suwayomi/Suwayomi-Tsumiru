// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../offline/data/background/background_download_controller_shim.dart';
import '../../../../offline/data/offline_download_providers.dart';
import '../../../../offline/data/offline_read_fallback.dart';
import '../../../../offline/data/offline_repository.dart';
import '../../../../offline/data/offline_types.dart';
import '../../../../offline/data/server_reachability.dart';
import '../../../../settings/presentation/koreader_sync/data/graphql/__generated__/koreader_sync.graphql.dart';
import '../../../../settings/presentation/koreader_sync/data/koreader_sync_repository.dart';
import '../../../data/manga_book/manga_book_repository.dart';
import '../../../domain/chapter/chapter_model.dart';
import '../../../domain/chapter_page/chapter_page_model.dart';
import '../utils/reader_progress_queue.dart';

part 'reader_controller.g.dart';

@riverpod
class Chapter extends _$Chapter {
  // Reject a superseded fetch so it cannot overwrite a newer refresh.
  int _buildId = 0;

  @override
  FutureOr<ChapterDto?> build({required int chapterId}) async {
    final buildId = ++_buildId;
    final db = ref.watch(offlineReadDatabaseProvider);
    // Watch before await so endpoint/header changes rebuild with the new repository.
    final repository = ref.watch(mangaBookRepositoryProvider);
    // Downloaded chapters must open from the catalog when the server is unreachable.
    return chapterMetaWithOfflineFallback(
      fetch: () => repository.getChapter(chapterId: chapterId),
      // Only read the native-only DB when offline is available (never on web).
      db: db,
      offlineEnabled: ref.watch(offlineActiveProvider),
      offlineFirst:
          ref.watch(viewOfflineNowProvider) ||
          ref.watch(serverUnreachableProvider),
      chapterId: chapterId,
      // Complete device copies open immediately from the catalog, then refresh in background.
      deviceCopyOnDisk: db == null
          ? null
          : () async =>
                await offlineMediaAvailable(ref.read) &&
                await chapterCompleteOnDevice(db, chapterId),
      onServerAnswer: (chapter) {
        if (!ref.mounted || buildId != _buildId) return;
        state = AsyncData(chapter);
      },
    );
  }
}

@riverpod
Future<ChapterPagesDto?> chapterPages(Ref ref, {required int chapterId}) async {
  // Complete on-device downloads use file:// pages; otherwise fall back to the server.
  final offlineDb = ref.watch(offlineReadDatabaseProvider);
  if (offlineDb != null && await offlineMediaAvailable(ref.read)) {
    var local = await ref
        .watch(offlineRepositoryProvider)
        .localChapterPages(chapterId);
    // Otherwise this streams from the server on every read, and fails
    // entirely offline.
    if (local == null &&
        (await offlineDb.chapterById(chapterId))?.deviceState ==
            OfflineDeviceState.downloaded) {
      final startDownloads = ref.read(downloadStarterProvider);
      local = await ref
          .read(backgroundDownloadControllerProvider)
          .withOwnership(
            () => repairDownloadedChapterPages(
              db: offlineDb,
              store: ref.watch(offlinePageStoreProvider),
              paths: ref.watch(offlinePathsProvider),
              chapterId: chapterId,
              onRequeued: () => unawaited(startDownloads()),
            ),
          );
    }
    if (local != null && local.isNotEmpty) {
      return ChapterPagesDto(
        chapter: ChapterPagesChapterDto(id: chapterId, pageCount: local.length),
        pages: [for (final path in local) Uri.file(path).toString()],
      );
    }
  }
  return ref
      .watch(mangaBookRepositoryProvider)
      .getChapterPages(chapterId: chapterId);
}

@riverpod
Future<Mutation$PullKoSyncProgress$pullKoSyncProgress?> localKoSyncProgress(
  Ref ref, {
  required int chapterId,
}) async {
  if (ref.watch(viewOfflineNowProvider) ||
      ref.watch(serverUnreachableProvider)) {
    return null;
  }
  final db = ref.watch(offlineReadDatabaseProvider);
  if (db == null || !await chapterCompleteOnDevice(db, chapterId)) return null;
  try {
    final status = await ref.watch(koSyncStatusProvider.future);
    if (!status.isLoggedIn || !ref.mounted) return null;
    final queue = ref
        .read(readerProgressQueuesProvider)
        .putIfAbsent(chapterId, ReaderProgressQueue.new);
    final repository = ref.read(koreaderSyncRepositoryProvider);
    return await queue.pull(
      () async {
        final result = await repository.pullProgress(chapterId);
        if (!ref.mounted) return null;
        final updated = result?.chapter;
        if (result?.syncConflict == null && updated != null) {
          await db.setChapterProgress(
            chapterId,
            lastPageRead: updated.user.lastPageRead,
            isRead: updated.user.isRead,
          );
          await db.clearProgressDirtyIfUnchanged(
            chapterId,
            lastPageRead: updated.user.lastPageRead,
          );
          await db.clearReadStateDirtyIfUnchanged(
            chapterId,
            isRead: updated.user.isRead,
          );
        }
        return result;
      },
      replacesProgress: (result) =>
          result?.chapter != null || result?.syncConflict != null,
    );
  } catch (_) {
    return null;
  }
}
