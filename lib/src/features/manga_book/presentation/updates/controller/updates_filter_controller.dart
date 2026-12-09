// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../constants/db_keys.dart';
import '../../../../../utils/mixin/shared_preferences_client_mixin.dart';
import '../../../../library/data/default_category.dart';
import '../../../../library/presentation/category/controller/edit_category_controller.dart';
import '../../../../library/presentation/library/controller/library_controller.dart';
import '../../../../library/presentation/library/controller/library_manga_list.dart';
import '../../../domain/updates/updates_filter.dart';

export '../../../domain/updates/updates_filter.dart';

part 'updates_filter_controller.g.dart';

@riverpod
class UpdatesFilterDownloaded extends _$UpdatesFilterDownloaded
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.updatesFilterDownloaded);
}

@riverpod
class UpdatesFilterUnread extends _$UpdatesFilterUnread
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.updatesFilterUnread);
}

@riverpod
class UpdatesFilterStarted extends _$UpdatesFilterStarted
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.updatesFilterStarted);
}

@riverpod
class UpdatesFilterBookmarked extends _$UpdatesFilterBookmarked
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.updatesFilterBookmarked);
}

@riverpod
class UpdatesFilterCategoriesInclude extends _$UpdatesFilterCategoriesInclude
    with SharedPreferenceClientMixin<List<String>> {
  @override
  List<String>? build() {
    final saved = initialize(DBKeys.updatesFilterCategoriesInclude);
    listenCategoryFilter(
      ref,
      () => state,
      update,
      DBKeys.updatesFilterCategoriesInclude,
    );
    return validCategoryFilter(
      ref,
      ref.read(categoryControllerProvider),
      saved,
      DBKeys.updatesFilterCategoriesInclude,
    );
  }
}

@riverpod
class UpdatesFilterCategoriesExclude extends _$UpdatesFilterCategoriesExclude
    with SharedPreferenceClientMixin<List<String>> {
  @override
  List<String>? build() {
    final saved = initialize(DBKeys.updatesFilterCategoriesExclude);
    listenCategoryFilter(
      ref,
      () => state,
      update,
      DBKeys.updatesFilterCategoriesExclude,
    );
    return validCategoryFilter(
      ref,
      ref.read(categoryControllerProvider),
      saved,
      DBKeys.updatesFilterCategoriesExclude,
    );
  }
}

@riverpod
UpdatesFilter updatesFilter(Ref ref) {
  final include = SortedIds(
    ref.watch(updatesFilterCategoriesIncludeProvider) ?? const <String>[],
  );
  final exclude = SortedIds(
    ref.watch(updatesFilterCategoriesExcludeProvider) ?? const <String>[],
  );
  final hasCategories =
      include.values.isNotEmpty || exclude.values.isNotEmpty;
  final resolved = resolveUpdatesCategoryMangaIds(
    (hasCategories ? ref.watch(libraryMangaListProvider).value : null) ??
        const [],
    include: include.values.toSet(),
    exclude: exclude.values.toSet(),
    defaultCategoryId: ref.watch(defaultCategoryIdProvider).value ?? 0,
  );
  return (
    downloaded: ref.watch(updatesFilterDownloadedProvider),
    unread: ref.watch(updatesFilterUnreadProvider),
    started: ref.watch(updatesFilterStartedProvider),
    bookmarked: ref.watch(updatesFilterBookmarkedProvider),
    categoriesInclude: include,
    categoriesExclude: exclude,
    mangaIdsInclude: resolved.mangaIdsInclude,
    mangaIdsExclude: resolved.mangaIdsExclude,
  );
}

@riverpod
bool updatesHasActiveFilters(Ref ref) {
  final filter = ref.watch(updatesFilterProvider);
  return filter.downloaded != null ||
      filter.unread != null ||
      filter.started != null ||
      filter.bookmarked != null ||
      filter.categoriesInclude.values.isNotEmpty ||
      filter.categoriesExclude.values.isNotEmpty;
}
