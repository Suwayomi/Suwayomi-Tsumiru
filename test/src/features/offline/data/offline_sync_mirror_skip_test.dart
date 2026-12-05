// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// ignore_for_file: prefer_const_constructors

import 'package:drift/drift.dart' show Value;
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

  // Marks the row so a later write is visible.
  Future<void> touch(int id) =>
      db.upsertMangaMetadata(id: id, title: 'local', updatedAt: DateTime(2026));

  test('ages the server computes per request do not count as a change',
      () async {
    final sync = OfflineSync(db);
    await sync.syncManga(_manga(1, age: '1000'), fetchedAtGen: 0);
    await touch(1);

    expect(
      await sync.syncManga(_manga(1, age: '61000'), fetchedAtGen: 0),
      isFalse,
    );
    expect(await titleOf(1), 'local');
  });

  test('the same aggregate at the same generation is not written again',
      () async {
    final sync = OfflineSync(db);
    expect(await sync.syncManga(_manga(1), fetchedAtGen: 0), isTrue);
    await touch(1);

    expect(await sync.syncManga(_manga(1), fetchedAtGen: 0), isFalse);
    expect(await titleOf(1), 'local', reason: 'skipped, so nothing written');

    expect(
      await sync.syncManga(_manga(1, title: 'Renamed'), fetchedAtGen: 0),
      isTrue,
    );
    expect(await titleOf(1), 'Renamed');
  });

  // Acknowledges a read state of a new chapter of [mangaId]; advances the generation.
  Future<void> acknowledgeRead(int chapterId, int mangaId) async {
    await db
        .into(db.offlineChapters)
        .insert(
          OfflineChaptersCompanion.insert(
            id: Value(chapterId),
            mangaId: mangaId,
            name: 'Chapter',
            chapterIndex: 1,
            updatedAt: DateTime.utc(2026),
            isRead: const Value(true),
            readStateDirty: const Value(true),
          ),
        );
    await db.clearReadStateDirtyIfUnchanged(chapterId, isRead: true);
  }

  test('a newer generation without acknowledgements of the series is skipped',
      () async {
    final sync = OfflineSync(db);
    await sync.syncManga(_manga(1), fetchedAtGen: 0);
    await acknowledgeRead(10, 2);
    await touch(1);

    expect(await sync.syncManga(_manga(1), fetchedAtGen: 1), isFalse);
    expect(await titleOf(1), 'local');
  });

  test('an acknowledgement of the series writes it again', () async {
    final sync = OfflineSync(db);
    await sync.syncManga(_manga(1), fetchedAtGen: 0);
    await acknowledgeRead(10, 1);
    await touch(1);

    expect(await sync.syncManga(_manga(1), fetchedAtGen: 1), isTrue);
    expect(await titleOf(1), 'Server title');

    await touch(1);
    expect(
      await sync.syncManga(_manga(1), fetchedAtGen: 1),
      isFalse,
      reason: 'that acknowledgement is now aligned',
    );
  });

  test('an older generation is written', () async {
    final sync = OfflineSync(db);
    await sync.syncManga(_manga(1), fetchedAtGen: 1);
    await touch(1);

    expect(await sync.syncManga(_manga(1), fetchedAtGen: 0), isTrue);
    expect(await titleOf(1), 'Server title');
  });

  test('a cleared catalog is mirrored again', () async {
    final sync = OfflineSync(db);
    await sync.syncManga(_manga(1), fetchedAtGen: 0);
    await db.delete(db.offlineMangas).go();

    await sync.forgetMissingMirrors();
    expect(await sync.syncManga(_manga(1), fetchedAtGen: 0), isTrue);
    expect(await titleOf(1), 'Server title');
  });

  test('the memory follows the catalogue, not the sync instance', () async {
    await OfflineSync(db).syncManga(_manga(1), fetchedAtGen: 0);
    expect(
      await OfflineSync(db).syncManga(_manga(1), fetchedAtGen: 0),
      isFalse,
      reason: 'providers recreate sync instances between refetches',
    );

    final other = testOfflineDatabase();
    addTearDown(other.close);
    expect(
      await OfflineSync(other).syncManga(_manga(1), fetchedAtGen: 0),
      isTrue,
    );
  });
}
