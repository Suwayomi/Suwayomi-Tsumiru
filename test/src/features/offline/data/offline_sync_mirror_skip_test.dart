// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// ignore_for_file: prefer_const_constructors

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/offline_sync.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';

import '../../../../helpers/offline_test_db.dart';

Fragment$MangaDto _manga(int id, {String title = 'Server title', String? age}) =>
    Fragment$MangaDto(
      id: id,
      age: age,
      chaptersAge: age,
      title: title,
      chapters: Fragment$MangaDto$chapters(totalCount: 0),
      genre: const [],
      initialized: true,
      meta: const [],
      source: null,
      sourceId: '1',
      status: Enum$MangaStatus.ONGOING,
      categories: Fragment$MangaDto$categories(nodes: const []),
      trackRecords: Fragment$MangaDto$trackRecords(nodes: const []),
      updateStrategy: Enum$UpdateStrategy.ALWAYS_UPDATE,
      url: '',
      user: Fragment$MangaDto$user(
        bookmarkCount: 0,
        downloadCount: 0,
        inLibrary: true,
        inLibraryAt: '1699000000000',
        unreadCount: 0,
      ),
    );

void main() {
  late OfflineDatabase db;
  setUp(() => db = testOfflineDatabase());
  tearDown(() => db.close());

  Future<String?> titleOf(int id) async => (await db.mangaById(id))?.title;

  test('after clearing offline data, syncing restores the series', () async {
    final sync = OfflineSync(db);
    await sync.syncManga(_manga(1), fetchedAtGen: 0);
    await db.delete(db.offlineMangas).go();

    expect(await sync.syncManga(_manga(1), fetchedAtGen: 0), isTrue);
    expect(await titleOf(1), 'Server title');
  });

}
