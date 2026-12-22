import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/library/data/category_repository.dart';
import 'package:tsumiru/src/features/library/data/library_first_load.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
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

    test('stops waiting after the timeout', () {
      fakeAsync((async) {
        final firstLoad = LibraryFirstLoad();
        var waited = false;
        unawaited(firstLoad.wait().then((_) => waited = true));

        async.elapse(libraryFirstLoadTimeout - const Duration(seconds: 1));
        expect(waited, isFalse);
        async.elapse(const Duration(seconds: 1));

        expect(waited, isTrue);
      });
    });

    test('leaves no timer behind once disposed', () {
      fakeAsync((async) {
        final container = ProviderContainer();
        unawaited(container.read(libraryFirstLoadProvider).wait());
        expect(async.pendingTimers, hasLength(1));

        container.dispose();

        expect(async.pendingTimers, isEmpty);
      });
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

    test('settles the first load when the list fails', () async {
      final pending = container.read(libraryMangaListProvider.future);

      library.response.completeError(StateError('server down'));
      // Rethrown or turned into an empty list by the offline fallback
      await pending.then<void>((_) {}, onError: (Object _) {});

      expect(container.read(libraryFirstLoadProvider).isSettled, isTrue);
    });
  });
}
