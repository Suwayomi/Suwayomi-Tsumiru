// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:file/memory.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/domain/account_binding.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/offline/data/offline_cover_warmer.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/widgets/cover_cache/cover_cache.dart';

class _SessionStore extends AuthCredentialsStore {
  int epoch = 0;
  AuthCredentialsState credentials = const AuthCredentialsState();
  void adopt(String catalogId) {
    epoch++;
    credentials = AuthCredentialsState(
      accountBinding: AccountBinding(
        address: 'http://server',
        username: catalogId,
        userId: 1,
        catalogId: catalogId,
      ),
      uiAccessToken: 'token-for-test',
    );
    state = AsyncData(credentials);
  }

  @override
  int get sessionEpoch => epoch;
  @override
  Future<AuthCredentialsState> build() async => credentials;
}

class _UiLogin extends AuthTypeKey {
  @override
  AuthType? build() => AuthType.uiLogin;
}

class _LateDownloadCache extends _RecordingCacheManager {
  final entered = Completer<void>();
  final release = Completer<void>();
  final lookups = <String>[];
  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) {
    lookups.add(key);
    return super.getFileFromCache(key, ignoreMemCache: ignoreMemCache);
  }

  @override
  Future<FileInfo> downloadFile(
    String url, {
    String? key,
    Map<String, String>? authHeaders,
    bool force = false,
  }) async {
    if (!entered.isCompleted) {
      entered.complete();
      await release.future;
    }
    final result = await super.downloadFile(
      url,
      key: key,
      authHeaders: authHeaders,
      force: force,
    );
    cachedKeys.add(key ?? url);
    return result;
  }
}

/// Records cache traffic; [cachedKeys] entries answer getFileFromCache.
class _RecordingCacheManager extends Fake implements CacheManager {
  final cachedKeys = <String>{};
  final downloads =
      <({String url, String key, Map<String, String>? headers})>[];

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async {
    if (!cachedKeys.contains(key)) return null;
    final file = MemoryFileSystem().file('cover')..writeAsBytesSync([1]);
    return FileInfo(file, FileSource.Cache, DateTime(2100), key);
  }

  @override
  Future<FileInfo> downloadFile(
    String url, {
    String? key,
    Map<String, String>? authHeaders,
    bool force = false,
  }) async {
    downloads.add((url: url, key: key ?? url, headers: authHeaders));
    final file = MemoryFileSystem().file('cover')..writeAsBytesSync([1]);
    return FileInfo(file, FileSource.Online, DateTime(2100), url);
  }
}

MangaDto _manga(int id, {String? thumbnailUrl}) => MangaDto(
  id: id,
  title: 'Manga $id',
  thumbnailUrl: thumbnailUrl,
  chapters: Fragment$MangaDto$chapters(totalCount: 1),
  genre: const [],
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
    unreadCount: 0,
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('late account A cover is never reused for account B', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final auth = _SessionStore();
    final cache = _LateDownloadCache();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authCredentialsStoreProvider.overrideWith(() => auth),
        authTypeKeyProvider.overrideWith(_UiLogin.new),
        coverCacheManagerProvider.overrideWithValue(cache),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authCredentialsStoreProvider.future);
    auth.adopt('account-a');
    final warmer = container.read(offlineCoverWarmerProvider.notifier);
    final manga = [_manga(1, thumbnailUrl: '/manga/1/thumbnail')];
    final first = warmer.warmLibraryCovers(manga);
    await cache.entered.future;
    auth.adopt('account-b');
    cache.release.complete();
    await first;
    await warmer.warmLibraryCovers(manga);
    expect(cache.downloads, hasLength(2));
    expect(cache.downloads[0].key, isNot(cache.downloads[1].key));
    expect(cache.lookups[0], cache.downloads[0].key);
    expect(cache.lookups[1], cache.downloads[1].key);
    expect(
      cache.downloads.every((entry) => entry.url.startsWith('http')),
      isTrue,
    );
    auth.adopt('account-a');
    await warmer.warmLibraryCovers(manga);
    expect(cache.downloads, hasLength(2));
    expect(
      cache.lookups,
      hasLength(2),
      reason: "account A's cover is known cached under its own key",
    );
  });

  group('covers known cached are not looked up again', () {
    late SharedPreferences prefs;
    late _CountingCache cache;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      cache = _CountingCache();
    });

    // A new container is a new process: nothing remembered in memory.
    Future<OfflineCoverWarmer> launch() async {
      final auth = _SessionStore();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authCredentialsStoreProvider.overrideWith(() => auth),
          authTypeKeyProvider.overrideWith(_UiLogin.new),
          coverCacheManagerProvider.overrideWithValue(cache),
        ],
      );
      addTearDown(container.dispose);
      await container.read(authCredentialsStoreProvider.future);
      auth.adopt('account-a');
      return container.read(offlineCoverWarmerProvider.notifier);
    }

    final library = [
      for (var id = 1; id <= 3; id++)
        _manga(id, thumbnailUrl: '/manga/$id/thumbnail'),
    ];

    test('on a reload in the same process', () async {
      final warmer = await launch();
      await warmer.warmLibraryCovers(library);
      expect(cache.lookups, hasLength(3));
      expect(cache.downloads, hasLength(3));

      await warmer.warmLibraryCovers(library);
      expect(cache.lookups, hasLength(3));
      expect(cache.downloads, hasLength(3));
    });

    test('after a restart with the same library', () async {
      await (await launch()).warmLibraryCovers(library);
      cache.lookups.clear();

      await (await launch()).warmLibraryCovers(library);
      expect(cache.lookups, isEmpty);
    });

    test('but every cover is checked for a changed library', () async {
      await (await launch()).warmLibraryCovers(library);
      cache.lookups.clear();

      await (await launch()).warmLibraryCovers([
        ...library,
        _manga(4, thumbnailUrl: '/manga/4/thumbnail'),
      ]);
      expect(cache.lookups, hasLength(4));
    });

    test('a week later', () async {
      await (await launch()).warmLibraryCovers(library);
      final stored = prefs.getString('offline_cover_warm_signature')!;
      final weekAgo = DateTime.now()
          .subtract(const Duration(days: 8))
          .millisecondsSinceEpoch;
      await prefs.setString(
        'offline_cover_warm_signature',
        '${stored.substring(0, stored.lastIndexOf(':'))}:$weekAgo',
      );
      cache.lookups.clear();

      await (await launch()).warmLibraryCovers(library);
      expect(cache.lookups, hasLength(3));
    });

    test('once the cover cache was emptied', () async {
      final warmer = await launch();
      await warmer.warmLibraryCovers(library);
      warmer.forgetWarmedCovers();
      cache.lookups.clear();

      await warmer.warmLibraryCovers(library);
      expect(cache.lookups, hasLength(3));
      cache.lookups.clear();
      warmer.forgetWarmedCovers();
      await (await launch()).warmLibraryCovers(library);
      expect(cache.lookups, hasLength(3));
    });

    test(
      'except a cover that could not be fetched, retried until it is',
      () async {
        cache.failing.add(2);
        await (await launch()).warmLibraryCovers(library);
        expect(cache.downloads, hasLength(2));
        cache.lookups.clear();

        await (await launch()).warmLibraryCovers(library);
        expect(cache.lookups, hasLength(1));
        expect(cache.lookups.single, contains('/manga/2/'));

        cache.failing.clear();
        await (await launch()).warmLibraryCovers(library);
        expect(cache.downloads, hasLength(3));
        cache.lookups.clear();

        await (await launch()).warmLibraryCovers(library);
        expect(cache.lookups, isEmpty);
      },
    );

    test('a retry does not postpone the weekly full check', () async {
      cache.failing.add(2);
      await (await launch()).warmLibraryCovers(library);
      final firstCheck = prefs.getString('offline_cover_warm_signature');

      await (await launch()).warmLibraryCovers(library);
      expect(prefs.getString('offline_cover_warm_signature'), firstCheck);
    });
  });
}

class _CountingCache extends _RecordingCacheManager {
  final lookups = <String>[];

  /// Series whose cover download fails.
  final failing = <int>{};

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) {
    lookups.add(key);
    return super.getFileFromCache(key, ignoreMemCache: ignoreMemCache);
  }

  @override
  Future<FileInfo> downloadFile(
    String url, {
    String? key,
    Map<String, String>? authHeaders,
    bool force = false,
  }) async {
    if (failing.any((id) => url.contains('/manga/$id/'))) {
      throw const HttpExceptionWithStatus(500, 'down');
    }
    final result = await super.downloadFile(
      url,
      key: key,
      authHeaders: authHeaders,
      force: force,
    );
    cachedKeys.add(key ?? url);
    return result;
  }
}
