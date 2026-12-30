// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../features/offline/data/offline_read_fallback.dart';
import '../../../../../features/offline/data/offline_repository.dart';
import '../../../../../features/offline/data/server_reachability.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/network/graphql_errors.dart';
import '../../../data/category_repository.dart';
import '../../../data/default_category.dart';
import '../../../domain/category/category_model.dart';
import '../../library/controller/category_library_options.dart';
import '../../library/controller/library_controller.dart';
import '../../library/controller/library_grouping.dart';
import '../../library/controller/library_manga_list.dart';

part 'edit_category_controller.g.dart';

@riverpod
class CategoryController extends _$CategoryController {
  @override
  Future<List<CategoryDto>?> build() async {
    // Capture dependencies before awaiting: this provider may auto-dispose mid-build.
    final offlineDb = ref.watch(offlineReadDatabaseProvider);
    final viewOffline =
        ref.watch(viewOfflineNowProvider) ||
        ref.watch(serverUnreachableProvider);
    final categoryRepository = ref.watch(categoryRepositoryProvider);
    var sync = ref.read(offlineSyncProvider);
    int? defaultId;
    List<CategoryDto>? result;
    var servedFromCatalog = false;
    void mirrorCategories() {
      // Catalog responses are echoes and must not be mirrored back.
      if (sync != null &&
          result != null &&
          defaultId != null &&
          !servedFromCatalog) {
        unawaited(sync!.syncCategories(result, defaultCategoryId: defaultId));
      }
    }

    ref.listen(offlineSyncProvider, (_, next) {
      sync = next;
      mirrorCategories();
    });
    final defaultIdFuture = ref.watch(defaultCategoryIdProvider.future);
    // The list does not depend on the default id (only the offline fallback
    // does), so request it alongside that lookup's round trips. Offline-first
    // reads may never fetch, so they keep requesting lazily.
    final eagerFetch = viewOffline ? null : categoryRepository.getCategoryList();
    // Errors still reach fetch(); this only stops an unused failure surfacing as uncaught.
    eagerFetch?.ignore();
    defaultId = await defaultIdFuture.catchError((Object _) => null);
    result = await categoriesWithOfflineFallback(
      fetch: () => eagerFetch ?? categoryRepository.getCategoryList(),
      db: offlineDb,
      offlineEnabled: offlineDb != null,
      offlineFirst: viewOffline,
      defaultCategoryId: defaultId,
      onCatalogServe: () => servedFromCatalog = true,
    );
    mirrorCategories();
    return result;
  }

  Future<AsyncValue<void>> deleteCategory(int categoryId) async {
    final defaultId = ref.read(settledDefaultCategoryIdProvider);
    if (defaultId == null || categoryId == defaultId) {
      return AsyncError(
        StateError('Category cannot be modified'),
        StackTrace.current,
      );
    }
    final container = ref.container;
    final response = await AsyncValue.guard(
      () => ref
          .read(categoryRepositoryProvider)
          .deleteCategory(categoryId: categoryId),
    );
    container.invalidate(libraryMangaListProvider);
    if (ref.mounted) ref.invalidateSelf();
    return response;
  }

  Future<AsyncValue<void>> editCategory(
    int categoryId,
    CategoryUpdate category,
  ) async {
    final defaultId = ref.read(settledDefaultCategoryIdProvider);
    if (defaultId == null || categoryId == defaultId) {
      return AsyncError(
        StateError('Category cannot be modified'),
        StackTrace.current,
      );
    }
    final categoryRepository = ref.read(categoryRepositoryProvider);
    final response = await AsyncValue.guard(
      () => categoryRepository.editCategory(
        categoryId: categoryId,
        category: category,
      ),
    );
    ref.invalidateSelf();
    return response;
  }

  Future<AsyncValue<void>> createCategory(CategoryCreate category) async {
    final categoryRepository = ref.read(categoryRepositoryProvider);
    final response = await AsyncValue.guard(
      () => categoryRepository.createCategory(category: category),
    );
    ref.invalidateSelf();
    return response;
  }

  Future<AsyncValue<void>> reorderCategory(int categoryId, int position) async {
    final defaultId = ref.read(settledDefaultCategoryIdProvider);
    if (defaultId == null || categoryId == defaultId) {
      return AsyncError(
        StateError('Category cannot be modified'),
        StackTrace.current,
      );
    }
    final response = await AsyncValue.guard(
      () => ref
          .read(categoryRepositoryProvider)
          .reorderCategory(categoryId: categoryId, position: position),
    );
    ref.invalidateSelf();
    return response;
  }

  /// Sets server visibility online; offline changes affect only the device mirror until reconnect.
  Future<AsyncValue<CategoryVisibilityOutcome>> setHidden(
    int categoryId,
    bool hidden,
  ) async {
    // Capture dependencies before awaits because this provider auto-disposes.
    final repo = ref.read(categoryRepositoryProvider);
    final offlineDb = ref.read(offlineReadDatabaseProvider);
    final response = await AsyncValue.guard<CategoryVisibilityOutcome>(
      () async {
        hidden
            ? await repo.setCategoryMeta(
                categoryId: categoryId,
                key: kCategoryHiddenMetaKey,
                value: 'true',
              )
            : await repo.deleteCategoryMeta(
                categoryId: categoryId,
                key: kCategoryHiddenMetaKey,
              );
        return CategoryVisibilityOutcome.synced;
      },
    );
    // Unwrap OperationMessageException before classifying connection errors.
    if (response case AsyncError(:final error)
        when isConnectionError(
              error is OperationMessageException ? error.exception : error,
            ) &&
            offlineDb != null) {
      // An unsynced category has no mirror row; report failure if the change cannot persist.
      if (await offlineDb.setCategoryHidden(categoryId, hidden)) {
        ref.invalidateSelf();
        return const AsyncData(CategoryVisibilityOutcome.deviceOnly);
      }
    }
    ref.invalidateSelf();
    return response;
  }
}

/// Device-only changes last until the next server sync.
enum CategoryVisibilityOutcome { synced, deviceOnly }

@riverpod
List<CategoryDto>? categoryListQuery(Ref ref, {required String query}) {
  final categoryList = ref.watch(categoryControllerProvider).value;
  return categoryList
      ?.where((element) => (element.name.query(query)).ifNull())
      .toList();
}

@riverpod
AsyncValue<List<CategoryDto>?> nonZeroCategoryList(Ref ref) {
  final categoryList = ref.watch(categoryControllerProvider);
  // Offline counts measure downloads, so zero does not mean an empty category.
  final offline =
      ref.watch(viewOfflineNowProvider) || ref.watch(serverUnreachableProvider);
  if (offline) return categoryList;
  final defaultLookup = ref.watch(defaultCategoryIdProvider);
  // Unknown default (session expired) would filter out the empty Default category.
  if (!defaultLookup.isLoading && defaultLookup.value == null) {
    return categoryList;
  }
  final defaultId = defaultLookup.value;
  return categoryList.copyWithData(
    (_) => categoryList.value
        ?.where(
          (element) => element.id == defaultId || _holdsSeries(ref, element),
        )
        .toList(),
  );
}

// After reconnecting, both lists hold offline values until the server answers.
bool _holdsSeries(Ref ref, CategoryDto category) {
  final holds = ref.watch(
    categoryMangaListProvider(
      category.id,
    ).select((value) => value.value?.isNotEmpty),
  );
  final reloading = ref.watch(
    libraryMangaListProvider.select((list) => list.isReloading),
  );
  final categoriesReloading = ref.watch(
    categoryControllerProvider.select((list) => list.isReloading),
  );
  if (holds == true || categoriesReloading) return true;
  if (holds == null || reloading) return category.mangas.totalCount > 0;
  return false;
}

/// Non-empty library tabs, hidden ones only when showHiddenCategories is enabled; an empty Default is dropped unless it is the only tab.
/// The edit screen uses the full category list so hidden categories can still be restored.
@riverpod
AsyncValue<List<CategoryDto>?> visibleCategoryList(Ref ref) {
  final categoryList = ref.watch(nonZeroCategoryListProvider);
  final showHidden = ref.watch(showHiddenCategoriesProvider).ifNull(false);
  final defaultId = ref.watch(settledDefaultCategoryIdProvider);
  final offline =
      ref.watch(viewOfflineNowProvider) || ref.watch(serverUnreachableProvider);
  return categoryList.copyWithData((_) {
    final visible = categoryList.value
        ?.where((element) => showHidden || !element.isHidden)
        .toList();
    if (offline || defaultId == null || visible == null) return visible;
    final others = visible.where((c) => c.id != defaultId).toList();
    if (others.isEmpty) return visible;
    final defaultCategory = visible.where((c) => c.id == defaultId);
    final defaultEmpty =
        defaultCategory.isNotEmpty &&
        !_holdsSeries(ref, defaultCategory.first);
    return defaultEmpty ? others : visible;
  });
}

/// Shown tabs; while filtering or searching, empty categories are dropped.
@riverpod
AsyncValue<List<CategoryDto>?> libraryShownCategoryList(Ref ref) {
  final base = ref.watch(visibleCategoryListProvider);
  if (ref.watch(showEmptyCategoriesSearchProvider).ifNull(false)) return base;
  final searching =
      (ref.watch(libraryQueryDebouncedProvider)?.trim()).isNotBlank;
  if (!searching &&
      (ref.watch(useCategoryLibraryOptionsProvider) ||
          ref.watch(libraryFilterActiveCountProvider) == 0)) {
    return base;
  }
  final activeId = !searching
      ? null
      : libraryShowsAllCategorySections(ref)
      ? ref.watch(libraryVisibleSectionProvider)
      : ref.watch(libraryActiveCategoryProvider);
  return base.copyWithData((list) {
    if (list.isBlank) return list;
    final shown = list!
        .where((category) {
          if (activeId != null && category.id == activeId) return true;
          final filtered = ref
              .watch(
                categoryMangaListWithQueryAndFilterProvider(
                  categoryId: category.id,
                ),
              )
              .value;
          return filtered == null || filtered.isNotEmpty;
        })
        .toList();
    if (shown.isNotEmpty) return shown;
    final defaultId = ref.watch(settledDefaultCategoryIdProvider);
    final fallback = list.where((category) => category.id == defaultId);
    return fallback.isNotEmpty ? fallback.toList() : list.sublist(0, 1);
  });
}
