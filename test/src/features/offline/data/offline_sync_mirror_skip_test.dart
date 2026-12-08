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

  // Marks the row behind every writer's back, so only a mirror write shows.
  Future<void> touch(int id) => db.customStatement(
    "UPDATE offline_mangas SET title = 'local' WHERE id = ?",
    [id],
  );

  test(
    'ages the server computes per request do not count as a change',
    () async {
      final sync = OfflineSync(db);
      await sync.syncManga(_manga(1, age: '1000'), fetchedAtGen: 0);
      await touch(1);

      expect(
        await sync.syncManga(_manga(1, age: '61000'), fetchedAtGen: 0),
        isFalse,
      );
      expect(await titleOf(1), 'local');
    },
  );

  test('the same values are not written again', () async {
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

  test('the memory survives a restart, and follows the catalogue', () async {
    await OfflineSync(db).syncManga(_manga(1), fetchedAtGen: 3);
    await touch(1);

    // A new process starts its generations over and has new sync instances.
    expect(
      await OfflineSync(db).syncManga(_manga(1), fetchedAtGen: 0),
      isFalse,
    );
    expect(await titleOf(1), 'local');

    final other = testOfflineDatabase();
    addTearDown(other.close);
    expect(
      await OfflineSync(other).syncManga(_manga(1), fetchedAtGen: 0),
      isTrue,
    );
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

  test('an acknowledgement of another series is not a change', () async {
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

  test('a cleared catalog is mirrored again', () async {
    final sync = OfflineSync(db);
    await sync.syncManga(_manga(1), fetchedAtGen: 0);
    await db.delete(db.offlineMangas).go();

    expect(await sync.syncManga(_manga(1), fetchedAtGen: 0), isTrue);
    expect(await titleOf(1), 'Server title');
  });

  group('another write to the series is mirrored over', () {
    late OfflineSync sync;
    setUp(() async {
      sync = OfflineSync(db);
      await sync.syncManga(_manga(1), fetchedAtGen: 0);
    });

    Future<void> expectWrittenAgain() async {
      await touch(1);
      expect(await sync.syncManga(_manga(1), fetchedAtGen: 0), isTrue);
      expect(await titleOf(1), 'Server title');
    }

    test('a local meta edit', () async {
      await db.updateMangaMetaValue(mangaId: 1, key: 'k', value: 'v');
      await expectWrittenAgain();
    });

    test('a removal from the library', () async {
      await db.markNotInLibrary({});
      await expectWrittenAgain();
    });

    test('a restored library timestamp', () async {
      await db.markNotInLibrary({});
      await sync.syncManga(_manga(1), fetchedAtGen: 0);
      await db.customStatement(
        'UPDATE offline_mangas SET in_library_at = ? WHERE id = 1',
        [kLibraryRemovedSentinel],
      );
      await db.restoreLibraryTimestamps({1: '1699000000000'});
      await expectWrittenAgain();
    });

    test('a category the server removed', () async {
      await db
          .into(db.offlineMangaCategories)
          .insert(
            OfflineMangaCategoriesCompanion.insert(mangaId: 1, categoryId: 5),
          );
      await db.pruneRemovedCategories({});
      await expectWrittenAgain();
    });

    test('a key from another key version', () async {
      await db.customStatement(
        "UPDATE offline_mangas SET mirror_key = substr(mirror_key, 3) "
        'WHERE id = 1',
      );
      await expectWrittenAgain();
    });
  });

  test('a library run reads the catalogue once and decides the same', () async {
    final sync = OfflineSync(db);
    await sync.syncManga(_manga(1), fetchedAtGen: 0);
    await acknowledgeRead(20, 2);
    await touch(1);

    final known = await sync.mirrorState();
    expect(known.unaligned, {2});
    expect(
      await sync.syncManga(_manga(1), fetchedAtGen: 1, known: known),
      isFalse,
    );
    expect(
      await sync.syncManga(_manga(2), fetchedAtGen: 1, known: known),
      isTrue,
    );
  });
}
