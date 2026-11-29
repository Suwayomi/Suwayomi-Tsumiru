// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import '../../manga_book/domain/manga/manga_model.dart';
import 'library_snapshot_store_stub.dart'
    if (dart.library.io) 'library_snapshot_store_io.dart'
    as platform;

/// Bump when a snapshot written by an older build must no longer be shown.
const kLibrarySnapshotVersion = 1;

/// The last library list the server returned, shown at cold start while the
/// next fetch runs. Never mirrored into the offline catalog.
abstract class LibrarySnapshotStore {
  /// Null when nothing was saved for [scope] or the file cannot be read.
  Future<List<MangaDto>?> read(String scope);

  /// Coalesces bursts of library refreshes into one background write.
  void scheduleWrite(String scope, List<MangaDto> mangas);

  /// Deletes the saved list: it holds titles of the account that just left.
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

String encodeLibrarySnapshot(String scope, List<MangaDto> mangas) => jsonEncode({
  'version': kLibrarySnapshotVersion,
  'scope': scope,
  'mangas': [for (final manga in mangas) manga.toJson()],
});

/// Null for another account or server, another format, or unreadable content.
List<MangaDto>? decodeLibrarySnapshot(String raw, String scope) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic> ||
        decoded['version'] != kLibrarySnapshotVersion ||
        decoded['scope'] != scope) {
      return null;
    }
    return [
      for (final manga in decoded['mangas'] as List)
        MangaDto.fromJson(manga as Map<String, dynamic>),
    ];
  } catch (_) {
    return null;
  }
}
