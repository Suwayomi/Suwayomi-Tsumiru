// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:tsumiru/src/features/browse_center/domain/source/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/browse_center/domain/source/source_model.dart';
import 'package:tsumiru/src/features/browse_center/presentation/source_manga_list/controller/source_manga_controller.dart';
import 'package:tsumiru/src/features/library/data/default_category.dart';
import 'package:tsumiru/src/features/library/domain/category/category_model.dart';
import 'package:tsumiru/src/features/library/domain/category/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/library/presentation/category/controller/edit_category_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/manga_book/data/manga_book/manga_book_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/widgets/add_to_library_category.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';

import '../reader/reader_test_fixtures.dart';

CategoryDto _cat({required int id, required String name}) =>
    Fragment$CategoryDto(
  defaultCategory: false,
  id: id,
  includeInDownload: Enum$IncludeOrExclude.UNSET,
  includeInUpdate: Enum$IncludeOrExclude.UNSET,
  name: name,
  order: id,
  mangas: Fragment$CategoryDto$mangas(totalCount: 0),
  meta: const [],
);

GraphQLClient _dummyClient() =>
    GraphQLClient(link: HttpLink('http://localhost:0'), cache: GraphQLCache());

class _RecordingRepo extends MangaBookRepository {
  _RecordingRepo() : super(_dummyClient());

  final List<int> addedToLibrary = <int>[];
  final List<(int, int)> addedToCategory = <(int, int)>[];

  @override
  Future<MangaDto?> addMangaToLibrary(int mangaId) async {
    addedToLibrary.add(mangaId);
    return null;
  }

  @override
  Future<void> addMangaToCategory(int mangaId, int categoryId) async {
    addedToCategory.add((mangaId, categoryId));
  }
}

class _FixedCategories extends CategoryController {
  @override
  Future<List<CategoryDto>?> build() async => [
    _cat(id: 0, name: 'Default'),
    _cat(id: 1, name: 'Complete'),
    _cat(id: 2, name: 'Pornhwa'),
  ];
}

class _FixedDefault extends LibraryDefaultCategory {
  _FixedDefault(this._value);
  final int _value;
  @override
  int? build() => _value;
}

SourceDto _source(String id, {String? defaultCategoryMeta}) =>
    Fragment$SourceDto(
      displayName: 'Source $id',
      homeUrl: '',
      iconUrl: '',
      id: id,
      isConfigurable: false,
      contentWarning: Enum$ContentWarning.SAFE,
      lang: 'en',
      name: 'Source $id',
      supportsLatest: true,
      meta: [
        if (defaultCategoryMeta != null)
          Fragment$SourceDto$meta(
            key: kSourceDefaultCategoryMetaKey,
            value: defaultCategoryMeta,
          ),
      ],
      $extension: Fragment$SourceDto$extension(
        pkgName: 'pkg.$id',
        isObsolete: false,
      ),
    );

ProviderContainer _container(
  _RecordingRepo repo,
  int defaultCategory, {
  String? sourceDefaultMeta,
}) {
  final c = ProviderContainer(
    overrides: [
      defaultCategoryIdProvider.overrideWith((ref) async => 0),
      mangaBookRepositoryProvider.overrideWithValue(repo),
      categoryControllerProvider.overrideWith(() => _FixedCategories()),
      libraryDefaultCategoryProvider.overrideWith(
        () => _FixedDefault(defaultCategory),
      ),
      sourceProvider('1').overrideWith(
        (ref) async =>
            _source('1', defaultCategoryMeta: sourceDefaultMeta),
      ),
      // Empty library: the duplicate gate finds no hits and the add proceeds.
      libraryMangaListProvider.overrideWith((ref) async => const <MangaDto>[]),
    ],
  );
  return c;
}

Widget _harness(ProviderContainer c, MangaDto manga) =>
    UncontrolledProviderScope(
      container: c,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () =>
                    addMangaToLibraryWithCategory(ref, context, manga),
                child: const Text('add'),
              ),
            ),
          ),
        ),
      ),
    );

MangaDto _manga(int id) =>
    testManga().copyWith.call(id: id, title: 'Manga $id');

void main() {
  testWidgets('a specific default category is assigned silently, no prompt', (
    tester,
  ) async {
    final repo = _RecordingRepo();
    final c = _container(repo, 1); // Complete
    addTearDown(c.dispose);
    await tester.pumpWidget(_harness(c, _manga(76)));
    await tester.tap(find.text('add'));
    await tester.pumpAndSettle();

    expect(find.text('Set categories'), findsNothing);
    expect(repo.addedToLibrary, contains(76));
    expect(repo.addedToCategory, contains((76, 1)));
  });

  testWidgets('source default overrides global default across modes', (
    tester,
  ) async {
    final specificRepo = _RecordingRepo();
    final c1 = _container(specificRepo, 1, sourceDefaultMeta: '2:Pornhwa');
    addTearDown(c1.dispose);
    await tester.pumpWidget(_harness(c1, _manga(10)));
    await tester.tap(find.text('add'));
    await tester.pumpAndSettle();
    expect(find.text('Set categories'), findsNothing);
    expect(specificRepo.addedToLibrary, [10]);
    expect(specificRepo.addedToCategory, [(10, 2)]);

    final defaultRepo = _RecordingRepo();
    final c2 = _container(defaultRepo, 1, sourceDefaultMeta: '0');
    addTearDown(c2.dispose);
    await tester.pumpWidget(_harness(c2, _manga(11)));
    await tester.tap(find.text('add'));
    await tester.pumpAndSettle();
    expect(find.text('Set categories'), findsNothing);
    expect(defaultRepo.addedToLibrary, [11]);
    expect(defaultRepo.addedToCategory, isEmpty);

    final askRepo = _RecordingRepo();
    final c3 = _container(askRepo, 1, sourceDefaultMeta: '-1');
    addTearDown(c3.dispose);
    await tester.pumpWidget(_harness(c3, _manga(12)));
    await tester.tap(find.text('add'));
    await tester.pumpAndSettle();
    expect(find.text('Set categories'), findsOneWidget);
    expect(askRepo.addedToLibrary, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('restored source default heals by unique name and avoids misfiling', (
    tester,
  ) async {
    final healedRepo = _RecordingRepo();
    final c1 = _container(healedRepo, 0, sourceDefaultMeta: '99:Pornhwa');
    addTearDown(c1.dispose);
    await tester.pumpWidget(_harness(c1, _manga(20)));
    await tester.tap(find.text('add'));
    await tester.pumpAndSettle();
    expect(find.text('Set categories'), findsNothing);
    expect(healedRepo.addedToCategory, [(20, 2)]);

    final mismatchRepo = _RecordingRepo();
    final c2 = _container(mismatchRepo, 0, sourceDefaultMeta: '1:DeletedCat');
    addTearDown(c2.dispose);
    await tester.pumpWidget(_harness(c2, _manga(21)));
    await tester.tap(find.text('add'));
    await tester.pumpAndSettle();
    expect(find.text('Set categories'), findsOneWidget);
    expect(mismatchRepo.addedToLibrary, isEmpty);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });
}
