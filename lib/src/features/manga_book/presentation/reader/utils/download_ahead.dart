import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../../utils/webui_meta/webui_settings.dart';
import '../../../../account/data/account_permission.dart';
import '../../../../offline/data/server_reachability.dart';
import '../../../data/downloads/downloads_repository.dart';
import '../../../data/manga_book/manga_book_repository.dart';
import '../../../domain/chapter/chapter_model.dart';
import '../../../domain/chapter/graphql/__generated__/fragment.graphql.dart';
import '../../downloads/controller/downloads_controller.dart';
import '../../manga_details/controller/manga_details_controller.dart';

/// The next [limit] chapters, once a quarter of [chapter] is read.
///
/// Only the unread ones, unless [chapter] was read before: someone reading a
/// series again needs the chapters that follow, not the first unread one.
List<ChapterDto> _chaptersAhead({
  required ChapterDto chapter,
  required List<ChapterDto> chapters,
  required ChapterDto? nextChapter,
  required int pageIndex,
  required int limit,
}) {
  if (limit == 0 ||
      nextChapter == null ||
      chapter.pageCount <= 0 ||
      (pageIndex + 1) / chapter.pageCount <= 0.25) {
    return [];
  }
  final index = chapters.indexWhere((item) => item.id == chapter.id);
  final nextIndex = chapters.indexWhere((item) => item.id == nextChapter.id);
  if (index < 0 || nextIndex < 0 || (nextIndex - index).abs() != 1) return [];
  final step = nextIndex - index;
  return [
        for (var i = nextIndex; i >= 0 && i < chapters.length; i += step)
          chapters[i],
      ]
      .where((item) => chapter.user.isRead || !item.user.isRead)
      .take(limit)
      .toList();
}

List<int> chapterIdsForDownloadAhead({
  required ChapterDto chapter,
  required List<ChapterDto> chapters,
  required ChapterDto? nextChapter,
  required int pageIndex,
  required int limit,
  required Set<int> queued,
}) {
  if (!chapter.user.isDownloaded ||
      !(nextChapter?.user.isDownloaded ?? false)) {
    return [];
  }
  final selected = {
    for (final item in _chaptersAhead(
      chapter: chapter,
      chapters: chapters,
      nextChapter: nextChapter,
      pageIndex: pageIndex,
      limit: limit,
    ))
      item.id,
  };
  return chapters
      .where(
        (item) =>
            selected.contains(item.id) &&
            !item.user.isDownloaded &&
            !queued.contains(item.id),
      )
      .map((item) => item.id)
      .toList();
}

/// Asks the server for the chapters ahead of the one being read.
///
/// The chapter list says what was downloaded when the series was opened. What
/// the server downloaded since still looks missing there, so the server is
/// asked what it has first, and only the rest is requested. Turning a page asks
/// nothing again until another chapter is read or a chapter leaves the queue.
@visibleForTesting
class DownloadAheadRequests {
  int? _chapterId;
  bool _running = false;

  /// The chapters not known to be downloaded that were checked already.
  final _checked = <int>{};

  Future<void> request({
    required ChapterDto chapter,
    required List<ChapterDto> chapters,
    required ChapterDto? nextChapter,
    required int pageIndex,
    required int limit,
    required Set<int> queued,
    required Future<List<ChapterDto>?> Function(List<int> ids) fetchStored,
    required Future<void> Function(List<int> ids) enqueue,
  }) async {
    final ahead = _chaptersAhead(
      chapter: chapter,
      chapters: chapters,
      nextChapter: nextChapter,
      pageIndex: pageIndex,
      limit: limit,
    );
    // The next page picks up what a check still running leaves.
    if (ahead.isEmpty || _running) return;
    if (_chapterId != chapter.id) {
      _chapterId = chapter.id;
      _checked.clear();
    }
    final window = {
      for (final item in [chapter, ?nextChapter, ...ahead]) item.id: item,
    };
    final unknown = {
      for (final item in window.values)
        if (!item.user.isDownloaded &&
            !queued.contains(item.id) &&
            !_checked.contains(item.id))
          item.id,
    };
    if (unknown.isEmpty) return;
    _checked.addAll(unknown);
    _running = true;
    try {
      final stored = {
        for (final item in [
          ...?await fetchStored([...window.keys]),
        ])
          item.id: item.user.isDownloaded,
      };
      ChapterDto refreshed(ChapterDto item) => item.copyWith(
        user: item.user.copyWith(
          isDownloaded: stored[item.id] ?? item.user.isDownloaded,
        ),
      );
      final ids = chapterIdsForDownloadAhead(
        chapter: refreshed(chapter),
        chapters: [for (final item in chapters) refreshed(item)],
        nextChapter: nextChapter == null ? null : refreshed(nextChapter),
        pageIndex: pageIndex,
        limit: limit,
        queued: queued,
      );
      if (ids.isNotEmpty) await enqueue(ids);
    } on AccountPermissionDenied {
      // Another page would be refused too.
      rethrow;
    } catch (_) {
      // The next page tries again.
      _checked.removeAll(unknown);
      rethrow;
    } finally {
      _running = false;
    }
  }
}

final _downloadAheadRequestsProvider = Provider<DownloadAheadRequests>((ref) {
  // Another server or account has its own downloads.
  ref.watch(mangaBookRepositoryProvider);
  return DownloadAheadRequests();
});

/// [pageCount] is what the reader loaded: the list has none for a chapter that
/// was neither opened nor downloaded before the series was opened.
Future<void> downloadAhead(
  WidgetRef ref,
  int mangaId,
  int chapterId,
  int pageIndex, {
  required int pageCount,
  String? readerScanlatorGroup,
}) async {
  if (ref.read(viewOfflineNowProvider) || ref.read(serverUnreachableProvider)) {
    return;
  }
  final limit = ref.read(downloadAheadLimitProvider);
  if (limit == 0) return;
  final chapters = ref
      .read(
        mangaChapterListWithFilterProvider(
          mangaId: mangaId,
          keepChapterId: chapterId,
          readerScanlatorGroup: readerScanlatorGroup,
        ),
      )
      .value;
  if (chapters == null) return;
  final chapter = chapters
      .where((chapter) => chapter.id == chapterId)
      .firstOrNull;
  if (chapter == null) return;
  final queue = ref.read(downloadsMapProvider);
  if (!ref.read(downloadStatusProvider).hasValue) return;
  final books = ref.read(mangaBookRepositoryProvider);
  final downloads = ref.read(downloadsRepositoryProvider);
  await ref
      .read(_downloadAheadRequestsProvider)
      .request(
        chapter: pageCount > 0
            ? chapter.copyWith(pageCount: pageCount)
            : chapter,
        chapters: chapters,
        nextChapter: ref
            .read(
              getNextAndPreviousChaptersProvider(
                mangaId: mangaId,
                chapterId: chapterId,
                readerScanlatorGroup: readerScanlatorGroup,
              ),
            )
            ?.first,
        pageIndex: pageIndex,
        limit: limit,
        queued: queue.keys.toSet(),
        fetchStored: books.getStoredChapters,
        enqueue: downloads.addChaptersBatchToDownloadQueue,
      );
}

void watchDownloadAhead(WidgetRef ref) {
  if (ref.watch(downloadAheadLimitProvider) != 0) {
    ref.watch(downloadsMapProvider);
  }
}
