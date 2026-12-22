// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// ignore_for_file: prefer_const_constructors

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/library/domain/category/category_model.dart';
import 'package:tsumiru/src/features/library/domain/category/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/library/presentation/category/controller/edit_category_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_controller.dart';
import 'package:tsumiru/src/features/library/presentation/library/widgets/library_filter_content.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';

Fragment$CategoryDto _category(int id, String name) => Fragment$CategoryDto(
  defaultCategory: false,
  id: id,
  includeInDownload: Enum$IncludeOrExclude.UNSET,
  includeInUpdate: Enum$IncludeOrExclude.UNSET,
  name: name,
  order: id,
  mangas: Fragment$CategoryDto$mangas(totalCount: 0),
  meta: const [],
);

class _FilterCategories extends CategoryController {
  _FilterCategories(this.categories);

  final List<CategoryDto> Function() categories;

  @override
  Future<List<CategoryDto>?> build() async => categories();
}

void main() {
  testWidgets('hidden categories stay editable and deleted selections are removed', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'filterCategories': true,
      'filterCategoriesInclude': <String>['99'],
      'filterCategoriesExclude': <String>['2', '99'],
    });
    final prefs = await SharedPreferences.getInstance();
    var categories = [
      _category(1, 'One'),
      _category(2, 'Hidden').copyWith(meta: [
        Fragment$CategoryDto$meta(key: kCategoryHiddenMetaKey, value: 'true'),
      ]),
    ];
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      categoryControllerProvider.overrideWith(() => _FilterCategories(() => categories)),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: LibraryCategoryFilter()),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('−Hidden'), findsOneWidget);
    expect(prefs.getStringList('filterCategoriesInclude'), isEmpty);
    expect(prefs.getStringList('filterCategoriesExclude'), ['2']);
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Hidden'), findsOneWidget);
    await tester.tap(find.text('Hidden'));
    await tester.pumpAndSettle();
    expect(container.read(libraryFilterCategoriesExcludeProvider), isEmpty);
    await tester.tap(find.text('Hidden'));
    await tester.pumpAndSettle();
    expect(container.read(libraryFilterCategoriesIncludeProvider), ['2']);
    categories = [_category(1, 'One')];
    container.invalidate(categoryControllerProvider);
    await tester.pumpAndSettle();
    expect(container.read(libraryFilterCategoriesIncludeProvider), isEmpty);
    expect(prefs.getStringList('filterCategoriesInclude'), isEmpty);
    expect(find.text('Hidden'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop category dropdown toggles the filter and closes on Escape', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(1200, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      categoryControllerProvider.overrideWith(
        () => _FilterCategories(() => [_category(1, 'One')]),
      ),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: LibraryCategoryFilter()),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('Any category'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('One'));
    await tester.pumpAndSettle();
    expect(container.read(libraryFilterCategoriesIncludeProvider), ['1']);
    expect(find.text('+One'), findsOneWidget);
    expect(find.text('One'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('One'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
