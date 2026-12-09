// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:collection/collection.dart';

import '../manga/manga_model.dart';

final class SortedIds<T extends Comparable<Object>> {
  SortedIds(Iterable<T> values)
    : values = List.unmodifiable([...values]..sort());

  const SortedIds.sorted(this.values);

  final List<T> values;

  @override
  bool operator ==(Object other) =>
      other is SortedIds<T> && _equality.equals(values, other.values);

  @override
  int get hashCode => _equality.hash(values);

  static const _equality = ListEquality<Object>();
}

/// Structural equality lets the screen detect filter changes between builds.
typedef UpdatesFilter = ({
  bool? downloaded,
  bool? unread,
  bool? started,
  bool? bookmarked,
  SortedIds<String> categoriesInclude,
  SortedIds<String> categoriesExclude,
  SortedIds<int>? mangaIdsInclude,
  SortedIds<int>? mangaIdsExclude,
});

const UpdatesFilter kNoUpdatesFilter = (
  downloaded: null,
  unread: null,
  started: null,
  bookmarked: null,
  categoriesInclude: SortedIds<String>.sorted(<String>[]),
  categoriesExclude: SortedIds<String>.sorted(<String>[]),
  mangaIdsInclude: null,
  mangaIdsExclude: null,
);

/// Null means no constraint; an empty include matches nothing.
({SortedIds<int>? mangaIdsInclude, SortedIds<int>? mangaIdsExclude})
resolveUpdatesCategoryMangaIds(
  List<MangaDto> library, {
  required Set<String> include,
  required Set<String> exclude,
  required int defaultCategoryId,
}) {
  if (include.isEmpty && exclude.isEmpty) {
    return (mangaIdsInclude: null, mangaIdsExclude: null);
  }
  final includeIds = <int>[];
  final excludeIds = <int>[];
  for (final manga in library) {
    final ids = mangaCategoryIds(manga, defaultCategoryId).map((id) => '$id').toSet();
    if (include.isNotEmpty && ids.intersection(include).isNotEmpty) {
      includeIds.add(manga.id);
    }
    if (exclude.isNotEmpty && ids.intersection(exclude).isNotEmpty) {
      excludeIds.add(manga.id);
    }
  }
  return (
    mangaIdsInclude: include.isEmpty ? null : SortedIds(includeIds),
    mangaIdsExclude: exclude.isEmpty ? null : SortedIds(excludeIds),
  );
}
