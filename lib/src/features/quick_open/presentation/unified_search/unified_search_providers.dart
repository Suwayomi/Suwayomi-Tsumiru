// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/legacy.dart';

import '../../../library/domain/library_search_query.dart';
import '../../../library/presentation/library/controller/library_manga_list.dart';
import '../../../manga_book/domain/manga/manga_model.dart';

const int kUnifiedSectionLimit = 6;

bool queryUsesOperator(String q) => LibrarySearchQuery.hasOperator(q);

typedef UnifiedSearchSource = ({String id, String name});

typedef UnifiedSearchRequest = ({String query, UnifiedSearchSource? source});

final unifiedSearchRequestProvider = StateProvider<UnifiedSearchRequest?>(
  (Ref ref) => null,
);

final unifiedSearchQueryProvider = StateProvider<String>((Ref ref) => '');

String sourceQueryText(String q) => LibrarySearchQuery.sourceText(q);

String sourceHandoffText(String q, {required bool includeLibrary}) =>
    includeLibrary ? sourceQueryText(q) : LibrarySearchQuery.plainText(q);

void closeUnifiedSearch(WidgetRef ref) =>
    ref.read(unifiedSearchRequestProvider.notifier).state = null;

void openUnifiedSearch(
  WidgetRef ref, {
  required String query,
  UnifiedSearchSource? source,
}) => ref.read(unifiedSearchRequestProvider.notifier).state = (
  query: query,
  source: source,
);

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

bool libraryMatchesQuery(MangaDto m, String query) =>
    queryUsesOperator(query) ? m.query(query) : titleMatchesQuery(m.title, query);

/// Plain words match titles only; metatag queries use the full library DSL.
final unifiedLibraryResultsForProvider = Provider.autoDispose
    .family<List<MangaDto>, String>((Ref ref, String query) {
      final library = ref.watch(libraryMangaListProvider).value ?? const [];
      return matchLibraryTitles<MangaDto>(
        library,
        query,
        libraryMatchesQuery,
      );
    });

final unifiedLibraryResultCountForProvider = Provider.autoDispose
    .family<int, String>((Ref ref, String query) {
      final library = ref.watch(libraryMangaListProvider).value ?? const [];
      return countLibraryTitles<MangaDto>(
        library,
        query,
        libraryMatchesQuery,
      );
    });

final unifiedLibraryResultsProvider = Provider<List<MangaDto>>(
  (Ref ref) => ref.watch(
    unifiedLibraryResultsForProvider(ref.watch(unifiedSearchQueryProvider)),
  ),
);
