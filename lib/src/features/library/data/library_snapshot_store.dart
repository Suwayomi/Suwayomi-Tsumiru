// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import '../../manga_book/domain/manga/manga_model.dart';
import '../domain/category/category_model.dart';
import 'library_snapshot_store_stub.dart'
    if (dart.library.io) 'library_snapshot_store_io.dart'
    as platform;

/// Bump when a snapshot written by an older build must no longer be shown.
const kLibrarySnapshotVersion = 1;

/// The last library list and categories the server returned, shown at cold
/// start while the next fetch runs. Never mirrored into the offline catalog.
abstract class LibrarySnapshotStore {
  /// Null when nothing was saved for [scope] or the file cannot be read.
  Future<List<MangaDto>?> read(String scope);

  /// Coalesces bursts of library refreshes into one background write.
  void scheduleWrite(String scope, List<MangaDto> mangas);

  /// Null when nothing was saved for [scope] or the file cannot be read.
  Future<List<CategoryDto>?> readCategories(String scope);

  void scheduleCategoriesWrite(String scope, List<CategoryDto> categories);

  /// Deletes the saved lists: they hold titles of the account that just left.
  Future<void> clear();
}

/// Equal except for `age` and `chaptersAge`, which the server recomputes on
/// every request; comparing them would rewrite the snapshot on every refresh.
bool sameLibrarySnapshot(List<MangaDto> a, List<MangaDto> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (b[i].copyWith(age: a[i].age, chaptersAge: a[i].chaptersAge) != a[i]) {
      return false;
    }
  }
  return true;
}

/// Null where the platform has no file storage (web).
final librarySnapshotStoreProvider = Provider<LibrarySnapshotStore?>(
  (ref) => platform.createLibrarySnapshotStore(),
);

String _encode<T>(
  String scope,
  List<T> items,
  Map<String, dynamic> Function(T item) toJson,
) => jsonEncode({
  'version': kLibrarySnapshotVersion,
  'scope': scope,
  'items': [for (final item in items) toJson(item)],
});

/// Null for another account or server, another format, or unreadable content.
List<T>? _decode<T>(
  String raw,
  String scope,
  T Function(Map<String, dynamic> json) fromJson,
) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic> ||
        decoded['version'] != kLibrarySnapshotVersion ||
        decoded['scope'] != scope) {
      return null;
    }
    return [
      for (final item in decoded['items'] as List)
        fromJson(item as Map<String, dynamic>),
    ];
  } catch (_) {
    return null;
  }
}

String encodeLibrarySnapshot(String scope, List<MangaDto> mangas) =>
    _encode(scope, mangas, (manga) => manga.toJson());

List<MangaDto>? decodeLibrarySnapshot(String raw, String scope) =>
    _decode(raw, scope, MangaDto.fromJson);

String encodeCategorySnapshot(String scope, List<CategoryDto> categories) =>
    _encode(scope, categories, (category) => category.toJson());

List<CategoryDto>? decodeCategorySnapshot(String raw, String scope) =>
    _decode(raw, scope, CategoryDto.fromJson);
