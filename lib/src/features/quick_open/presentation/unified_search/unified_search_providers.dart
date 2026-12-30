// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/legacy.dart';

import '../../../../routes/navigation.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../library/domain/library_search_query.dart';
import '../../../library/presentation/library/controller/library_manga_list.dart';
import '../../../manga_book/domain/manga/manga_model.dart';
import '../../../settings/presentation/general/quick_search_toggle/quick_search_toggle_tile.dart';
import '../search_stack/search_stack_screen.dart';

const int kUnifiedSectionLimit = 6;

bool queryUsesOperator(String q) => LibrarySearchQuery.hasOperator(q);

/// Removes local metatag operators before sending plain text to a source search.
String plainQueryText(String q) => LibrarySearchQuery.plainText(q);

/// Source an overlay opened from a series page searches; null otherwise.
typedef UnifiedSearchSource = ({String id, String name});

final unifiedSearchQueryProvider = StateProvider<String>((Ref ref) => '');

final unifiedSearchSourceProvider = StateProvider<UnifiedSearchSource?>(
  (Ref ref) => null,
);

String sourceQueryText(String q) => LibrarySearchQuery.sourceText(q);

/// Shared with the Updates, Downloads and More search fields, so closing clears it too.
void closeUnifiedSearch(WidgetRef ref) {
  ref.read(quickOpenVisibleProvider.notifier).state = false;
  ref.read(unifiedSearchSourceProvider.notifier).state = null;
  ref.read(unifiedSearchQueryProvider.notifier).state = '';
}

/// With quick search off this falls back to global search for [plainName].
void openUnifiedSearch(
  BuildContext context,
  WidgetRef ref, {
  required String query,
  UnifiedSearchSource? source,
  required String plainName,
}) {
  if (!ref.read(quickSearchToggleProvider).ifNull()) {
    openGlobalSearch(context, query: plainName);
    return;
  }
  ref.read(unifiedSearchSourceProvider.notifier).state = source;
  ref.read(unifiedSearchQueryProvider.notifier).state = query;
  ref.read(quickOpenVisibleProvider.notifier).state = true;
}

List<T> matchLibraryTitles<T>(
  List<T> items,
  String query,
  bool Function(T item, String query) matches,
) {
  if (query.trim().isEmpty) return const [];
  final out = <T>[];
  for (final item in items) {
    if (matches(item, query)) {
      out.add(item);
      if (out.length >= kUnifiedSectionLimit) break;
    }
  }
  return out;
}

int countLibraryTitles<T>(
  List<T> items,
  String query,
  bool Function(T item, String query) matches,
) {
  if (query.trim().isEmpty) return 0;
  var count = 0;
  for (final item in items) {
    if (matches(item, query)) count++;
  }
  return count;
}

bool titleMatchesQuery(String title, String query) =>
    title.toLowerCase().contains(query.trim().toLowerCase());

/// Plain words match titles only; metatag queries use the full library DSL.
final unifiedLibraryResultsForProvider = Provider.autoDispose
    .family<List<MangaDto>, String>((Ref ref, String query) {
      final library = ref.watch(libraryMangaListProvider).value ?? const [];
      final useDsl = queryUsesOperator(query);
      return matchLibraryTitles<MangaDto>(
        library,
        query,
        (m, q) => useDsl ? m.query(q) : titleMatchesQuery(m.title, q),
      );
    });

final unifiedLibraryResultCountForProvider = Provider.autoDispose
    .family<int, String>((Ref ref, String query) {
      final library = ref.watch(libraryMangaListProvider).value ?? const [];
      final useDsl = queryUsesOperator(query);
      return countLibraryTitles<MangaDto>(
        library,
        query,
        (m, q) => useDsl ? m.query(q) : titleMatchesQuery(m.title, q),
      );
    });

final unifiedLibraryResultsProvider = Provider<List<MangaDto>>(
  (Ref ref) => ref.watch(
    unifiedLibraryResultsForProvider(ref.watch(unifiedSearchQueryProvider)),
  ),
);
