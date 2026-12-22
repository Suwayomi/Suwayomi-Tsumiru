import 'dart:async';
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file/file.dart';
import 'package:file/memory.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/domain/account_binding.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter_page/chapter_page_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/widgets/chrome/reader_page_actions_sheet.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/credential_popup/credentials_popup.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/texture_limit.dart';
import 'package:tsumiru/src/widgets/cover_cache/cover_cache.dart';
import 'package:tsumiru/src/widgets/server_image.dart';

class _Session extends AuthCredentialsStore {
  int epoch = 0;
  @override
  int get sessionEpoch => epoch;
  @override
  Future<AuthCredentialsState> build() async => const AuthCredentialsState();
  void adopt(String id, String token) {
    if (state.value?.accountBinding?.catalogId != id) epoch++;
    state = AsyncData(
      AuthCredentialsState(
        sessionEpoch: epoch,
        uiAccessToken: token,
        accountBinding: AccountBinding(
          address: 'http://server',
          username: id,
          catalogId: id,
        ),
      ),
    );
  }
}

class _UiLogin extends AuthTypeKey {
  @override
  AuthType? build() => AuthType.uiLogin;
}

class _Basic extends Credentials {
  @override
  Future<String?> build() async => null;
}

class _Cache extends Fake implements CacheManager {
  bool online = true;
  final entries = <String, File>{};
  final reads = <String>[];
  final files = MemoryFileSystem();
  @override
  Future<File> getSingleFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) async {
    final cacheKey = key ?? url;
    reads.add(cacheKey);
    if (entries[cacheKey] case final File cached) return cached;
    if (!online) throw StateError('Offline cache miss');
    return entries[cacheKey] = files.file('/page.png')..writeAsBytesSync([1]);
  }

  final stream = StreamController<FileResponse>.broadcast();
  Stream<FileResponse> Function(String url)? onFileStream;

  @override
  Future<void> removeFile(String key) async {
    entries.remove(key);
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) => onFileStream?.call(url) ?? stream.stream;
}

/// What a paged prefetch does: fetch the page through its account-keyed
/// server image request.
Future<File> _prefetch(CacheManager cache, WidgetRef ref, String url) {
  final request = serverImageRequest(ref, url);
  return cache.getSingleFile(
    request.fetchUrl,
    key: request.cacheKey,
    headers: request.headers,
  );
}

void main() {
  testWidgets(
    'page images are never shared between accounts',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final auth = _Session();
      final cache = _Cache();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authCredentialsStoreProvider.overrideWith(() => auth),
          authTypeKeyProvider.overrideWith(_UiLogin.new),
          credentialsProvider.overrideWith(_Basic.new),
        ],
      );
      addTearDown(container.dispose);
      await container.read(authCredentialsStoreProvider.future);
      auth.adopt('account-a', 'token-a');
      late WidgetRef readerRef;
      const page = '/api/v1/manga/1/chapter/0/page/0';
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Consumer(
              builder: (context, ref, _) {
                readerRef = ref;
                return Scaffold(
                  body: TextButton(
                    onPressed: () => showReaderPageActionsSheet(
                      context: context,
                      ref: ref,
                      cacheManager: cache,
                      chapterPages: ChapterPagesDto(
                        chapter: ChapterPagesChapterDto(id: 1, pageCount: 1),
                        pages: const [page],
                      ),
                      pageIndex: 0,
                    ),
                    child: const Text('Actions'),
                  ),
                );
              },
            ),
          ),
        ),
      );
      final prefetched = await _prefetch(cache, readerRef, page);
      final keyA = cache.reads.single;
      final requestA = serverImageRequest(readerRef, page);
      expect(requestA.cacheKey, keyA);
      cache.online = false;
      expect(
        await cache.getSingleFile(requestA.fetchUrl, key: requestA.cacheKey),
        same(prefetched),
      );
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.tap(find.text('Actions'));
      await tester.pumpAndSettle();
      debugDefaultTargetPlatformOverride = null;
      await tester.tap(find.byKey(const ValueKey('reader-page-action-share')));
      await tester.pumpAndSettle();
      expect(cache.reads.last, keyA);
      expect(cache.entries.length, 1);
      cache.entries[requestA.fetchUrl.split('?').first] = prefetched;
      auth.adopt('account-b', 'token-b');
      await expectLater(_prefetch(cache, readerRef, page), throwsStateError);
      expect(cache.reads.last, isNot(keyA));
      expect(cache.reads.last, isNot(requestA.fetchUrl));
      auth.adopt('account-a', 'token-a-new');
      expect(await _prefetch(cache, readerRef, page), same(prefetched));
      await tester.pumpWidget(const SizedBox.shrink());

      // The widget's raw request and the prefetch share stable account keys.
      {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final auth = _Session();
        final cache = _Cache();
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            authCredentialsStoreProvider.overrideWith(() => auth),
            authTypeKeyProvider.overrideWith(_UiLogin.new),
            credentialsProvider.overrideWith(_Basic.new),
            coverCacheManagerProvider.overrideWithValue(cache),
          ],
        );
        addTearDown(container.dispose);
        addTearDown(cache.stream.close);
        await container.read(authCredentialsStoreProvider.future);
        auth.adopt('account-a', 'token-a');
        late String requestKey;
        late String requestUrl;
        late CachedNetworkImageProvider prefetch;
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              home: Consumer(
                builder: (context, ref, _) {
                  ref.watch(authCredentialsStoreProvider);
                  final request = serverImageRequest(ref, '/manga/1/thumbnail');
                  requestKey = request.cacheKey;
                  requestUrl = request.fetchUrl;
                  prefetch =
                      serverPageImageProvider(ref, '/manga/1/thumbnail')
                          as CachedNetworkImageProvider;
                  return const ServerImage(imageUrl: '/manga/1/thumbnail');
                },
              ),
            ),
          ),
        );
        final first = requestKey;
        expect(
          tester
              .widget<CachedNetworkImage>(find.byType(CachedNetworkImage))
              .cacheKey,
          first,
        );
        expect(prefetch.cacheKey, first);
        expect(prefetch.url, requestUrl);
        expect(Uri.parse(requestUrl).scheme, 'http');
        expect(requestUrl, isNot(contains('tsumiru-image:')));
        auth.adopt('account-a', 'token-rotated');
        await tester.pump();
        expect(requestKey, first);
        auth.adopt('account-b', 'token-b');
        await tester.pump();
        expect(requestKey, isNot(first));
        expect(
          tester
              .widget<CachedNetworkImage>(find.byType(CachedNetworkImage))
              .cacheKey,
          requestKey,
        );
        expect(prefetch.cacheKey, requestKey);
        auth.adopt('account-a', 'token-return');
        await tester.pump();
        expect(requestKey, first);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    },
  );

  testWidgets(
    'fixed-size thumbnails decode at drawn size without stretching contain or downscaling reader pages',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final auth = _Session();
      final cache = _Cache();
      final widePng = Uint8List.fromList(
        img.encodePng(img.Image(width: 400, height: 200)),
      );
      final wideFile = cache.files.file('/wide.png')..writeAsBytesSync(widePng);
      final pending = StreamController<FileResponse>.broadcast();
      var stripFetches = 0;
      cache.onFileStream = (url) {
        if (url.endsWith('/pending')) return pending.stream;
        if (url.endsWith('/page/1')) stripFetches++;
        return Stream.value(
          FileInfo(wideFile, FileSource.Online, DateTime(2099), url),
        );
      };
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authCredentialsStoreProvider.overrideWith(() => auth),
          authTypeKeyProvider.overrideWith(_UiLogin.new),
          credentialsProvider.overrideWith(_Basic.new),
          coverCacheManagerProvider.overrideWithValue(cache),
          serverPageCacheManagerProvider.overrideWithValue(cache),
        ],
      );
      addTearDown(() {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
      });
      addTearDown(container.dispose);
      addTearDown(cache.stream.close);
      addTearDown(pending.close);
      await container.read(authCredentialsStoreProvider.future);
      auth.adopt('account-a', 'token-a');
      await tester.runAsync(() => deviceTextureLimit);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(1280, 800),
                devicePixelRatio: 2.0,
              ),
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    const Row(
                      children: [
                        ServerImage(
                          key: ValueKey('pending-thumb'),
                          imageUrl: '/manga/1/thumbnail/pending',
                          size: Size(48, 68),
                        ),
                      ],
                    ),
                    ServerImage(
                      key: const ValueKey('cover-thumb'),
                      imageUrl: '/manga/1/thumbnail',
                      size: const Size(48, 68),
                      progressIndicatorBuilder: (_, _, _) =>
                          const SizedBox.shrink(),
                    ),
                    ServerImage(
                      key: const ValueKey('contain-badge'),
                      imageUrl: '/manga/1/thumbnail',
                      size: const Size.square(32),
                      fit: BoxFit.contain,
                      progressIndicatorBuilder: (_, _, _) =>
                          const SizedBox.shrink(),
                    ),
                    ServerImage(
                      key: const ValueKey('reader-page'),
                      imageUrl: '/api/v1/manga/1/chapter/0/page/0',
                      size: const Size(400, 600),
                      imageBuilder: (_, p) => Image(image: p),
                    ),
                    ServerImage(
                      key: const ValueKey('strip-page'),
                      imageUrl: '/api/v1/manga/1/chapter/0/page/1',
                      memCacheWidth: 200,
                      imageBuilder: (_, p) => Image(image: p),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(
        tester.getSize(find.byKey(const ValueKey('pending-thumb'))),
        const Size(48, 68),
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('reader-page'))),
        const Size(400, 600),
      );

      RawImage? rawOf(String key) {
        final found = find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(RawImage),
        );
        if (found.evaluate().isEmpty) return null;
        return tester.widget<RawImage>(found.last);
      }

      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        if (rawOf('cover-thumb')?.image != null &&
            rawOf('contain-badge')?.image != null &&
            rawOf('reader-page')?.image != null &&
            rawOf('strip-page')?.image != null) {
          break;
        }
      }

      final coverImg = rawOf('cover-thumb')!.image!;
      expect(coverImg.height, 136);
      expect(coverImg.width, 272);

      final containImg = rawOf('contain-badge')!.image!;
      expect(containImg.width, 64);
      expect(containImg.height, 32);

      final readerImg = rawOf('reader-page')!.image!;
      expect(readerImg.width, 400);
      expect(readerImg.height, 200);

      final stripImg = rawOf('strip-page')!.image!;
      expect(stripImg.width, 200);
      expect(stripImg.height, 100);
      expect(stripFetches, 1);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'failed covers recover on rebuild, reader pages wait for reload and keep showing during revalidation',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final auth = _Session();
      final cache = _Cache();
      final okPng = Uint8List.fromList(
        img.encodePng(img.Image(width: 100, height: 150)),
      );
      final okFile = cache.files.file('/ok.png')..writeAsBytesSync(okPng);
      final readerStream = StreamController<FileResponse>.broadcast();
      var shouldFail = true;
      var readerFetches = 0;
      cache.onFileStream = (url) {
        if (url.contains('/chapter/')) {
          readerFetches++;
          return shouldFail
              ? Stream<FileResponse>.error(StateError('network down'))
              : readerStream.stream;
        }
        return shouldFail
            ? Stream<FileResponse>.error(StateError('network down'))
            : Stream.value(
                FileInfo(okFile, FileSource.Online, DateTime(2099), url),
              );
      };
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authCredentialsStoreProvider.overrideWith(() => auth),
          authTypeKeyProvider.overrideWith(_UiLogin.new),
          credentialsProvider.overrideWith(_Basic.new),
          coverCacheManagerProvider.overrideWithValue(cache),
          serverPageCacheManagerProvider.overrideWithValue(cache),
        ],
      );
      addTearDown(() {
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
      });
      addTearDown(container.dispose);
      addTearDown(cache.stream.close);
      addTearDown(readerStream.close);
      await container.read(authCredentialsStoreProvider.future);
      auth.adopt('account-a', 'token-a');
      await tester.runAsync(() => deviceTextureLimit);

      Widget buildTree({
        String readerUrl = '/api/v1/manga/2/chapter/0/page/0',
      }) => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Column(
              children: [
                Row(
                  children: [
                    ServerImage(
                      key: const ValueKey('failed-thumb'),
                      imageUrl: '/manga/2/thumbnail',
                      size: const Size(48, 68),
                      progressIndicatorBuilder: (_, _, _) =>
                          const SizedBox.shrink(),
                    ),
                  ],
                ),
                Expanded(
                  child: ServerImage(
                    key: const ValueKey('reader'),
                    imageUrl: readerUrl,
                    showReloadButton: true,
                    progressIndicatorBuilder: (_, _, _) =>
                        const SizedBox(key: ValueKey('reader-spinner')),
                    imageBuilder: (_, p) =>
                        Image(key: const ValueKey('reader-drawn'), image: p),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.pumpWidget(buildTree());
      await tester.pump();
      await tester.pump();

      expect(
        tester.getSize(find.byKey(const ValueKey('failed-thumb'))),
        const Size(48, 68),
      );
      final reloadButton = find.byType(TextButton);
      expect(reloadButton, findsOneWidget);
      final readerBeforeRebuild = readerFetches;

      // Server recovers; rebuilding recovers the cover while the reader waits for Reload.
      shouldFail = false;
      await tester.pumpWidget(buildTree());
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        final thumbRaw = find.descendant(
          of: find.byKey(const ValueKey('failed-thumb')),
          matching: find.byType(RawImage),
        );
        if (thumbRaw.evaluate().isNotEmpty &&
            tester.widget<RawImage>(thumbRaw.last).image != null) {
          break;
        }
      }
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('failed-thumb')),
          matching: find.byType(RawImage),
        ),
        findsOneWidget,
      );
      expect(readerFetches, readerBeforeRebuild);

      // Tapping Reload fetches the reader page; stale-while-revalidate progress keeps it visible.
      await tester.tap(reloadButton);
      await tester.pump();
      await tester.pump();
      expect(readerFetches, readerBeforeRebuild + 1);

      readerStream.add(
        FileInfo(okFile, FileSource.Cache, DateTime(2099), 'page'),
      );
      for (var i = 0; i < 40; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
        if (find.byKey(const ValueKey('reader-drawn')).evaluate().isNotEmpty) {
          break;
        }
      }
      expect(find.byKey(const ValueKey('reader-drawn')), findsOneWidget);

      readerStream.add(DownloadProgress('page', 100, 50));
      await tester.pump();
      expect(find.byKey(const ValueKey('reader-drawn')), findsOneWidget);
      expect(find.byKey(const ValueKey('reader-spinner')), findsNothing);

      // Turning to a new page after a failure shows loading, never the old Reload button.
      shouldFail = true;
      await tester.pumpWidget(
        buildTree(readerUrl: '/api/v1/manga/2/chapter/0/page/1'),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(TextButton), findsOneWidget);

      shouldFail = false;
      await tester.pumpWidget(
        buildTree(readerUrl: '/api/v1/manga/2/chapter/0/page/2'),
      );
      await tester.pump();
      expect(find.byType(TextButton), findsNothing);
      expect(find.byKey(const ValueKey('reader-spinner')), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
