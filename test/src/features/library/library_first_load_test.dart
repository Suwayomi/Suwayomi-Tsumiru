import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/account/data/account_permission.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/browse_center/data/extension_repository/extension_repository.dart';
import 'package:tsumiru/src/features/browse_center/presentation/extension/controller/extension_update_badge.dart';
import 'package:tsumiru/src/features/library/data/category_repository.dart';
import 'package:tsumiru/src/features/library/data/library_first_load.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/manga_book/data/downloads/downloads_repository.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/downloads_queue/downloads_queue_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/update_status/update_status_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/downloads/controller/downloads_controller.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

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
  Future<List<MangaDto>?> getAllLibraryMangas({bool withFirstUnread = true}) =>
      response.future;
}

GraphQLClient _client() =>
    GraphQLClient(link: HttpLink('http://localhost:0'), cache: GraphQLCache());

final _guard = AccountPermissionGuard(
  () => AccountAccess(capability: AccountCapability.unsupported),
);

/// Records the launch queries that can wait for the library.
final _asked = <String>[];

class _Extensions extends ExtensionRepository {
  _Extensions() : super(_client(), permissions: _guard);
  @override
  Future<int> getExtensionUpdateCount() async {
    _asked.add('ExtensionUpdateCount');
    return 2;
  }
}

class _Downloads extends DownloadsRepository {
  _Downloads() : super(_client(), _client(), permissions: _guard);
  @override
  Future<DownloadStatusDto?> getDownloadStatus() async {
    _asked.add('GetDownloadStatus');
    return null;
  }
}

class _Updates extends UpdatesRepository {
  _Updates() : super(_client(), _client());
  @override
  Future<UpdateProgressDto?> updateProgress() async {
    _asked.add('UpdateProgress');
    return null;
  }
}

void main() {
  group('LibraryFirstLoad', () {
    test('waits until the library settles', () async {
      final firstLoad = LibraryFirstLoad();
      var waited = false;
      unawaited(firstLoad.wait().then((_) => waited = true));
      await Future<void>.delayed(Duration.zero);
      expect(waited, isFalse);

      firstLoad.settle();
      await Future<void>.delayed(Duration.zero);

      expect(waited, isTrue);
      expect(firstLoad.isSettled, isTrue);
    });
  });

  group('libraryMangaList', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    late ProviderContainer container;
    late _Library library;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      library = _Library();
      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          authCredentialsStoreProvider.overrideWith(_Session.new),
          categoryRepositoryProvider.overrideWithValue(library),
          offlineReadDatabaseProvider.overrideWithValue(null),
          offlineActiveProvider.overrideWithValue(false),
          offlineSyncProvider.overrideWithValue(null),
        ],
      );
      await container.read(authCredentialsStoreProvider.future);
      container.listen(libraryMangaListProvider, (_, _) {});
    });
    tearDown(() => container.dispose());

    test('settles the first load once the list arrives', () async {
      final pending = container.read(libraryMangaListProvider.future);
      await Future<void>.delayed(Duration.zero);
      expect(container.read(libraryFirstLoadProvider).isSettled, isFalse);

      library.response.complete(const []);
      await pending;

      expect(container.read(libraryFirstLoadProvider).isSettled, isTrue);
    });

    test('keeps launch work waiting when the list fails', () async {
      final pending = container.read(libraryMangaListProvider.future);

      library.response.completeError(StateError('server down'));
      // Rethrown or turned into an empty list by the offline fallback
      await pending.then<void>((_) {}, onError: (Object _) {});

      expect(container.read(libraryFirstLoadProvider).isSettled, isFalse);
    });

    test('keeps launch work waiting when a page of the list failed', () async {
      final pending = container.read(libraryMangaListProvider.future);

      library.response.complete(null);
      await pending;

      expect(container.read(libraryFirstLoadProvider).isSettled, isFalse);
    });
  });

  test('launch queries nothing on screen needs wait for the library', () async {
    _asked.clear();
    final container = ProviderContainer(
      overrides: [
        extensionRepositoryProvider.overrideWithValue(_Extensions()),
        downloadsRepositoryProvider.overrideWithValue(_Downloads()),
        updatesRepositoryProvider.overrideWithValue(_Updates()),
      ],
    );
    addTearDown(container.dispose);
    final badge = container.read(extensionUpdateBadgeCountProvider.future);
    final downloads = container.read(downloadStatusProvider.future);
    final progress = container.read(updateProgressSummaryProvider.future);
    container
      ..listen(extensionUpdateBadgeCountProvider, (_, _) {})
      ..listen(downloadStatusProvider, (_, _) {})
      ..listen(updateProgressSummaryProvider, (_, _) {});
    await Future<void>.delayed(Duration.zero);
    expect(_asked, isEmpty);

    container.read(libraryFirstLoadProvider).settle();
    expect(await badge, 2);
    await downloads;
    await progress;

    expect(
      _asked,
      unorderedEquals([
        'ExtensionUpdateCount',
        'GetDownloadStatus',
        'UpdateProgress',
      ]),
    );
  });
}
