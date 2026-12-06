// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/offline_reconciler.dart';
import 'package:tsumiru/src/features/offline/data/reconcile_types.dart';
import '../../../../helpers/offline_test_db.dart';

void main() {
  late OfflineDatabase db;
  setUp(() => db = testOfflineDatabase());
  tearDown(() => db.close());

  Future<void> seedChapter(
    int id,
    int idx, {
    bool read = false,
    bool serverDl = true,
    OfflineDeviceState dev = OfflineDeviceState.none,
    int bytes = 10,
    DateTime? downloadedAt,
    bool pinned = false,
  }) async {
    await db.upsertChapterMetadata(
      id: id,
      mangaId: 1,
      name: 'c$id',
      chapterIndex: idx,
      isRead: read,
      lastPageRead: 0,
      isBookmarked: false,
      serverIsDownloaded: serverDl,
      pageCount: 1,
      updatedAt: DateTime(2026),
    );
    if (dev != OfflineDeviceState.none) {
      await db.setChapterDeviceState(
        id,
        dev,
        bytes: bytes,
        downloadedAt: downloadedAt ?? DateTime(2026, 1, 1),
      );
    }
    if (pinned) await db.setChapterPinned(id, true);
  }

  // ── base brief tests ────────────────────────────────────────────────────────

  test(
    'downloads desired-but-missing on-server chapters; skips not-on-server',
    () async {
      await db.upsertMangaMetadata(
        id: 1,
        title: 'M',
        updatedAt: DateTime(2026),
      );
      await db.setKeepRule(1, OfflineKeepRule.allUnread, 3);
      await seedChapter(1, 1, read: false, serverDl: true);
      await seedChapter(2, 2, read: false, serverDl: false); // unsatisfiable
      final downloaded = <int>[];
      final evicted = <int>[];
      final r = await OfflineReconciler(
        db: db,
        nets: SafetyNetConfig.off,
        onDownload: (id) async => downloaded.add(id),
        onEvict: (id) async => evicted.add(id),
        now: DateTime(2026, 3, 1),
      ).reconcileManga(1);
      expect(downloaded, [1]); // ch1 desired + on server
      expect(evicted, isEmpty);
      expect(r.toDownload, {1});
    },
  );

  test(
    'exhausted server retries fail the pending generation and preserve completed copies',
    () async {
      await db.upsertMangaMetadata(
        id: 1,
        title: 'M',
        updatedAt: DateTime(2026),
      );
      await db.setKeepRule(1, OfflineKeepRule.all, 3);
      await seedChapter(1, 1, serverDl: false);
      await seedChapter(
        2,
        2,
        serverDl: false,
        dev: OfflineDeviceState.downloaded,
      );
      await db.bumpChapterGeneration(1);
      for (var attempt = 0; attempt < 5; attempt++) {
        await db.incrementServerFetchAttempts(1);
        await db.incrementServerFetchAttempts(2);
      }
      final before = (await db.chapterById(1))!;
      final server = <int>{};
      final device = <int>[];
      await OfflineReconciler(
        db: db,
        nets: SafetyNetConfig.off,
        onDownload: (id) async => device.add(id),
        onEvict: (_) async {},
        now: DateTime(2026),
        onServerDownload: (ids) async => server.addAll(ids),
      ).reconcileManga(1);
      final failed = (await db.chapterById(1))!;
      expect(failed.deviceState, OfflineDeviceState.error);
      expect(failed.downloadGeneration, before.downloadGeneration);
      expect(failed.serverFetchAttempts, 5);
      expect(
        (await db.chapterById(2))!.deviceState,
        OfflineDeviceState.downloaded,
      );
      expect(server, isEmpty);
      expect(device, isEmpty);
    },
  );

  test('evicts a downloaded chapter no longer desired', () async {
    await db.upsertMangaMetadata(id: 1, title: 'M', updatedAt: DateTime(2026));
    await db.setKeepRule(1, OfflineKeepRule.allUnread, 3);
    await seedChapter(
      1,
      1,
      read: true,
      dev: OfflineDeviceState.downloaded,
    ); // read -> not desired
    final downloaded = <int>[];
    final evicted = <int>[];
    await OfflineReconciler(
      db: db,
      nets: SafetyNetConfig.off,
      onDownload: (id) async => downloaded.add(id),
      onEvict: (id) async => evicted.add(id),
      now: DateTime(2026, 3, 1),
    ).reconcileManga(1);
    expect(evicted, [1]);
    expect(downloaded, isEmpty);
  });

  // ── RC6: orphaned chapters are evicted ──────────────────────────────────────

  // ── RC5: convergence under storage cap ──────────────────────────────────────

  // ── RC5: convergence under storage cap ──────────────────────────────────────

  // ── preview: plan without the download lock ────────────────────────────────

  OfflineReconciler previewer({bool server = true}) => OfflineReconciler(
    db: db,
    nets: SafetyNetConfig.off,
    onDownload: (_) async => fail('a preview must not queue'),
    onEvict: (_) async => fail('a preview must not evict'),
    now: DateTime(2026, 3, 1),
    onServerDownload: server
        ? (_) async => fail('a preview must not ask the server')
        : null,
  );

  test('a preview of a settled manga is idle', () async {
    await db.upsertMangaMetadata(id: 1, title: 'M', updatedAt: DateTime(2026));
    await db.setKeepRule(1, OfflineKeepRule.allUnread, 3);
    await seedChapter(1, 1, dev: OfflineDeviceState.downloaded);
    await seedChapter(2, 2, read: true);

    final preview = await previewer().preview(1);

    expect(preview.effective, isFalse);
    expect(preview.pending, isFalse);
  });

  test('a queued chapter is pending, not new work', () async {
    await db.upsertMangaMetadata(id: 1, title: 'M', updatedAt: DateTime(2026));
    await db.setKeepRule(1, OfflineKeepRule.allUnread, 3);
    await seedChapter(1, 1, dev: OfflineDeviceState.queued);
    await seedChapter(2, 2, dev: OfflineDeviceState.downloading);

    final preview = await previewer().preview(1);

    expect(preview.effective, isFalse, reason: 'queueChapter is a no-op');
    expect(preview.pending, isTrue);
  });

  test('a preview sees each kind of change', () async {
    await db.upsertMangaMetadata(id: 1, title: 'M', updatedAt: DateTime(2026));
    await db.setKeepRule(1, OfflineKeepRule.allUnread, 3);
    await seedChapter(1, 1);
    expect(
      (await previewer().preview(1)).effective,
      isTrue,
      reason: 'a wanted chapter to queue',
    );

    await db.setChapterDeviceState(1, OfflineDeviceState.downloaded);
    await db.upsertChapterMetadata(
      id: 1,
      mangaId: 1,
      name: 'c1',
      chapterIndex: 1,
      isRead: true,
      lastPageRead: 0,
      isBookmarked: false,
      serverIsDownloaded: true,
      pageCount: 1,
      updatedAt: DateTime(2026),
    );
    expect(
      (await previewer().preview(1)).effective,
      isTrue,
      reason: 'a read copy to evict',
    );

    await seedChapter(2, 2, serverDl: false);
    expect(
      (await previewer().preview(1)).effective,
      isTrue,
      reason: 'a server copy to ask for',
    );
  });

  test('a preview writes nothing, even when a locked run would', () async {
    await db.upsertMangaMetadata(id: 1, title: 'M', updatedAt: DateTime(2026));
    await db.setKeepRule(1, OfflineKeepRule.all, 3);
    await seedChapter(1, 1, serverDl: false);
    await seedChapter(2, 2);
    for (var attempt = 0; attempt < 5; attempt++) {
      await db.incrementServerFetchAttempts(1);
    }
    await db.incrementServerFetchAttempts(2);

    final preview = await previewer().preview(1);

    expect(preview.effective, isTrue);
    final giveUp = (await db.chapterById(1))!;
    expect(giveUp.deviceState, OfflineDeviceState.none);
    expect(giveUp.serverFetchAttempts, 5);
    expect((await db.chapterById(2))!.serverFetchAttempts, 1);
  });

  test('only a retry reset is still work', () async {
    await db.upsertMangaMetadata(id: 1, title: 'M', updatedAt: DateTime(2026));
    await db.setKeepRule(1, OfflineKeepRule.allUnread, 3);
    await seedChapter(1, 1, dev: OfflineDeviceState.downloaded);
    await db.incrementServerFetchAttempts(1);

    expect((await previewer().preview(1)).effective, isTrue);
    await previewer().reconcileManga(1);
    expect((await db.chapterById(1))!.serverFetchAttempts, 0);
    expect(
      (await previewer().preview(1)).effective,
      isFalse,
      reason: 'a locked run converges',
    );
  });

  test('a launch-shaped preview ignores server-only work', () async {
    await db.upsertMangaMetadata(id: 1, title: 'M', updatedAt: DateTime(2026));
    await db.setKeepRule(1, OfflineKeepRule.all, 3);
    await seedChapter(1, 1, serverDl: false);

    expect((await previewer(server: false).preview(1)).effective, isFalse);
  });

  test(
    'a preview of rows read in a batch decides as one that reads them',
    () async {
      await db.upsertMangaMetadata(
        id: 1,
        title: 'M',
        updatedAt: DateTime(2026),
      );
      await db.setKeepRule(1, OfflineKeepRule.allUnread, 3);
      await seedChapter(1, 1, dev: OfflineDeviceState.downloaded);
      await seedChapter(2, 2, read: true);

      Future<void> expectSame(String reason) async {
        final read = await previewer().preview(1);
        final manga = (await db.libraryManga()).single;
        final chapters = await db.chaptersForMangas([1]);
        final loaded = previewer().previewLoaded(manga, chapters[1]!);
        expect(
          (loaded.effective, loaded.pending),
          (read.effective, read.pending),
          reason: reason,
        );
      }

      await expectSame('settled');
      await seedChapter(3, 3);
      await expectSame('a wanted chapter to queue');
      await db.setChapterDeviceState(3, OfflineDeviceState.queued);
      await expectSame('a queued chapter');
    },
  );

  test(
    'chapters read for several series keep their series and order',
    () async {
      await seedChapter(2, 1);
      await seedChapter(1, 0);
      await db.upsertChapterMetadata(
        id: 9,
        mangaId: 2,
        name: 'other',
        chapterIndex: 0,
        isRead: false,
        lastPageRead: 0,
        isBookmarked: false,
        serverIsDownloaded: true,
        pageCount: 1,
        updatedAt: DateTime(2026),
      );

      final byManga = await db.chaptersForMangas([1, 2, 3]);

      expect([for (final c in byManga[1]!) c.id], [1, 2]);
      expect([for (final c in byManga[2]!) c.id], [9]);
      expect(byManga[3], isEmpty);
    },
  );
}
