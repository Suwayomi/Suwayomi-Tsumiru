// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/library/data/category_repository.dart';
import 'package:tsumiru/src/features/library/data/default_category.dart';
import 'package:tsumiru/src/features/library/data/library_snapshot_store.dart';
import 'package:tsumiru/src/features/library/data/library_snapshot_store_io.dart';
import 'package:tsumiru/src/features/library/domain/category/category_model.dart';
import 'package:tsumiru/src/features/library/domain/category/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/library/presentation/category/controller/edit_category_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/offline/data/offline_cover_warmer.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/offline/data/offline_sync.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';

MangaDto _manga(int id, [String title = 'Series']) => MangaDto(
  id: id,
  title: '$title $id',
  chapters: Fragment$MangaDto$chapters(totalCount: 1),
  genre: const ['Action'],
  initialized: true,
  meta: const [],
  sourceId: '1',
  status: Enum$MangaStatus.ONGOING,
  categories: Fragment$MangaDto$categories(nodes: const []),
  trackRecords: Fragment$MangaDto$trackRecords(nodes: const []),
  updateStrategy: Enum$UpdateStrategy.ALWAYS_UPDATE,
  url: '/manga/$id',
  user: Fragment$MangaDto$user(
    bookmarkCount: 0,
    downloadCount: 0,
    inLibrary: true,
    inLibraryAt: '0',
    unreadCount: 1,
  ),
);

class _Session extends AuthCredentialsStore {
  @override
  Future<AuthCredentialsState> build() async => const AuthCredentialsState();
}

class _Library extends CategoryRepository {
  _Library()
    : super(
        GraphQLClient(
          link: HttpLink('http://localhost:0'),
          cache: GraphQLCache(),
        ),
      );
  int calls = 0;
  Completer<List<MangaDto>?> response = Completer();
  @override
  Future<List<MangaDto>?> getAllLibraryMangas({bool withFirstUnread = true}) {
    calls++;
    return response.future;
  }
}

class _Snapshots implements LibrarySnapshotStore {
  final read$ = Completer<List<MangaDto>?>();
  int reads = 0;
  final writes = <(String, List<MangaDto>)>[];
  @override
  Future<List<MangaDto>?> read(String scope) {
    reads++;
    return read$.future;
  }

  @override
  void scheduleWrite(String scope, List<MangaDto> mangas) =>
      writes.add((scope, mangas));

  final readCategories$ = Completer<List<CategoryDto>?>();
  int categoryReads = 0;
  final categoryWrites = <List<CategoryDto>>[];
  @override
  Future<List<CategoryDto>?> readCategories(String scope) {
    categoryReads++;
    return readCategories$.future;
  }

  @override
  void scheduleCategoriesWrite(String scope, List<CategoryDto> categories) =>
      categoryWrites.add(categories);

  int clears = 0;
  @override
  Future<void> clear() async => clears++;
}

class _Categories extends CategoryRepository {
  _Categories()
    : super(
        GraphQLClient(
          link: HttpLink('http://localhost:0'),
          cache: GraphQLCache(),
        ),
      );
  int calls = 0;
  final response = Completer<List<CategoryDto>?>();
  @override
  Future<List<CategoryDto>?> getCategoryList() {
    calls++;
    return response.future;
  }
}

CategoryDto _category(int id, String name) => CategoryDto(
  defaultCategory: false,
  id: id,
  includeInDownload: Enum$IncludeOrExclude.UNSET,
  includeInUpdate: Enum$IncludeOrExclude.UNSET,
  name: name,
  order: id,
  mangas: Fragment$CategoryDto$mangas(totalCount: 1),
  meta: const [],
);

class _Sync extends Fake implements OfflineSync {
  final synced = <int>[];
  @override
  int get syncGeneration => 0;
  @override
  Future<void> syncManga(
    MangaDto manga, {
    required int fetchedAtGen,
    bool isSettleRetry = false,
  }) async => synced.add(manga.id);
  @override
  Future<void> pruneRemovedLibraryManga(List<MangaDto> serverLibrary) async {}
}

class _Covers extends OfflineCoverWarmer {
  @override
  void build() {}
  @override
  Future<void> warmLibraryCovers(List<MangaDto> mangas) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('snapshot codec', () {
    test('round-trips a library for the same scope', () {
      final raw = encodeLibrarySnapshot('s', [_manga(1), _manga(2)]);
      final decoded = decodeLibrarySnapshot(raw, 's');
      expect(decoded?.map((m) => m.title), ['Series 1', 'Series 2']);
      expect(decoded?.first.genre, ['Action']);
    });

    test('ignores another scope, another version and unreadable content', () {
      final raw = encodeLibrarySnapshot('server-a|alice', [_manga(1)]);
      expect(decodeLibrarySnapshot(raw, 'server-a|bob'), isNull);
      expect(
        decodeLibrarySnapshot(
          raw.replaceFirst('"version":$kLibrarySnapshotVersion', '"version":0'),
          'server-a|alice',
        ),
        isNull,
      );
      expect(decodeLibrarySnapshot('{not json', 's'), isNull);
      expect(decodeLibrarySnapshot('{"version":1,"scope":"s"}', 's'), isNull);
    });
  });

  group('file store', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('snapshot'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('writes the latest scheduled list and reads it back', () async {
      final store = FileLibrarySnapshotStore(
        () async => File('${dir.path}/library_snapshot.json'),
      );
      expect(await store.read('s'), isNull);
      store
        ..scheduleWrite('s', [_manga(1)])
        ..scheduleWrite('s', [_manga(1), _manga(2)])
        ..scheduleWrite('s', [_manga(3)]);
      await store.idle();
      expect((await store.read('s'))?.map((m) => m.id), [3]);
      expect(await store.read('other'), isNull);
      expect(
        File('${dir.path}/library_snapshot.json.tmp').existsSync(),
        isFalse,
      );
    });

    test('skips rewriting an unchanged list', () async {
      final file = File('${dir.path}/library_snapshot.json');
      final store = FileLibrarySnapshotStore(() async => file);
      store.scheduleWrite('s', [_manga(1)]);
      await store.idle();
      final firstWrite = file.lastModifiedSync();
      file.setLastModifiedSync(DateTime(2000));

      store.scheduleWrite('s', [_manga(1)]);
      await store.idle();
      expect(file.lastModifiedSync(), DateTime(2000), reason: 'equal list');
      expect(firstWrite.isAfter(DateTime(2000)), isTrue);

      store.scheduleWrite('s', [_manga(1), _manga(2)]);
      await store.idle();
      expect(file.lastModifiedSync().isAfter(DateTime(2000)), isTrue);
    });

    test('ages the server recomputes on every request do not count', () async {
      final aged = _manga(1).copyWith(age: '99', chaptersAge: '99');
      expect(sameLibrarySnapshot([_manga(1)], [aged]), isTrue);
      expect(
        sameLibrarySnapshot([_manga(1)], [_manga(1, 'Renamed')]),
        isFalse,
      );
      expect(sameLibrarySnapshot([_manga(1)], [_manga(1), _manga(2)]), isFalse);
    });

    test('clear deletes the saved lists', () async {
      final file = File('${dir.path}/library_snapshot.json');
      final store = FileLibrarySnapshotStore(() async => file);
      store
        ..scheduleWrite('s', [_manga(1)])
        ..scheduleCategoriesWrite('s', const []);
      await store.clear();
      expect(file.existsSync(), isFalse);
      expect(await store.read('s'), isNull);
      expect(await store.readCategories('s'), isNull);
    });
  });

  group('library list at cold start', () {
    late ProviderContainer container;
    late _Library library;
    late _Snapshots snapshots;
    late _Sync sync;

    Future<void> setUpContainer({bool offline = false}) async {
      SharedPreferences.setMockInitialValues({
        'serverExternalUrl': 'https://suwayomi.example',
      });
      final prefs = await SharedPreferences.getInstance();
      library = _Library();
      snapshots = _Snapshots();
      sync = _Sync();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authCredentialsStoreProvider.overrideWith(_Session.new),
          categoryRepositoryProvider.overrideWithValue(library),
          offlineReadDatabaseProvider.overrideWithValue(null),
          offlineActiveProvider.overrideWithValue(false),
          offlineSyncProvider.overrideWithValue(sync),
          offlineCoverWarmerProvider.overrideWith(_Covers.new),
          librarySnapshotStoreProvider.overrideWithValue(snapshots),
          viewOfflineNowProvider.overrideWithValue(offline),
        ],
      );
      addTearDown(container.dispose);
      await container.read(authCredentialsStoreProvider.future);
    }

    test(
      'shows the snapshot, then the server list without asking twice',
      () async {
        await setUpContainer();
        final values = <List<int>?>[];
        container.listen(
          libraryMangaListProvider,
          (_, next) => values.add(next.value?.map((m) => m.id).toList()),
        );
        snapshots.read$.complete([_manga(1, 'Old')]);
        expect(
          (await container.read(libraryMangaListProvider.future))?.single.title,
          'Old 1',
        );
        await Future<void>.delayed(Duration.zero);
        expect(container.read(libraryShowsSnapshotProvider), isTrue);
        expect(library.calls, 1, reason: 'the server is asked before the read');
        expect(sync.synced, isEmpty, reason: 'snapshots are never mirrored');

        library.response.complete([_manga(1, 'New'), _manga(2, 'New')]);
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);
        final fresh = await container.read(libraryMangaListProvider.future);
        expect(fresh?.map((m) => m.title), ['New 1', 'New 2']);
        await Future<void>.delayed(Duration.zero);
        expect(container.read(libraryShowsSnapshotProvider), isFalse);
        expect(
          library.calls,
          1,
          reason: 'the rebuild reuses the cold-start fetch',
        );
        // Mirroring may wait for the list to paint, so allow it a moment.
        for (var i = 0; i < 40 && sync.synced.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(sync.synced, [1, 2]);
        expect(snapshots.writes.single.$2.length, 2);
        expect(
          snapshots.writes.single.$1,
          contains('https://suwayomi.example'),
        );
      },
    );

    test('skips the snapshot when the server answers first', () async {
      await setUpContainer();
      container.listen(libraryMangaListProvider, (_, _) {});
      library.response.complete([_manga(5, 'New')]);
      await Future<void>.delayed(Duration.zero);
      snapshots.read$.complete([_manga(1, 'Old')]);
      final list = await container.read(libraryMangaListProvider.future);
      expect(list?.single.title, 'New 5');
      expect(library.calls, 1);
    });

    test('later refreshes never show the snapshot again', () async {
      await setUpContainer();
      container.listen(libraryMangaListProvider, (_, _) {});
      snapshots.read$.complete([_manga(1, 'Old')]);
      library.response.complete([_manga(1, 'New')]);
      await container.read(libraryMangaListProvider.future);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      library.response = Completer()..complete([_manga(2, 'Newer')]);
      container.invalidate(libraryMangaListProvider);
      final list = await container.read(libraryMangaListProvider.future);
      expect(list?.single.title, 'Newer 2');
      expect(snapshots.reads, 1);
    });

    test('offline-first reads do not read the snapshot', () async {
      await setUpContainer(offline: true);
      container.listen(libraryMangaListProvider, (_, _) {});
      library.response.complete([_manga(1, 'Server')]);
      await container.read(libraryMangaListProvider.future);
      expect(snapshots.reads, 0);
    });
  });

  group('startup handoff', () {
    test(
      'hands an offered fetch only to the same source, once, while fresh',
      () async {
        var now = DateTime(2026);
        final handoff = LibraryStartupHandoff(now: () => now);
        final source = Object();
        final future = Future<LibraryFetch>.value((
          list: null,
          fromServer: true,
        ));

        expect(handoff.claimColdStart(), isTrue);
        expect(handoff.claimColdStart(), isFalse);

        handoff.offer(source, future, tag: 3);
        expect(handoff.take(Object()), isNull, reason: 'another client');
        handoff.offer(source, future, tag: 3);
        expect(handoff.take(source)?.tag, 3);
        expect(handoff.take(source), isNull, reason: 'taken once');

        handoff.offer(source, future, tag: 3);
        await Future<void>.delayed(Duration.zero);
        now = now.add(
          LibraryStartupHandoff.maxAge + const Duration(seconds: 1),
        );
        expect(handoff.take(source), isNull, reason: 'answered too long ago');
      },
    );

    test('a slow fetch still running is handed over, however long', () {
      var now = DateTime(2026);
      final handoff = LibraryStartupHandoff(now: () => now);
      final source = Object();
      handoff.offer(source, Completer<LibraryFetch>().future, tag: 1);
      now = now.add(LibraryStartupHandoff.maxAge * 3);
      expect(handoff.take(source)?.tag, 1);
    });
  });

  group('categories at cold start', () {
    test('shows the last categories, then the server ones', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final categories = _Categories();
      final snapshots = _Snapshots();
      final defaultId = Completer<int?>();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authCredentialsStoreProvider.overrideWith(_Session.new),
          categoryRepositoryProvider.overrideWithValue(categories),
          defaultCategoryIdProvider.overrideWith((ref) => defaultId.future),
          offlineReadDatabaseProvider.overrideWithValue(null),
          offlineSyncProvider.overrideWithValue(null),
          librarySnapshotStoreProvider.overrideWithValue(snapshots),
        ],
      );
      addTearDown(container.dispose);
      await container.read(authCredentialsStoreProvider.future);
      container.listen(categoryControllerProvider, (_, _) {});

      snapshots.readCategories$.complete([_category(1, 'Old')]);
      final shown = await container.read(categoryControllerProvider.future);
      expect(shown?.single.name, 'Old', reason: 'no wait on the default id');
      expect(categories.calls, 1);
      expect(snapshots.categoryWrites, isEmpty);

      categories.response.complete([_category(1, 'New'), _category(2, 'Two')]);
      defaultId.complete(0);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      final fresh = await container.read(categoryControllerProvider.future);
      expect(fresh?.map((c) => c.name), ['New', 'Two']);
      expect(categories.calls, 1, reason: 'the rebuild reuses the fetch');
      expect(snapshots.categoryWrites.single, hasLength(2));
      expect(snapshots.categoryReads, 1);
    });
  });
}
