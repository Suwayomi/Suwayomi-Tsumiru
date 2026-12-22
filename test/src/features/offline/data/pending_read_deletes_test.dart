// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/manga_book/data/manga_book/manga_book_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/chapter_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/controller/manga_details_controller.dart';
import 'package:tsumiru/src/features/offline/data/offline_background_downloads.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/offline_download_providers.dart';
import 'package:tsumiru/src/features/offline/data/offline_paths.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/settings/presentation/downloads/data/delete_chapters_settings_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

import '../../../../helpers/fake_page_store.dart';
import '../../../../helpers/offline_test_db.dart';

ChapterDto _ch(
  int id, {
  required int sourceOrder,
  double? number,
  String? scanlator,
  bool isRead = false,
  bool isDownloaded = true,
  bool isBookmarked = false,
}) => Fragment$ChapterDto(
  id: id,
  mangaId: 1,
  name: 'c${number?.toInt() ?? id}',
  chapterNumber: number ?? id.toDouble(),
  sourceOrder: sourceOrder,
  scanlator: scanlator,
  pageCount: 10,
  fetchedAt: '0',
  uploadDate: '0',
  url: '',
  meta: const <Fragment$ChapterDto$meta>[],
  user: Fragment$ChapterDto$user(
    isRead: isRead,
    isBookmarked: isBookmarked,
    isDownloaded: isDownloaded,
    lastPageRead: 0,
    lastReadAt: '0',
  ),
);

class _FixedServerDeleteSettings extends DeleteChaptersSettingsController {
  _FixedServerDeleteSettings(this.settings);
  final DeleteChaptersSettings settings;

  @override
  Future<DeleteChaptersSettings> build() async => settings;
}

class _FakeMangaBookRepository extends MangaBookRepository {
  _FakeMangaBookRepository(this.serverChapters)
    : super(
        GraphQLClient(
          link: Link.function((request, [forward]) => const Stream.empty()),
          cache: GraphQLCache(),
        ),
      );

  final Map<int, ChapterDto> serverChapters;
  final List<int> deletedIds = [];

  @override
  Future<ChapterDto?> getChapter({required int chapterId}) async =>
      serverChapters[chapterId];

  @override
  Future<void> deleteChapters(List<int> chapterIds) async {
    deletedIds.addAll(chapterIds);
  }
}

class _FixedChapterList extends MangaChapterList {
  _FixedChapterList(this.chapters);
  final List<ChapterDto> chapters;

  @override
  Future<List<ChapterDto>?> build({required int mangaId}) async => chapters;
}

void main() {
  testWidgets(
    'finishing a chapter queues the chapter that is due for deletion, not the one just read',
    (tester) async {
      final (captured, container) = await _pumpFinishHarness(tester);

      await noteChapterFinishedInReader(captured, mangaId: 1, chapterId: 3);

      expect(
        container.read(sessionReadChaptersProvider),
        isEmpty,
        reason:
            'noteChapterFinishedInReader no longer records session '
            'protection — the reader widget does that via its open/close hooks',
      );
      final queued = container.read(pendingReadDeletesProvider);
      expect(queued.where((p) => !p.server).map((p) => p.chapterId), [
        2,
      ], reason: 'the device delete stores the resolved 2-slots-back target');
    },
  );

  testWidgets(
    'finishing a chapter with no preferred scanlator counts chapter slots once per duplicate group and queues all copies of the target',
    (tester) async {
      final chapters = [
        _ch(33, number: 3, sourceOrder: 5, scanlator: 'Bravo'),
        _ch(3, number: 3, sourceOrder: 4, scanlator: 'Alpha'),
        _ch(22, number: 2, sourceOrder: 3, scanlator: 'Bravo', isRead: true),
        _ch(2, number: 2, sourceOrder: 2, scanlator: 'Alpha', isRead: true),
        _ch(1, number: 1, sourceOrder: 1, scanlator: 'Alpha', isRead: true),
      ];
      final (captured, container) = await _pumpFinishHarness(
        tester,
        chapters: chapters,
        serverDeleteWhileReading: 2,
      );

      await noteChapterFinishedInReader(captured, mangaId: 1, chapterId: 33);

      final queued = container.read(pendingReadDeletesProvider);
      expect(
        queued.where((p) => !p.server).map((p) => p.chapterId).toSet(),
        {2, 22},
      );
      expect(
        queued.where((p) => p.server).map((p) => p.chapterId).toSet(),
        {2, 22},
      );
    },
  );

  testWidgets(
    'flushing server read-deletes confirms server isRead and skips bookmarks or pending local unread',
    (tester) async {
      final db = testOfflineDatabase();
      addTearDown(db.close);
      await db.upsertChapterMetadata(
        id: 13,
        mangaId: 1,
        name: 'c13',
        chapterIndex: 4,
        isRead: true,
        lastPageRead: 0,
        isBookmarked: false,
        serverIsDownloaded: true,
        pageCount: 10,
        updatedAt: DateTime(2026),
      );
      await db.setChapterReadState(13, false);

      final repo = _FakeMangaBookRepository({
        10: _ch(10, sourceOrder: 1, isRead: false, isDownloaded: true),
        11: _ch(11, sourceOrder: 2, isRead: true, isDownloaded: true),
        12: _ch(
          12,
          sourceOrder: 3,
          isRead: true,
          isDownloaded: true,
          isBookmarked: true,
        ),
        13: _ch(13, sourceOrder: 4, isRead: true, isDownloaded: true),
      });
      final cachedChapters = [
        _ch(10, sourceOrder: 1, isRead: true, isDownloaded: true),
        _ch(11, sourceOrder: 2, isRead: true, isDownloaded: true),
        _ch(12, sourceOrder: 3, isRead: true, isDownloaded: true),
        _ch(13, sourceOrder: 4, isRead: true, isDownloaded: true),
      ];
      final (_, container) = await _pumpFinishHarness(
        tester,
        chapters: cachedChapters,
        offlineDatabase: db,
        serverDeleteWhileReading: 1,
        repository: repo,
      );

      final notifier = container.read(pendingReadDeletesProvider.notifier);
      for (final id in const [10, 11, 12, 13]) {
        notifier.enqueue((
          mangaId: 1,
          chapterId: id,
          server: true,
          sessionEpoch: 0,
        ));
      }

      await flushPendingReadDeletes(container);

      expect(repo.deletedIds, [11]);
    },
  );
}

/// Chapters 1..3 in reading order, delete-while-reading at 2 slots, offline
/// active: finishing chapter 3 resolves a device delete for chapter 2.
Future<(WidgetRef, ProviderContainer)> _pumpFinishHarness(
  WidgetTester tester, {
  List<ChapterDto>? chapters,
  OfflineDatabase? offlineDatabase,
  int serverDeleteWhileReading = 0,
  MangaBookRepository? repository,
}) async {
  SharedPreferences.setMockInitialValues(const {});
  final prefs = await SharedPreferences.getInstance();
  final resolvedChapters =
      chapters ??
      [
        _ch(3, sourceOrder: 3),
        _ch(2, sourceOrder: 2, isRead: true),
        _ch(1, sourceOrder: 1, isRead: true),
      ];

  late WidgetRef captured;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        offlineActiveProvider.overrideWithValue(true),
        if (offlineDatabase != null) ...[
          offlineDatabaseProvider.overrideWithValue(offlineDatabase),
          offlinePathsProvider.overrideWithValue(const OfflinePaths('/tmp/x')),
          offlinePageStoreProvider.overrideWithValue(FakePageStore()),
        ],
        offlineDownloadManagerProvider.overrideWithValue(null),
        offlineDownloadCoordinatorProvider.overrideWithValue(null),
        localDeleteSettingsProvider.overrideWithValue(
          const DeleteChaptersSettings(
            deleteWhileReading: 2,
            deleteManuallyMarkedRead: false,
            deleteWithBookmark: false,
          ),
        ),
        deleteChaptersSettingsControllerProvider.overrideWith(
          () => _FixedServerDeleteSettings(
            DeleteChaptersSettings(
              deleteWhileReading: serverDeleteWhileReading,
              deleteManuallyMarkedRead: false,
              deleteWithBookmark: false,
            ),
          ),
        ),
        mangaChapterListProvider(
          mangaId: 1,
        ).overrideWith(() => _FixedChapterList(resolvedChapters)),
        if (repository != null)
          mangaBookRepositoryProvider.overrideWithValue(repository),
      ],
      child: Consumer(
        builder: (context, ref, _) {
          captured = ref;
          return const SizedBox();
        },
      ),
    ),
  );
  final container = ProviderScope.containerOf(
    tester.element(find.byType(SizedBox)),
  );
  return (captured, container);
}
