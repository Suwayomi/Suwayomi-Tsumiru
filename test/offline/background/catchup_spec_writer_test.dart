// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/offline/data/background/catchup_spec_writer.dart';
import 'package:tsumiru/src/features/offline/data/background/catchup_work_spec.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/offline_paths.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

import '../../helpers/offline_test_db.dart';

void main() {
  late SharedPreferences prefs;
  late Directory support;
  late OfflineDatabase db;
  late ProviderContainer container;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('catchup-spec-test');
    SharedPreferences.setMockInitialValues({
      DBKeys.offlineCatalogServerId.name: 'catalog',
    });
    prefs = await SharedPreferences.getInstance();
    await CatchupStateStore(prefs).setIdentityAuthorized(true);
    db = testOfflineDatabase();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        offlineDatabaseProvider.overrideWithValue(db),
        offlinePathsProvider.overrideWithValue(
          OfflinePaths('${support.path}/offline'),
        ),
        offlineEnabledProvider.overrideWith((ref) => true),
        offlineActiveProvider.overrideWith((ref) => true),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    try {
      await support.delete(recursive: true);
    } catch (_) {}
  });

  Future<void> manga(int id, {OfflineKeepRule? rule}) async {
    await db.upsertMangaMetadata(
      id: id,
      title: 'M$id',
      updatedAt: DateTime(2026),
    );
    if (rule != null) await db.setKeepRule(id, rule, 5);
  }

  Future<void> chapter(int id, int mangaId, int index) =>
      db.upsertChapterMetadata(
        id: id,
        mangaId: mangaId,
        name: 'c$id',
        chapterIndex: index,
        isRead: false,
        lastPageRead: 0,
        isBookmarked: false,
        serverIsDownloaded: true,
        pageCount: 2,
        updatedAt: DateTime(2026),
      );

  test('the spec lists what workers need from each chapter', () async {
    // A kept manga with a chapter in each relevant state, in reverse index
    // order so the spec's order follows the chapter index, not the id.
    await manga(1, rule: OfflineKeepRule.nUnread);
    for (final (id, index) in [(16, 0), (15, 1), (14, 2), (13, 3), (12, 4)]) {
      await chapter(id, 1, index);
    }
    await chapter(10, 1, 6);
    await chapter(11, 1, 5);
    await db.setChapterDeviceState(
      10,
      OfflineDeviceState.downloaded,
      bytes: 100,
    );
    await db.setChapterDeviceState(
      11,
      OfflineDeviceState.downloaded,
      bytes: 30,
    );
    await db.setChapterDeviceState(12, OfflineDeviceState.error);
    await db.setChapterPinned(13, true);
    await db.incrementServerFetchAttempts(14);
    await db.incrementServerFetchAttempts(14);
    await db.bumpChapterGeneration(15);
    await db.setChapterDeviceState(16, OfflineDeviceState.queued);
    // Not kept: counted in the used space, not listed.
    await manga(2);
    await chapter(20, 2, 0);
    await db.setChapterDeviceState(
      20,
      OfflineDeviceState.downloaded,
      bytes: 50,
    );
    // Removed from the library: neither counted nor listed.
    await manga(3, rule: OfflineKeepRule.nUnread);
    await chapter(30, 3, 0);
    await db.setChapterDeviceState(
      30,
      OfflineDeviceState.downloaded,
      bytes: 70,
    );
    await (db.update(db.offlineMangas)..where((t) => t.id.equals(3))).write(
      const OfflineMangasCompanion(inLibraryAt: Value(kLibraryRemovedSentinel)),
    );

    expect(await writeCatchupWorkSpec(container.read), isTrue);
    final spec = CatchupStateStore(prefs).readSpec()!;

    expect(spec.usedBytes, 180);
    expect(spec.manga.map((m) => m.mangaId), [1]);
    final kept = spec.manga.single;
    expect(kept.keepRule, OfflineKeepRule.nUnread);
    expect(kept.onDeviceChapterIds.toList(), [11, 10]);
    expect(kept.failedChapterIds, {12});
    expect(kept.pinnedChapterIds, {13});
    expect(kept.serverFetchAttempts, {14: 2});
    expect(kept.chapterGenerations, {15: 1});
    expect(spec.queuedChapters.map((c) => c.chapterId), [16]);
  });
}
