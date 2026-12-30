import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/data/account_permission.dart';
import 'package:tsumiru/src/features/account/data/subscription_socket_idle.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/browse_center/data/extension_repository/extension_repository.dart';
import 'package:tsumiru/src/features/browse_center/data/source_repository/source_repository.dart';
import 'package:tsumiru/src/features/browse_center/domain/source/source_model.dart';
import 'package:tsumiru/src/features/browse_center/presentation/extension/controller/extension_update_badge.dart';
import 'package:tsumiru/src/features/browse_center/presentation/source/controller/source_controller.dart';
import 'package:tsumiru/src/features/history/data/history_repository.dart';
import 'package:tsumiru/src/features/history/domain/history_item.dart';
import 'package:tsumiru/src/features/history/presentation/history_controller.dart';
import 'package:tsumiru/src/features/library/data/category_repository.dart';
import 'package:tsumiru/src/features/library/domain/category/category_model.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/manga_book/data/downloads/downloads_repository.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/downloads/downloads_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/downloads_queue/downloads_queue_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/update_status/update_status_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/downloads/controller/downloads_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/controller/updates_filter_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/updates/controller/updates_new_chapter_badge.dart';
import 'package:tsumiru/src/features/offline/data/offline_chapter_catchup.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/settings/presentation/downloads/data/delete_chapters_settings_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/utils/network/first_screen_load.dart';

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
  final response = Completer<List<MangaDto>?>();
  @override
  Future<List<CategoryDto>?> getCategoryList() async {
    _asked.add('AllCategories');
    return const [];
  }

  @override
  Future<int?> getDefaultCategoryId() async => null;
  @override
  Future<List<MangaDto>?> getAllLibraryMangas({bool withFirstUnread = true}) =>
      response.future;
}

GraphQLClient _client() =>
    GraphQLClient(link: HttpLink('http://localhost:0'), cache: GraphQLCache());

final _guard = AccountPermissionGuard(
  () => AccountAccess(capability: AccountCapability.unsupported),
);

/// Records the launch queries, in the order they were sent.
final _asked = <String>[];

class _Extensions extends ExtensionRepository {
  _Extensions() : super(_client(), permissions: _guard);
  @override
  Future<int> getExtensionUpdateCount() async {
    _asked.add('ExtensionUpdateCount');
    return 2;
  }
}

// These two stay apart from how the real repositories are built.
class _Downloads implements DownloadsRepository {
  @override
  Future<DownloadStatusDto?> getDownloadStatus() async {
    _asked.add('GetDownloadStatus');
    return DownloadStatusDto(state: Enum$DownloaderState.STOPPED, queue: []);
  }

  @override
  Stream<DownloadUpdatesDto?> downloadStatusSubscription() =>
      const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Updates implements UpdatesRepository {
  @override
  Future<UpdateProgressDto?> updateProgress() async {
    _asked.add('UpdateProgress');
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sources extends SourceRepository {
  _Sources() : super(_client(), permissions: _guard);
  final response = Completer<List<SourceDto>?>();
  @override
  Future<List<SourceDto>?> getSourceList() => response.future;
}

class _History extends HistoryRepository {
  _History() : super(_client());
  var response = Completer<List<HistoryItemDto>>();
  @override
  Future<List<HistoryItemDto>> getReadingHistory({
    int maxChapters = 2000,
    String? searchQuery,
    DateTime? fromDate,
    DateTime? toDate,
    bool? inLibrary,
  }) => response.future;
}

/// A badge that counted nothing yet, and records what it asked for.
class _Badge extends NewChapterBadgeRepository {
  _Badge() : super(_client(), DeleteChaptersSettingsRepository(_client()));
  @override
  Future<String?> watermark() async {
    _asked.add('GlobalMetas');
    return '0';
  }

  @override
  Future<int> newChaptersSince(
    int watermark,
    Input$ChapterFilterInput filter,
  ) async => 3;
}

Future<void> _turn() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FirstScreenLoad', () {
    for (final screen in StartScreen.values) {
      test(
        'lets the held work start once ${screen.name} is answered',
        () async {
          final firstScreen = FirstScreenLoad()..shown(screen);
          var started = false;
          unawaited(firstScreen.wait().then((_) => started = true));
          await _turn();
          expect(started, isFalse);

          firstScreen.answered(screen);
          await _turn();

          expect(started, isTrue);
        },
      );
    }

    test('ignores the answer of a screen that is not displayed', () {
      final firstScreen = FirstScreenLoad()
        ..shown(StartScreen.library)
        ..answered(StartScreen.browse);
      expect(firstScreen.isSettled, isFalse);

      firstScreen.shown(StartScreen.browse);

      expect(firstScreen.isSettled, isTrue);
    });
  });

  group('the fallback delay', () {
    late FirstScreenLoad firstScreen;
    setUp(() => firstScreen = FirstScreenLoad());
    tearDown(() => firstScreen.dispose());

    testWidgets('starts the held work when no main screen is shown', (
      tester,
    ) async {
      firstScreen.serverAnswered();
      await tester.pump(const Duration(milliseconds: 9900));
      expect(firstScreen.isSettled, isFalse);

      await tester.pump(const Duration(milliseconds: 200));
      expect(firstScreen.isSettled, isTrue);
    });

    testWidgets('does not run before the server answers', (tester) async {
      firstScreen.shown(StartScreen.history);
      await tester.pump(const Duration(minutes: 5));
      expect(firstScreen.isSettled, isFalse);
    });

    testWidgets('counts from the first answer, not the latest', (tester) async {
      firstScreen.serverAnswered();
      await tester.pump(const Duration(seconds: 6));
      firstScreen.serverAnswered();
      await tester.pump(const Duration(seconds: 5));
      expect(firstScreen.isSettled, isTrue);
    });

    testWidgets('leaves no timer once the screen answered', (tester) async {
      firstScreen
        ..serverAnswered()
        ..shown(StartScreen.library)
        ..answered(StartScreen.library)
        ..serverAnswered();
      expect(firstScreen.isSettled, isTrue);
      // The binding fails the test on a pending timer.
    });

    testWidgets('stops with its session', (tester) async {
      firstScreen
        ..serverAnswered()
        ..dispose()
        ..serverAnswered();
      await tester.pump(const Duration(minutes: 1));
      expect(firstScreen.isSettled, isFalse);
    });
  });

  group('main screens', () {
    late ProviderContainer container;
    late _Library library;
    late _Sources sources;
    late _History history;
    FirstScreenLoad gate() => container.read(firstScreenLoadProvider);

    setUp(() async {
      _asked.clear();
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      library = _Library();
      sources = _Sources();
      history = _History();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authCredentialsStoreProvider.overrideWith(_Session.new),
          categoryRepositoryProvider.overrideWithValue(library),
          sourceRepositoryProvider.overrideWithValue(sources),
          historyRepositoryProvider.overrideWithValue(history),
          extensionRepositoryProvider.overrideWithValue(_Extensions()),
          downloadsRepositoryProvider.overrideWithValue(_Downloads()),
          updatesRepositoryProvider.overrideWithValue(_Updates()),
          newChapterBadgeRepositoryProvider.overrideWithValue(_Badge()),
          updateRunningSocketProvider.overrideWithValue(const AsyncData(false)),
          offlineReadDatabaseProvider.overrideWithValue(null),
          offlineActiveProvider.overrideWithValue(false),
          offlineSyncProvider.overrideWithValue(null),
        ],
      );
      await container.read(authCredentialsStoreProvider.future);
    });
    tearDown(() {
      detachChapterCatchUp();
      container.dispose();
    });

    test('the library reports its list', () async {
      gate().shown(StartScreen.library);
      container.listen(libraryMangaListProvider, (_, _) {});
      await _turn();
      expect(gate().isSettled, isFalse);

      library.response.complete(const []);
      await container.read(libraryMangaListProvider.future);

      expect(gate().isSettled, isTrue);
    });

    test('a library list that failed is not an answer', () async {
      gate().shown(StartScreen.library);
      container.listen(libraryMangaListProvider, (_, _) {});
      final pending = container.read(libraryMangaListProvider.future);

      library.response.completeError(StateError('server down'));
      // Rethrown or turned into an empty list by the offline fallback
      await pending.then<void>((_) {}, onError: (Object _) {});

      expect(gate().isSettled, isFalse);
    });

    test('a library list with a failed page is not an answer', () async {
      gate().shown(StartScreen.library);
      container.listen(libraryMangaListProvider, (_, _) {});

      library.response.complete(null);
      await container.read(libraryMangaListProvider.future);

      expect(gate().isSettled, isFalse);
    });

    test('the history reports its list', () async {
      gate().shown(StartScreen.history);
      container.listen(readingHistoryProvider, (_, _) {});
      await _turn();
      expect(gate().isSettled, isFalse);

      history.response.complete(const []);
      await container.read(readingHistoryProvider.future);

      expect(gate().isSettled, isTrue);
    });

    test('the history reports the list its Retry got', () async {
      gate().shown(StartScreen.history);
      container.listen(readingHistoryProvider, (_, _) {}, onError: (_, _) {});
      final pending = container.read(readingHistoryProvider.future);
      history.response.completeError(StateError('server down'));
      await pending.then<void>((_) {}, onError: (Object _) {});
      expect(gate().isSettled, isFalse);

      final notifier = container.read(readingHistoryProvider.notifier);
      await notifier.refresh();
      expect(gate().isSettled, isFalse, reason: 'it failed again');

      history.response = Completer()..complete(const []);
      await notifier.refresh();
      expect(gate().isSettled, isTrue);
    });

    test('browse reports the source list', () async {
      gate().shown(StartScreen.browse);
      container.listen(sourceListProvider, (_, _) {});
      await _turn();
      expect(gate().isSettled, isFalse);

      sources.response.complete(const []);
      await container.read(sourceListProvider.future);

      expect(gate().isSettled, isTrue);
    });

    test('the downloads screen asks for the server queue at once', () async {
      gate().shown(StartScreen.downloads);

      container.listen(downloadStatusProvider, (_, _) {});
      await container.read(downloadStatusProvider.future);

      expect(_asked, ['GetDownloadStatus']);
      expect(gate().isSettled, isTrue);
    });

    test('work no screen shows waits for the displayed screen', () async {
      gate().shown(StartScreen.history);
      container
        ..listen(extensionUpdateBadgeCountProvider, (_, _) {})
        ..listen(updateProgressSummaryProvider, (_, _) {});
      await _turn();
      expect(_asked, isEmpty);

      gate().answered(StartScreen.history);
      await container.read(extensionUpdateBadgeCountProvider.future);
      await container.read(updateProgressSummaryProvider.future);

      expect(
        _asked,
        unorderedEquals(['ExtensionUpdateCount', 'UpdateProgress']),
      );
    });

    test('the new-chapter badge leaves the categories for later', () async {
      gate().shown(StartScreen.history);
      container.listen(updatesNewChapterCountProvider, (_, _) {});
      await _turn();
      expect(_asked, isEmpty);

      gate().answered(StartScreen.history);
      await _turn();

      expect(await container.read(updatesNewChapterCountProvider.future), 3);
      expect(_asked, containsAll(['AllCategories', 'GlobalMetas']));
    });

    test('a filter change recounts the new chapters', () async {
      gate()
        ..shown(StartScreen.history)
        ..answered(StartScreen.history);
      container.listen(updatesNewChapterCountProvider, (_, _) {});
      await container.read(updatesNewChapterCountProvider.future);
      await _turn();
      _asked.clear();

      container.read(updatesFilterUnreadProvider.notifier).update(true);
      await _turn();
      await container.read(updatesNewChapterCountProvider.future);

      expect(_asked, contains('GlobalMetas'));
    });

    test('the idle socket watch leaves the server queue for later', () async {
      gate().shown(StartScreen.history);
      final idle = SubscriptionSocketIdle(container, runCatchUp: () async {})
        ..start();
      addTearDown(idle.dispose);
      await _turn();
      expect(_asked, isEmpty);

      gate().answered(StartScreen.history);
      await _turn();

      expect(_asked, ['GetDownloadStatus']);
    });

    test('the catch-up leaves the server queue for later', () async {
      gate().shown(StartScreen.history);
      initChapterCatchUp(container);
      await _turn();
      expect(_asked, isEmpty);

      gate().answered(StartScreen.history);
      await _turn();

      expect(_asked, contains('GetDownloadStatus'));
    });

    test('a catch-up detached while it waits never starts', () async {
      gate().shown(StartScreen.history);
      initChapterCatchUp(container);
      detachChapterCatchUp();

      gate().answered(StartScreen.history);
      await _turn();

      expect(_asked, isEmpty);
    });
  });
}
