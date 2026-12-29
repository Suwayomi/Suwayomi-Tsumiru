// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/manga_book/data/manga_book/manga_book_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/controller/manga_details_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/manga_details_screen.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/offline_paths.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';

import '../../../../../helpers/offline_test_db.dart';

/// The series as the library lists it, without its first unread chapter.
Fragment$MangaDto _listed() => Fragment$MangaDto(
  id: 1,
  title: 'Series',
  chapters: Fragment$MangaDto$chapters(totalCount: 4),
  genre: const [],
  initialized: true,
  meta: const [],
  sourceId: '1',
  status: Enum$MangaStatus.ONGOING,
  categories: Fragment$MangaDto$categories(nodes: const []),
  trackRecords: Fragment$MangaDto$trackRecords(nodes: const []),
  updateStrategy: Enum$UpdateStrategy.ALWAYS_UPDATE,
  url: '/manga/1',
  user: Fragment$MangaDto$user(
    bookmarkCount: 0,
    downloadCount: 1,
    inLibrary: true,
    inLibraryAt: '0',
    unreadCount: 2,
  ),
);

/// The series as its own page gets it.
Fragment$MangaDto _answered({int unread = 2}) {
  final listed = _listed();
  return listed.copyWith(
    user: listed.user.copyWith(
      unreadCount: unread,
      firstUnreadChapter: Fragment$MangaDto$user$firstUnreadChapter(id: 7),
    ),
  );
}

class _Repository extends Fake implements MangaBookRepository {
  final answer = Completer<MangaDto?>();

  @override
  Future<MangaDto?> getManga({required int mangaId}) => answer.future;
}

class _Session extends AuthCredentialsStore {
  @override
  Future<AuthCredentialsState> build() async => const AuthCredentialsState();
}

void main() {
  test('the first unread chapter the library leaves out is not a change', () {
    bool refreshes(MangaDto? fresh, {MangaDto? listed, int? categoryId}) =>
        shouldRefreshLibraryOnMangaExit(
          categoryId: categoryId,
          listed: listed,
          fresh: fresh,
        );

    expect(refreshes(_answered(), listed: _listed(), categoryId: 1), isFalse);
    expect(
      refreshes(_answered(unread: 1), listed: _listed(), categoryId: 1),
      isTrue,
    );
  });

  test('visits from Updates are compared, Browse entries skipped', () {
    bool refreshes(MangaDto? listed, MangaDto? fresh) =>
        shouldRefreshLibraryOnMangaExit(
          categoryId: null,
          listed: listed,
          fresh: fresh,
        );
    final browsed = _listed().copyWith(
      user: _listed().user.copyWith(inLibrary: false),
    );

    expect(refreshes(null, browsed), isFalse);
    expect(refreshes(null, null), isFalse);
    expect(refreshes(_listed(), _answered()), isFalse);
    expect(refreshes(_listed(), _answered(unread: 3)), isTrue);
    expect(refreshes(null, _answered()), isTrue);
  });

  group('leaving the page before the server answers', () {
    late OfflineDatabase db;
    late _Repository repository;
    late ProviderContainer container;
    late int libraryFetches;
    late Completer<void> libraryGate;

    Future<void> open({required bool deviceCopy}) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      db = testOfflineDatabase();
      addTearDown(db.close);
      if (deviceCopy) {
        await db.upsertMangaMetadata(
          id: 1,
          title: 'Series',
          updatedAt: DateTime(2026),
        );
        await db.upsertChapterMetadata(
          id: 99,
          mangaId: 1,
          name: 'Ch99',
          chapterIndex: 5,
          isRead: false,
          lastPageRead: 0,
          isBookmarked: false,
          pageCount: 1,
          serverIsDownloaded: true,
          updatedAt: DateTime(2026),
        );
        await db.setChapterDeviceState(
          99,
          OfflineDeviceState.downloaded,
          bytes: 1,
        );
      }
      repository = _Repository();
      libraryFetches = 0;
      libraryGate = Completer()..complete();
      container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          offlineDatabaseProvider.overrideWithValue(db),
          offlinePathsProvider.overrideWithValue(
            const OfflinePaths('/offline'),
          ),
          offlineEnabledProvider.overrideWithValue(true),
          offlineActiveProvider.overrideWithValue(true),
          offlineSyncProvider.overrideWithValue(null),
          authCredentialsStoreProvider.overrideWith(_Session.new),
          mangaBookRepositoryProvider.overrideWith((ref) => repository),
          libraryMangaListProvider.overrideWith((ref) async {
            libraryFetches++;
            await libraryGate.future;
            return [_listed()];
          }),
        ],
      );
      addTearDown(container.dispose);
      final library = container.listen(libraryMangaListProvider, (_, _) {});
      addTearDown(library.close);
      await container.read(libraryMangaListProvider.future);
    }

    /// Opens the page, leaves it, and returns the check still waiting.
    Future<void> leave({
      required bool deviceCopy,
      bool chaptersChanged = false,
    }) async {
      final provider = mangaWithIdProvider(mangaId: 1);
      final page = container.listen(provider, (_, _) {});
      if (deviceCopy) {
        expect((await container.read(provider.future))?.title, 'Series');
      }
      final check = refreshLibraryAfterMangaExit(
        container,
        mangaId: 1,
        categoryId: 1,
        chaptersChanged: chaptersChanged,
      );
      page.close();
      await pumpEventQueue();
      if (!chaptersChanged) {
        expect(libraryFetches, 1, reason: 'nothing is known yet');
      }
      return check;
    }

    for (final deviceCopy in [true, false]) {
      final shown = deviceCopy ? 'a device copy shown' : 'nothing shown';

      test('$shown: an unchanged series keeps the library', () async {
        await open(deviceCopy: deviceCopy);
        final check = leave(deviceCopy: deviceCopy);
        await pumpEventQueue();
        repository.answer.complete(_answered());
        await check;
        await pumpEventQueue();
        expect(libraryFetches, 1);
      });

      test('$shown: a changed series refetches the library', () async {
        await open(deviceCopy: deviceCopy);
        final check = leave(deviceCopy: deviceCopy);
        await pumpEventQueue();
        repository.answer.complete(_answered(unread: 1));
        await check;
        await pumpEventQueue();
        expect(libraryFetches, 2);
      });
    }

    test('a failed request refetches the library', () async {
      await open(deviceCopy: true);
      final check = leave(deviceCopy: true);
      await pumpEventQueue();
      repository.answer.completeError(const SocketException('gone'));
      await check;
      await pumpEventQueue();
      expect(libraryFetches, 2);
    });

    test('a library already loading is not fetched again', () async {
      await open(deviceCopy: true);
      final check = leave(deviceCopy: true);
      await pumpEventQueue();
      libraryGate = Completer();
      container.invalidate(libraryMangaListProvider);
      await pumpEventQueue();
      expect(libraryFetches, 2);
      repository.answer.complete(_answered(unread: 1));
      await check;
      libraryGate.complete();
      await pumpEventQueue();
      expect(libraryFetches, 2);
    });

    test('a changed chapter refetches the library without waiting', () async {
      await open(deviceCopy: false);
      // The series request never answers.
      await leave(deviceCopy: false, chaptersChanged: true);
      await pumpEventQueue();
      expect(libraryFetches, 2);
    });

    test('a changed chapter replaces a refetch already running', () async {
      await open(deviceCopy: true);
      libraryGate = Completer();
      container.invalidate(libraryMangaListProvider);
      await pumpEventQueue();
      expect(libraryFetches, 2);
      await leave(deviceCopy: true, chaptersChanged: true);
      libraryGate.complete();
      await pumpEventQueue();
      expect(libraryFetches, 3);
    });
  });
}
