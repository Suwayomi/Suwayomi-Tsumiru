import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/library/domain/category/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/library/presentation/category/controller/edit_category_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/controller/manga_details_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/controller/next_update_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/widgets/manga_description.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/quick_open/presentation/search_stack/search_stack_screen.dart';
import 'package:tsumiru/src/features/quick_open/presentation/unified_search/unified_search_results.dart';
import 'package:tsumiru/src/features/tracking/data/tracker_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';

import '../../../../../helpers/unreachable_server_stubs.dart';
import '../../reader/reader_test_fixtures.dart';

const _author = 'Ada Name';

class _LibraryManga extends MangaWithId {
  @override
  Future<MangaDto?> build({required int mangaId}) async =>
      testManga(author: _author);
}

void main() {
  testWidgets('In library asks before removal and Cancel keeps the series', (
    tester,
  ) async {
    var inLibrary = true;
    var refreshes = 0;
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final series = testManga(author: _author);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => SearchStackScreen(
            child: Scaffold(
              body: SingleChildScrollView(
                child: MangaDescription(
                  manga: series,
                  removeMangaFromLibrary: () async {
                    inLibrary = false;
                  },
                  addMangaToLibrary: () async {},
                  onMigrate: () async {},
                  refresh: () async {
                    refreshes++;
                  },
                ),
              ),
            ),
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          mangaNextUpdateProvider(mangaId: 1).overrideWith((ref) => null),
          mangaWithIdProvider(mangaId: 1).overrideWith(_LibraryManga.new),
          offlineEnabledProvider.overrideWithValue(false),
          libraryMangaListProvider.overrideWith((ref) async => [series]),
          visibleCategoryListProvider.overrideWithValue(
            const AsyncData(<Fragment$CategoryDto>[]),
          ),
          loggedInTrackersProvider.overrideWithValue(const AsyncData([])),
          ...unreachableServerStubs,
        ],
        child: MaterialApp.router(
          routerConfig: router,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('In library'));
    await tester.pumpAndSettle();

    expect(find.text('Remove from library'), findsOneWidget);
    expect(find.text('Remove'), findsOneWidget);
    expect(
      find.text(
        'Remove 1 entry from your library? This also deletes downloaded chapters on this device.',
      ),
      findsOneWidget,
    );
    expect(inLibrary, isTrue);
    expect(refreshes, 0);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('In library'), findsOneWidget);
    expect(inLibrary, isTrue);
    expect(refreshes, 0);

    await tester.tap(find.text(_author));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(UnifiedSearchResults),
        matching: find.text('Test Manga'),
      ),
      findsOneWidget,
    );

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(UnifiedSearchResults), findsNothing);
    expect(find.text('In library'), findsOneWidget);
  });
}
