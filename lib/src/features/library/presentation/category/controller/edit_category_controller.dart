// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart' show Provider;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../features/offline/data/offline_read_fallback.dart';
import '../../../../../features/offline/data/offline_repository.dart';
import '../../../../../features/offline/data/server_reachability.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/network/graphql_errors.dart';
import '../../../data/category_repository.dart';
import '../../../data/default_category.dart';
import '../../../data/startup_handoff.dart';
import '../../../domain/category/category_model.dart';
import '../../library/controller/category_library_options.dart';
import '../../library/controller/library_controller.dart';
import '../../library/controller/library_grouping.dart';
import '../../library/controller/library_manga_list.dart'
    show librarySnapshotsFor;

part 'edit_category_controller.g.dart';

/// One per session container, so a new account starts without a claim.
final categoryStartupHandoffProvider =
    Provider<StartupHandoff<List<CategoryDto>?>>(
      (ref) => StartupHandoff<List<CategoryDto>?>(),
    );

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
    final snapshots = librarySnapshotsFor(ref);
    final handoff = ref.read(categoryStartupHandoffProvider);
    // A fetch handed over from the cold-start build is this build's answer.
    final offered = viewOffline ? null : handoff.take(categoryRepository);
    if (viewOffline) handoff.discard();
    // The list does not depend on the default id (only the offline fallback
    // does), so request it alongside that lookup's round trips. Offline-first
    // reads may never fetch, so they keep requesting lazily.
    final eagerFetch = viewOffline
        ? null
        : (offered?.future ?? categoryRepository.getCategoryList());
    // Errors still reach fetch(); this only stops an unused failure surfacing as uncaught.
    eagerFetch?.ignore();
    // The library tabs need the categories before any list shows, so the
    // first build of a session shows the last ones while the server answers.
    if (eagerFetch != null &&
        offered == null &&
        snapshots != null &&
        handoff.claimColdStart()) {
      var settled = false;
      final answered = eagerFetch
          .then((_) => null, onError: (Object _) => null)
          .whenComplete(() => settled = true);
      final snapshot = await Future.any<List<CategoryDto>?>([
        snapshots.store.readCategories(snapshots.scope),
        answered,
      ]);
      if (!ref.mounted) return null;
      if (!settled && snapshot != null && snapshot.isNotEmpty) {
        handoff.offer(categoryRepository, eagerFetch);
        unawaited(
          eagerFetch.then((_) {}, onError: (Object _) {}).whenComplete(() {
            if (ref.mounted && handoff.isOffered(eagerFetch)) {
              ref.invalidateSelf();
            }
          }),
        );
        // Snapshots are echoes too and must not be mirrored.
        servedFromCatalog = true;
        return result = snapshot;
      }
    }
    defaultId = await defaultIdFuture.catchError((Object _) => null);
    result = await categoriesWithOfflineFallback(
      fetch: () => eagerFetch ?? categoryRepository.getCategoryList(),
      db: offlineDb,
      offlineEnabled: offlineDb != null,
      offlineFirst: viewOffline,
      defaultCategoryId: defaultId,
      onCatalogServe: () => servedFromCatalog = true,
    );
    final fresh = result;
    if (fresh != null && !servedFromCatalog) {
      snapshots?.store.scheduleCategoriesWrite(snapshots.scope, fresh);
    }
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
    final response = await AsyncValue.guard(
      () => ref
          .read(categoryRepositoryProvider)
          .deleteCategory(categoryId: categoryId),
    );
    ref.invalidateSelf();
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
          (element) => element.id == defaultId || element.mangas.totalCount > 0,
        )
        .toList(),
  );
}

/// Non-empty library tabs, including hidden categories only when showHiddenCategories is enabled.
/// The edit screen uses the full category list so hidden categories can still be restored.
@riverpod
AsyncValue<List<CategoryDto>?> visibleCategoryList(Ref ref) {
  final categoryList = ref.watch(nonZeroCategoryListProvider);
  final showHidden = ref.watch(showHiddenCategoriesProvider).ifNull(false);
  return categoryList.copyWithData(
    (_) => categoryList.value
        ?.where((element) => showHidden || !element.isHidden)
        .toList(),
  );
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
