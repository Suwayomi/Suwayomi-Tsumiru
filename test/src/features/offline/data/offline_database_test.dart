// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:drift/drift.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';

import '../../../../helpers/offline_test_db.dart';

void main() {
  late OfflineDatabase db;

  setUp(() => db = testOfflineDatabase());
  tearDown(() => db.close());

  test('clearing offline data removes every downloaded series and category', () async {
    await db
        .into(db.offlineMangas)
        .insert(
          OfflineMangasCompanion.insert(
            id: const Value(117),
            title: 'Solo Leveling',
            updatedAt: DateTime.utc(2026),
          ),
        );
    await db
        .into(db.offlineChapters)
        .insert(
          OfflineChaptersCompanion.insert(
            id: const Value(2000),
            mangaId: 117,
            name: 'Chapter 79',
            chapterIndex: 79,
            updatedAt: DateTime.utc(2026),
          ),
        );
    await db
        .into(db.offlineCategories)
        .insert(
          const OfflineCategoriesCompanion(
            id: Value(1),
            name: Value('Reading'),
            sortOrder: Value(0),
          ),
        );
    await db
        .into(db.offlineMangaCategories)
        .insert(
          const OfflineMangaCategoriesCompanion(
            mangaId: Value(117),
            categoryId: Value(1),
          ),
        );
    await db
        .into(db.offlinePages)
        .insert(
          OfflinePagesCompanion.insert(
            chapterId: 2000,
            pageIndex: 0,
            relativePath: '117/2000/000.jpg',
          ),
        );

    expect(await db.hasCatalogData(), isTrue);
    await db.clearAll();

    expect(await db.hasCatalogData(), isFalse);
    expect(await db.select(db.offlineChapters).get(), isEmpty);
    expect(await db.select(db.offlineCategories).get(), isEmpty);
    expect(await db.select(db.offlineMangaCategories).get(), isEmpty);
    expect(await db.select(db.offlinePages).get(), isEmpty);
  });
}
