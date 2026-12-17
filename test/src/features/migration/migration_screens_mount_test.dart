// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// Mount tests: pump each migration screen and assert it builds without throwing.
// These exist because a mount-time crash (containerOf called inside a useEffect)
// shipped past a full suite of fake-based unit tests that never mounted a screen.

import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/app_sizes.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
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
import 'package:tsumiru/src/features/migration/controller/migration_controller.dart';
import 'package:tsumiru/src/features/migration/data/migration_repository.dart';
import 'package:tsumiru/src/features/migration/domain/migration_models.dart';
import 'package:tsumiru/src/features/migration/presentation/screens/migration_bulk_run_screen.dart';
import 'package:tsumiru/src/features/migration/presentation/screens/migration_global_search_screen.dart';
import 'package:tsumiru/src/features/migration/presentation/screens/migration_single_search_body.dart';
import 'package:tsumiru/src/features/migration/presentation/widgets/migration_candidate_inspector.dart';
import 'package:tsumiru/src/features/migration/presentation/widgets/migration_candidate_search_pane.dart';
import 'package:tsumiru/src/features/offline/data/background/catchup_work_spec.dart';
import 'package:tsumiru/src/features/offline/data/offline_server_identity_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/widgets/server_image.dart';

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

class _HangingMigration extends Fake implements MigrationRepository {
  final pending = Completer<List<MangaDto>?>();
  int calls = 0;

  @override
  Future<List<MangaDto>?> searchMangaInSource(
    String sourceId,
    String query, [
    BuildContext? context,
  ]) {
    calls++;
    return pending.future;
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

class _FailingCopyMigration extends _MatchingMigration {
  @override
  Future<MigrationCopyResult> copyMangaData(
    int fromMangaId,
    int toMangaId,
    MigrationOption options, [
    BuildContext? context,
  ]) async {
    return const MigrationCopyResult(
      success: false,
      sourceInLibrary: true,
      warnings: ['simulated copy failure'],
    );
  }
}

class _MatchingMigration extends Fake implements MigrationRepository {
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

const _runScreen = MigrationBulkRunScreen(
  data: MigrationBulkRunData(
    mangaIds: [1],
    targetSourceIds: ['target'],
    options: MigrationOption(),
  ),
);

void main() {
  testWidgets('desktop migration covers keep the normal search card width', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final migration = _HangingMigration();
    final container = await _runContainer(migration: migration);
    addTearDown(container.dispose);
    await tester.pumpWidget(_app(container, _runScreen));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byType(ServerImage), findsOneWidget);
    expect(
      tester.getSize(find.byType(ServerImage)).width,
      lessThanOrEqualTo(kShortSearchCoverWidth),
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('hanging migration searches time out into actionable failures', (
    tester,
  ) async {
    final source = _HangingSource();
    final migration = _HangingMigration();
    final container = await _runContainer(source: source, migration: migration);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      _app(container, MigrationGlobalSearchScreen(sourceManga: testManga())),
    );
    await tester.pump();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(MigrationGlobalSearchScreen)),
    )!;
    expect(source.calls, 1);
    expect(find.text(l10n.retry), findsNothing);
    await tester.pump(const Duration(milliseconds: 999));
    expect(find.text(l10n.retry), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(
      find.text(l10n.couldntReachSource(_source.displayName)),
      findsOneWidget,
    );
    expect(find.text(l10n.retry), findsOneWidget);
    expect(
      container
          .read(
            migrationSourceQuickSearchMangaListProvider(
              _source.id,
              query: testManga().title,
            ),
          )
          .hasError,
      isTrue,
    );
    await tester.tap(find.text(l10n.retry));
    await tester.pump(const Duration(milliseconds: 500));
    expect(source.calls, 2);
    source.pending.complete(null);
    await tester.pumpAndSettle();
    expect(find.text(l10n.noResultFound), findsOneWidget);

    await tester.pumpWidget(_app(container, _runScreen));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    expect(migration.calls, 1);
    expect(find.text(l10n.migrationListNoMatch), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text(l10n.migrationListNoMatch), findsOneWidget);
    await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
    await tester.pumpAndSettle();
    expect(find.text(l10n.migrationSearchManually), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('non-login migration waits for server identity and retries', (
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

  testWidgets('migration results name the matched source once its list loads', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final sources = Completer<List<SourceDto>?>();
    final container = await _runContainer(
      migration: _MatchingMigration(),
      sourceList: sources,
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(_app(container, _runScreen));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('target'), findsNothing);
    sources.complete([_source]);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
    expect(find.text('Hanging source'), findsOneWidget);
    expect(find.text('target'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a failed entry shows its message and a Retry action', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final container = await _runContainer(migration: _FailingCopyMigration());
    addTearDown(container.dispose);
    var finished = false;
    await tester.pumpWidget(
      _app(
        container,
        MigrationBulkRunBody(
          data: const MigrationBulkRunData(
            mangaIds: [1],
            targetSourceIds: ['target'],
            options: MigrationOption(),
          ),
          onFinished: (_) => finished = true,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(MigrationBulkRunBody)),
    )!;
    expect(find.text('simulated copy failure'), findsNothing);
    await tester.tap(find.byTooltip(l10n.migrationActionCopy));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l10n.migrationActionCopy),
      ),
    );
    await tester.pumpAndSettle();
    expect(finished, isTrue);
    expect(find.text('simulated copy failure'), findsNothing);
    expect(find.text(l10n.migrationFailureCopyFailed), findsOneWidget);
    expect(find.text(l10n.migrationFailedCount(1)), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(FluentIcons.more_vertical_24_regular));
    await tester.pumpAndSettle();
    expect(find.text(l10n.retry), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a target with no matching read chapters blocks Migrate', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final container = await _runContainer(
      migration: _MatchingMigration(),
      chapters: _MismatchedChapters.new,
    );
    addTearDown(container.dispose);
    int? previewedId;
    await tester.pumpWidget(
      _app(
        container,
        MigrationBulkRunBody(
          data: const MigrationBulkRunData(
            mangaIds: [1],
            targetSourceIds: ['target'],
            options: MigrationOption(),
          ),
          onBack: () {},
          onPreviewManga: (target) => previewedId = target.mangaId,
          windowed: true,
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
      findsNothing,
    );
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, l10n.migrationCopyNow),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.widgetWithText(TextButton, l10n.migrationViewDetails));
    await tester.pump();
    expect(previewedId, 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('single-series desktop Step 2 inspects candidate chapters and blocks unmatched migrate', (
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
      isNull,
    );
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, l10n.migrationActionCopy),
          )
          .onPressed,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'desktop Migrate all on nested navigator dismisses progress dialog without popping host route',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1400, 1000);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final migration = _SucceedingMigration();
      final container = await _runContainer(
        migration: migration,
        chapters: _MatchingChapters.new,
      );
      addTearDown(container.dispose);
      var nestedPopped = false;
      var finished = 0;
      await tester.pumpWidget(
        _app(
          container,
          Navigator(
            pages: [
              const MaterialPage<void>(child: Scaffold(body: Text('base'))),
              MaterialPage<void>(
                child: Scaffold(
                  body: MigrationBulkRunBody(
                    data: const MigrationBulkRunData(
                      mangaIds: [1],
                      targetSourceIds: ['target'],
                      options: MigrationOption(),
                    ),
                    onBack: () {},
                    onFinished: (_) => finished++,
                    windowed: true,
                  ),
                ),
              ),
            ],
            onDidRemovePage: (_) => nestedPopped = true,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      final l10n = AppLocalizations.of(
        tester.element(find.byType(MigrationBulkRunBody)),
      )!;
      await tester.tap(
        find.widgetWithText(FilledButton, l10n.migrateSeriesCount(1)),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(l10n.migrationActionMigrate),
        ),
      );
      await tester.pumpAndSettle();
      expect(nestedPopped, isFalse);
      expect(finished, 1);
      expect(find.byType(AlertDialog), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('initialTarget skips auto-search and inspects the preselected match', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final migration = _SucceedingMigration();
    final container = await _runContainer(
      migration: migration,
      chapters: _MatchingChapters.new,
    );
    addTearDown(container.dispose);
    final picked = testManga().copyWith(
      id: 2,
      title: 'Picked Match',
      sourceId: _source.id,
    );
    await tester.pumpWidget(
      _app(
        container,
        MigrationBulkRunBody(
          data: MigrationBulkRunData(
            mangaIds: const [1],
            targetSourceIds: const ['target'],
            options: const MigrationOption(),
            initialTarget: picked,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(migration.searchCalls, 0);
    expect(find.text('Picked Match'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('single-series desktop Step 2 returns migrated target id on Migrate', (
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
      migration: _SucceedingMigration(),
      chapters: _MatchingChapters.new,
    );
    addTearDown(container.dispose);
    int? migratedTo;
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
            onFinished: (id) => migratedTo = id,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(MigrationSingleSearchBody)),
    )!;
    await tester.tap(
      find.widgetWithText(FilledButton, l10n.migrationActionMigrate),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l10n.migrationActionMigrate),
      ),
    );
    await tester.pumpAndSettle();
    expect(migratedTo, 2);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('inline migration preview loads chapters and pops back', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final container = await _runContainer(
      migration: _SucceedingMigration(),
      chapters: _MismatchedChapters.new,
    );
    addTearDown(container.dispose);
    var backed = false;
    await tester.pumpWidget(
      _app(
        container,
        Scaffold(
          body: MigrationInlinePreview(
            target: const MigrationPreviewTarget(
              mangaId: 2,
              title: 'Dungeon Odyssey',
              sourceName: 'MangaDex (ALL)',
              statusMessage: '120 chapters with progress have no match',
              statusError: true,
              originSubtitle: 'Asura Scans (EN) · Latest chapter: 181',
            ),
            onBack: () => backed = true,
            onCloseWindow: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(MigrationInlinePreview)),
    )!;
    expect(find.text('Dungeon Odyssey'), findsNWidgets(2));
    expect(find.text('MangaDex (ALL)'), findsOneWidget);
    expect(find.text('120 chapters with progress have no match'), findsOneWidget);
    expect(find.text('Chapter 1'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, l10n.back));
    await tester.pump();
    expect(backed, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('desktop manual search inspects chapters and returns selected match', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1400, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final candidate = testManga().copyWith(
      id: 2,
      title: 'Manual Pick',
      sourceId: _source.id,
    );
    final source = _StaticSearchSource(
      MangaPage(mangas: [candidate], hasNextPage: false),
    );
    final container = await _runContainer(
      source: source,
      migration: _SucceedingMigration(),
      chapters: _MatchingChapters.new,
    );
    addTearDown(container.dispose);
    MangaDto? picked;
    await tester.pumpWidget(
      _app(
        container,
        Scaffold(
          body: MigrationManualSearchBody(
            sourceManga: testManga(),
            originSubtitle: 'Asura Scans (EN)',
            onSelected: (m) => picked = m,
            onClose: () {},
            onCloseWindow: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    final l10n = AppLocalizations.of(
      tester.element(find.byType(MigrationManualSearchBody)),
    )!;
    expect(find.text('Manual Pick'), findsWidgets);
    expect(find.text('Chapter 1'), findsOneWidget);
    await tester.tap(
      find.widgetWithText(FilledButton, l10n.migrationSelectMatch),
    );
    await tester.pump();
    expect(picked?.id, 2);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('portrait tablet widths render split search and bulk review without overflow', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(600, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final candidate = testManga().copyWith(
      id: 2,
      title: 'Tablet Candidate',
      sourceId: _source.id,
    );
    final source = _StaticSearchSource(
      MangaPage(mangas: [candidate], hasNextPage: false),
    );
    final container = await _runContainer(
      source: source,
      migration: _SucceedingMigration(),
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
    expect(find.text('Tablet Candidate'), findsWidgets);
    expect(tester.takeException(), isNull);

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
            onPreviewManga: (_) {},
            windowed: true,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _SucceedingMigration extends _MatchingMigration {
  int searchCalls = 0;

  @override
  Future<List<MangaDto>?> searchMangaInSource(
    String sourceId,
    String query, [
    BuildContext? context,
  ]) {
    searchCalls++;
    return super.searchMangaInSource(sourceId, query, context);
  }

  @override
  Future<MigrationMergePreflight> preflightMerge(
    int fromMangaId,
    int toMangaId,
  ) async => const MigrationMergePreflight(
    targetInLibrary: false,
    collidingTrackerIds: {},
  );

  @override
  Future<MigrationCopyResult> copyMangaData(
    int fromMangaId,
    int toMangaId,
    MigrationOption options, [
    BuildContext? context,
  ]) async => const MigrationCopyResult(
    success: true,
    sourceInLibrary: true,
  );

  @override
  Future<({bool success, List<String> warnings})> removeSourceManga(
    int fromMangaId, {
    List<int>? copiedSourceRecordIds,
  }) async => (success: true, warnings: const <String>[]);
}

class _MatchingChapters extends MangaBookRepository {
  _MatchingChapters(super.client);

  @override
  Future<List<ChapterDto>?> getChapterList(int mangaId) async => [
    testChapter(id: mangaId * 10 + 1, name: 'Chapter 1'),
  ];

  @override
  Future<List<ChapterDto>?> getStoredChapterList(int mangaId) async => [
    testChapter(id: mangaId * 10 + 1, name: 'Chapter 1'),
  ];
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
