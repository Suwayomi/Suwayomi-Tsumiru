// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// Mount tests: pump each migration screen and assert it builds without throwing.
// These exist because a mount-time crash (containerOf called inside a useEffect)
// shipped past a full suite of fake-based unit tests that never mounted a screen.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/misc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/about/presentation/about/controllers/about_controller.dart';
import 'package:tsumiru/src/features/account/domain/account_binding.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/browse_center/data/source_repository/source_repository.dart';
import 'package:tsumiru/src/features/browse_center/domain/manga_page/manga_page.dart';
import 'package:tsumiru/src/features/browse_center/domain/source/source_model.dart';
import 'package:tsumiru/src/features/browse_center/presentation/source/controller/source_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/manga_book/data/manga_book/manga_book_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/chapter_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/migration/data/migration_repository.dart';
import 'package:tsumiru/src/features/migration/domain/migration_models.dart';
import 'package:tsumiru/src/features/migration/presentation/screens/migration_bulk_run_screen.dart';
import 'package:tsumiru/src/features/migration/presentation/screens/migration_global_search_screen.dart';
import 'package:tsumiru/src/features/migration/presentation/screens/migration_single_search_body.dart';
import 'package:tsumiru/src/features/offline/data/background/catchup_work_spec.dart';
import 'package:tsumiru/src/features/offline/data/offline_server_identity_repository.dart';
import 'package:tsumiru/src/features/onboarding/data/onboarding_complete.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/routes/router_config.dart';

import '../manga_book/reader/reader_test_fixtures.dart';

class _DeadSourceChapters extends MangaBookRepository {
  _DeadSourceChapters(super.client, {required this.storedFails});
  final bool storedFails;
  final storedCalls = <int>[];
  @override
  Future<List<ChapterDto>?> getChapterList(int mangaId) async {
    throw StateError('Missing source 2528986671771677900');
  }

  @override
  Future<List<ChapterDto>?> getStoredChapterList(int mangaId) async {
    storedCalls.add(mangaId);
    if (storedFails && mangaId == 1) {
      throw StateError('Stored chapters unavailable');
    }
    return [testChapter()];
  }
}

class _MigrationSession extends AuthCredentialsStore {
  @override
  Future<AuthCredentialsState> build() async => const AuthCredentialsState(
    accountBinding: AccountBinding(
      address: 'http://server',
      username: 'a',
      userId: 1,
      catalogId: 'a',
    ),
  );
}

class _HangingSource extends Fake implements SourceRepository {
  final pending = Completer<MangaPage?>();
  int calls = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #fetchSourceManga) {
      calls++;
      return pending.future;
    }
    return super.noSuchMethod(invocation);
  }
}

class _MismatchedChapters extends MangaBookRepository {
  _MismatchedChapters(super.client);
  @override
  Future<List<ChapterDto>?> getChapterList(int mangaId) async {
    if (mangaId == 2) {
      return [
        testChapter(id: 21, name: 'Chapter 1'),
        testChapter(
          id: 22,
          name: 'Chapter 2',
        ).copyWith(chapterNumber: 2.0),
        testChapter(
          id: 23,
          name: 'Chapter 3',
        ).copyWith(chapterNumber: 3.0),
      ];
    }
    throw StateError('Missing source $mangaId');
  }

  @override
  Future<List<ChapterDto>?> getStoredChapterList(int mangaId) async {
    if (mangaId == 1) {
      final read = testChapter(id: 50, name: 'Chapter 5');
      return [
        read.copyWith(
          chapterNumber: 5.0,
          user: read.user.copyWith(isRead: true),
        ),
      ];
    }
    return [testChapter()];
  }
}

class _MatchingMigration extends Fake implements MigrationRepository {
  final removed = <int>[];

  @override
  Future<MigrationCopyResult> copyMangaData(
    int fromMangaId,
    int toMangaId,
    MigrationOption options, [
    BuildContext? context,
    bool Function()? isCancelled,
  ]) async => const MigrationCopyResult(
    success: true,
    sourceInLibrary: true,
    migratedChapters: 1,
    copiedSourceRecordIds: [700],
  );

  @override
  Future<({bool success, List<String> warnings})> removeSourceManga(
    int fromMangaId, {
    List<int> copiedSourceRecordIds = const [],
  }) async {
    removed.add(fromMangaId);
    return (success: true, warnings: const <String>[]);
  }

  @override
  Future<List<MangaDto>?> searchMangaInSource(
    String sourceId,
    String query, [
    BuildContext? context,
  ]) async {
    return [
      Fragment$MangaDto(
        id: 2,
        title: 'Test Manga',
        chapters: Fragment$MangaDto$chapters(totalCount: 0),
        genre: const [],
        initialized: true,
        meta: const [],
        sourceId: sourceId,
        status: Enum$MangaStatus.ONGOING,
        categories: Fragment$MangaDto$categories(nodes: const []),
        trackRecords: Fragment$MangaDto$trackRecords(nodes: const []),
        updateStrategy: Enum$UpdateStrategy.ALWAYS_UPDATE,
        url: '/manga/2',
        user: Fragment$MangaDto$user(
          bookmarkCount: 0,
          downloadCount: 0,
          inLibrary: false,
          inLibraryAt: '0',
          unreadCount: 0,
        ),
      ),
    ];
  }
}

final _source = SourceDto.fromJson({
  'displayName': 'Hanging source',
  'iconUrl': '',
  'id': 'target',
  'isConfigurable': false,
  'contentWarning': 'SAFE',
  'lang': 'en',
  'name': 'Hanging source',
  'supportsLatest': true,
  '__typename': 'SourceType',
  'meta': [],
  'extension': {
    'pkgName': 'pkg',
    'repo': 'repo',
    'isObsolete': false,
    '__typename': 'ExtensionType',
  },
});

Future<ProviderContainer> _runContainer({
  _HangingSource? source,
  MigrationRepository? migration,
  Completer<List<SourceDto>?>? sourceList,
  MangaBookRepository Function(GraphQLClient)? chapters,
  List<Override> overrides = const [],
}) async {
  SharedPreferences.setMockInitialValues({
    CatchupStateStore.identityAuthorizedKey: true,
    DBKeys.serverRequestTimeout.name: 1000,
  });
  final prefs = await SharedPreferences.getInstance();
  final client = GraphQLClient(
    link: HttpLink('http://localhost:0'),
    cache: GraphQLCache(),
  );
  final container = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      graphQlClientProvider.overrideWithValue(client),
      authCredentialsStoreProvider.overrideWith(_MigrationSession.new),
      authTypeKeyProvider.overrideWithValue(AuthType.uiLogin),
      mangaBookRepositoryProvider.overrideWith(
        (ref) =>
            chapters?.call(client) ??
            _DeadSourceChapters(client, storedFails: false),
      ),
      libraryMangaListProvider.overrideWith((ref) async => [testManga()]),
      if (sourceList == null)
        searchableSourcesProvider.overrideWithValue(AsyncValue.data([_source])),
      if (sourceList != null)
        sourceListProvider.overrideWith((ref) => sourceList.future),
      if (source != null)
        sourceRepositoryProvider.overrideWith((ref) => source),
      if (migration != null)
        migrationRepositoryProvider.overrideWith((ref) => migration),
      ...overrides,
    ],
  );
  await container.read(authCredentialsStoreProvider.future);
  return container;
}

Widget _app(ProviderContainer container, Widget screen) =>
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: screen,
      ),
    );

void main() {

  testWidgets('migration waits for the server identity before reading chapters, then retries', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(600, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues({
      CatchupStateStore.identityAuthorizedKey: true,
    });
    final prefs = await SharedPreferences.getInstance();
    final client = GraphQLClient(
      link: HttpLink('http://localhost:0'),
      cache: GraphQLCache(),
    );
    final chapters = _DeadSourceChapters(client, storedFails: false);
    final firstResolution = Completer<String>();
    final retryResolution = Completer<String>();
    var attempts = 0;
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        graphQlClientProvider.overrideWithValue(client),
        authCredentialsStoreProvider.overrideWith(_MigrationSession.new),
        authTypeKeyProvider.overrideWithValue(AuthType.none),
        serverInstanceIdProvider.overrideWith((ref) {
          attempts++;
          return attempts == 1
              ? firstResolution.future
              : retryResolution.future;
        }),
        mangaBookRepositoryProvider.overrideWith((ref) => chapters),
        libraryMangaListProvider.overrideWith((ref) async => [testManga()]),
        searchableSourcesProvider.overrideWithValue(
          const AsyncValue.data(<SourceDto>[]),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authCredentialsStoreProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MigrationBulkRunScreen(
            data: MigrationBulkRunData(
              mangaIds: [1],
              targetSourceIds: [],
              options: MigrationOption(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(MigrationBulkRunScreen)),
    )!;
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text(l10n.migrationIdentityUnavailable), findsNothing);
    expect(chapters.storedCalls, isEmpty);

    firstResolution.completeError(StateError('Identity unavailable'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(l10n.migrationIdentityUnavailable), findsOneWidget);
    expect(find.text(l10n.retry), findsOneWidget);
    expect(chapters.storedCalls, isEmpty);

    await tester.tap(find.text(l10n.retry));
    await tester.pump();
    expect(attempts, 2);
    retryResolution.complete('server-id');
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(l10n.migrationIdentityUnavailable), findsNothing);
    expect(chapters.storedCalls, [1]);
    expect(find.text(l10n.migrationListNoMatch), findsOneWidget);

    container.invalidate(libraryMangaListProvider);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(chapters.storedCalls, [1]);
    expect(find.text(l10n.migrationListNoMatch), findsOneWidget);
  });

  testWidgets('a target with missing read chapters offers Migrate with a warning', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final migration = _MatchingMigration();
    final container = await _runContainer(
      migration: migration,
      chapters: _MismatchedChapters.new,
    );
    addTearDown(container.dispose);
    int? previewedId;
    await tester.pumpWidget(
      _app(
        container,
        Scaffold(
          body: MigrationBulkRunBody(
            data: const MigrationBulkRunData(
              mangaIds: [1],
              targetSourceIds: ['target'],
              options: MigrationOption(),
            ),
            onBack: () {},
            onFinished: (_) {},
            onPreviewManga: (target) => previewedId = target.mangaId,
            windowed: true,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(MigrationBulkRunBody)),
    )!;
    expect(
      find.text('Hanging source · ${l10n.migrationLatestChapter('3')}'),
      findsOneWidget,
    );
    expect(
      find.text(l10n.migrationBlockedUnmatched(1, 'Hanging source')),
      findsOneWidget,
    );
    expect(
      find.widgetWithText(TextButton, l10n.migrationMigrateNow),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, l10n.migrationMigrateNow),
          )
          .onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, l10n.migrationCopyNow),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(
      find.widgetWithText(TextButton, l10n.migrationMigrateNow),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining(l10n.migrationUnmatchedWarning(1)),
      findsOneWidget,
    );
    final cancelLabel = MaterialLocalizations.of(
      tester.element(find.byType(MigrationBulkRunBody)),
    ).cancelButtonLabel;
    await tester.tap(find.widgetWithText(TextButton, cancelLabel));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(l10n.migrationUnmatchedWarning(1)),
      findsNothing,
    );
    expect(find.text(l10n.migrationFailedSnack(1)), findsNothing);
    await tester.tap(find.widgetWithText(TextButton, l10n.migrationViewDetails));
    await tester.pump();
    expect(previewedId, 2);
    expect(tester.takeException(), isNull);
    await tester.tap(
      find.widgetWithText(TextButton, l10n.migrationMigrateNow),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, l10n.migrationActionMigrate),
      ),
    );
    await tester.pumpAndSettle();
    expect(migration.removed, [1]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('single-series desktop Step 2 offers unmatched migrate with a warning', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final targetManga = testManga().copyWith(
      id: 2,
      title: 'Target Series',
      sourceId: _source.id,
    );
    final source = _StaticSearchSource(
      MangaPage(mangas: [targetManga], hasNextPage: false),
    );
    final container = await _runContainer(
      source: source,
      migration: _MatchingMigration(),
      chapters: _MismatchedChapters.new,
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      _app(
        container,
        Scaffold(
          body: MigrationSingleSearchBody(
            data: const MigrationBulkRunData(
              mangaIds: [1],
              targetSourceIds: ['target'],
              options: MigrationOption(),
            ),
            sourceManga: testManga(),
            onBack: () {},
            onFinished: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(MigrationSingleSearchBody)),
    )!;
    expect(find.text('Target Series'), findsWidgets);
    expect(find.text(l10n.migrationLatestChapter('3')), findsOneWidget);
    expect(
      find.text(l10n.migrationBlockedUnmatched(1, 'Hanging source')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, l10n.migrationActionMigrate),
          )
          .onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, l10n.migrationActionCopy),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(
      find.widgetWithText(FilledButton, l10n.migrationActionMigrate),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining(l10n.migrationUnmatchedWarning(1)),
      findsOneWidget,
    );
    final cancelLabel = MaterialLocalizations.of(
      tester.element(find.byType(MigrationSingleSearchBody)),
    ).cancelButtonLabel;
    await tester.tap(find.widgetWithText(TextButton, cancelLabel));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(l10n.migrationUnmatchedWarning(1)),
      findsNothing,
    );
    expect(find.text(l10n.migrationFailedSnack(1)), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a pushed migration keeps its data through keyboard and rotation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetViewInsets);
    final container = await _runContainer(
      migration: _MatchingMigration(),
      overrides: [
        packageInfoProvider.overrideWithValue(
          PackageInfo(
            appName: 'Tsumiru',
            packageName: 'test',
            version: '1',
            buildNumber: '1',
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.read(onboardingCompleteProvider.notifier).update(true);
    final routerSub = container.listen(routerConfigProvider, (previous, next) {});
    addTearDown(routerSub.close);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: container.read(routerConfigProvider),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final context = rootNavigatorKey.currentContext!;
    const MoreRoute().go(context);
    await tester.pump(const Duration(milliseconds: 300));
    const LibraryRoute(categoryId: 0).go(context);
    await tester.pump(const Duration(milliseconds: 300));
    const MigrationBulkConfigData bulk = MigrationBulkConfigData(mangaIds: [1]);
    const MigrationBulkConfigRoute($extra: bulk).push<void>(context);
    await tester.pump(const Duration(milliseconds: 300));
    String? result;
    MigrationGlobalSearchRoute(
      $extra: MigrationRouteData(
        sourceManga: testManga(),
        targetSourceIds: const ['target'],
      ),
    ).push<String>(context).then((value) => result = value);
    await tester.pump(const Duration(seconds: 1));
    expect(
      find.byType(MigrationGlobalSearchScreen, skipOffstage: false),
      findsOneWidget,
    );

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump(const Duration(milliseconds: 300));
    tester.view.physicalSize = const Size(800, 400);
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.text(
        'This migration was not restored. Go back and start it again.',
        skipOffstage: false,
      ),
      findsNothing,
    );
    expect(
      find.byType(MigrationGlobalSearchScreen, skipOffstage: false),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    GoRouter.of(context).pop('picked');
    await tester.pump(const Duration(milliseconds: 300));
    expect(result, 'picked');
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _StaticSearchSource extends _HangingSource {
  _StaticSearchSource(this.page);
  final MangaPage page;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #fetchSourceManga) {
      calls++;
      return Future.value(page);
    }
    return super.noSuchMethod(invocation);
  }
}
