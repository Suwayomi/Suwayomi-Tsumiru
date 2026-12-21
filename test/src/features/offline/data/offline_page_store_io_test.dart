// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:tsumiru/src/features/offline/data/chapter_commit.dart';
import 'package:tsumiru/src/features/offline/data/chapter_manifest.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/offline_download_manager.dart';
import 'package:tsumiru/src/features/offline/data/offline_media_storage.dart';
import 'package:tsumiru/src/features/offline/data/offline_page_store.dart';
import 'package:tsumiru/src/features/offline/data/offline_page_store_io.dart';
import 'package:tsumiru/src/features/offline/data/offline_paths.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/offline/data/offline_storage_location.dart';
import 'package:tsumiru/src/features/offline/data/offline_storage_location_io.dart';

void main() {
  late Directory tmp;
  late IoOfflinePageStore store;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('offline_page_store_test');
    store = IoOfflinePageStore(OfflinePaths(tmp.path));
  });
  tearDown(() async {
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  test(
    'a page lands in staging, and only a commit makes it readable',
    () async {
      await store.beginChapter(
        552,
        2000,
        const ChapterManifest(generation: 0, indices: [0]),
      );
      final r = await store.writePage(552, 2000, 0, [1, 2, 3, 4], 'jpg');
      expect(r.relPath, '552/2000.part/000.jpg');
      expect(r.bytes, 4);

      // Nothing is visible under the chapter's real directory yet.
      expect(
        await Directory(p.join(tmp.path, '552', '2000')).exists(),
        isFalse,
      );

      final pages = await store.commitStaging(552, 2000);
      expect(pages!.single.relPath, '552/2000/000.jpg');
      final f = File(p.join(tmp.path, '552', '2000', '000.jpg'));
      expect(await f.exists(), isTrue);
      expect(await f.readAsBytes(), [1, 2, 3, 4]);
      expect(
        await Directory(p.join(tmp.path, '552', '2000.part')).exists(),
        isFalse,
        reason: 'staging became the final directory',
      );

      // An incomplete chapter never becomes partly visible.
      await store.beginChapter(
        552,
        2001,
        const ChapterManifest(generation: 0, indices: [0, 1]),
      );
      await store.writePage(552, 2001, 0, [1, 2], 'jpg');
      expect(await store.commitStaging(552, 2001), isNull);
      expect(
        await Directory(p.join(tmp.path, '552', '2001')).exists(),
        isFalse,
      );
    },
  );

  test(
    'a set-aside copy is restored, and a live chapter is never overwritten',
    () async {
      await store.beginChapter(
        9,
        905,
        const ChapterManifest(generation: 0, indices: [0]),
      );
      await store.writePage(9, 905, 0, [4, 5, 6], 'jpg');
      await store.commitStaging(9, 905);
      await Directory(
        p.join(tmp.path, '9', '905'),
      ).rename(p.join(tmp.path, '9', '905.superseded'));

      final found = await store.chaptersOnDisk();
      expect(found.single.hasFinal, isFalse);
      expect(found.single.hasSuperseded, isTrue);

      expect(await store.restoreSuperseded(9, 905), isTrue);
      expect(
        await File(p.join(tmp.path, '9', '905', '000.jpg')).readAsBytes(),
        [4, 5, 6],
      );
      expect(
        (await store.inspectCommitted(9, 905)).state,
        ChapterDirState.complete,
      );

      await store.beginChapter(
        9,
        906,
        const ChapterManifest(generation: 0, indices: [0]),
      );
      await store.writePage(9, 906, 0, [7], 'jpg');
      await store.commitStaging(9, 906);
      await Directory(
        p.join(tmp.path, '9', '906.superseded'),
      ).create(recursive: true);

      expect(await store.restoreSuperseded(9, 906), isFalse);
      expect(
        await File(p.join(tmp.path, '9', '906', '000.jpg')).readAsBytes(),
        [7],
      );
    },
  );

  test(
    'external media splits pages from internal files and sizes only top-level numeric manga dirs',
    () async {
      final internalRoot = p.join(tmp.path, 'user', '0', 'offline');
      final cardRoot = p.join(tmp.path, '9016-4EF8', 'offline');
      await Directory(internalRoot).create(recursive: true);
      await writeMediaMarker(cardRoot, 'card-1');
      await writeOfflineMediaConfig(
        internalRoot,
        OfflineMediaConfig(
          location: OfflineStorageLocation.sdCard,
          mediaRoot: cardRoot,
          mediaId: 'card-1',
          volumeUuid: '9016-4EF8',
          volumeLabel: 'SD card',
        ),
      );

      final accountBase = p.join(internalRoot, 'accounts', 'acct-a');
      final paths = resolveOfflinePaths(accountBase);
      expect(paths.baseDir, accountBase);
      expect(paths.mediaDir, p.join(cardRoot, 'accounts', 'acct-a'));
      expect(
        paths.absolute(paths.coverRel(42, 'jpg')),
        p.join(accountBase, 'covers', '42.jpg'),
      );
      expect(
        paths.absolute(paths.pageRel(42, 100, 0, 'webp')),
        p.join(cardRoot, 'accounts', 'acct-a', '42', '100', '000.webp'),
      );

      final splitStore = IoOfflinePageStore(paths);
      await splitStore.beginChapter(
        42,
        100,
        const ChapterManifest(generation: 1, indices: [0]),
      );
      await splitStore.writePage(42, 100, 0, List.filled(12, 7), 'webp');
      await splitStore.commitStaging(42, 100);
      expect((await splitStore.chaptersOnDisk()).single.chapterId, 100);

      // Unrelated files under a numeric ancestor path must not count towards media bytes.
      await File(p.join(internalRoot, 'catalog.sqlite')).writeAsBytes([1, 2, 3]);
      await File(
        p.join(paths.mediaDir, 'accounts', 'other', '9', '1', '000.jpg'),
      ).create(recursive: true);
      await File(
        p.join(paths.mediaDir, '42', '100.superseded', '000.webp'),
      ).create(recursive: true);
      await File(
        p.join(paths.mediaDir, '42', '100.superseded', '000.webp'),
      ).writeAsBytes(List.filled(50, 9));
      final bytes = await numericMangaTreeBytes(paths.mediaDir);
      final manifestLen = await File(
        p.join(paths.mediaDir, '42', '100', kChapterManifestName),
      ).length();
      expect(bytes, 12 + manifestLen);

      await splitStore.clearAll();
      expect(await Directory(p.join(paths.mediaDir, '42')).exists(), isFalse);
      expect(await File(p.join(internalRoot, 'catalog.sqlite')).exists(), isTrue);
    },
  );

  test(
    'missing card blocks recovery, repair, and deletes while preserving DB state',
    () async {
      final internalRoot = p.join(tmp.path, 'offline');
      final cardRoot = p.join(tmp.path, 'card', 'offline');
      await Directory(internalRoot).create(recursive: true);
      await writeMediaMarker(cardRoot, 'card-live');
      await writeOfflineMediaConfig(
        internalRoot,
        OfflineMediaConfig(
          location: OfflineStorageLocation.sdCard,
          mediaRoot: cardRoot,
          mediaId: 'card-live',
          volumeUuid: 'CARD-1',
          volumeLabel: 'SD card',
        ),
      );

      final paths = resolveOfflinePaths(internalRoot);
      final splitStore = IoOfflinePageStore(paths);
      final db = OfflineDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final now = DateTime(2026);
      await db.upsertMangaMetadata(id: 10, title: 'Series', updatedAt: now);
      await db.upsertChapterMetadata(
        id: 20,
        mangaId: 10,
        name: 'Ch 1',
        chapterIndex: 1,
        isRead: false,
        lastPageRead: 0,
        isBookmarked: false,
        serverIsDownloaded: true,
        pageCount: 1,
        updatedAt: now,
      );
      await db.commitDownloadedChapter(
        chapterId: 20,
        pages: [(pageIndex: 0, relPath: '10/20/000.jpg', bytes: 5)],
        downloadedAt: now,
      );

      // Simulate eject by deleting the card marker.
      await File(p.join(cardRoot, kMediaMarkerFileName)).delete();
      expect(await splitStore.isMediaAvailable(), isFalse);

      await recoverChaptersOnDisk(db: db, store: splitStore);
      await repairDownloadedChapterPages(
        db: db,
        store: splitStore,
        paths: paths,
        chapterId: 20,
      );
      final manager = OfflineDownloadManager(
        db: db,
        store: splitStore,
        fetchPageUrls: (_) async => const [],
        fetchBytes: (_) async => (bytes: const <int>[], ext: 'jpg'),
      );
      await manager.deleteChapter((await db.chapterById(20))!);

      final after = await db.chapterById(20);
      expect(after!.deviceState, OfflineDeviceState.downloaded);
      expect(await db.downloadedPageCount(20), 1);
      expect(
        classifyStorageWriteError(
          const FileSystemException('full', '/x', OSError('No space', 28)),
          internalRoot,
        ),
        'storage_missing',
      );
      await writeMediaMarker(cardRoot, 'card-live');
      expect(
        classifyStorageWriteError(
          const FileSystemException('full', '/x', OSError('No space', 28)),
          internalRoot,
        ),
        'storage_full',
      );
      expect(
        classifyStorageWriteError(
          const FileSystemException('ro', '/x', OSError('Read-only', 30)),
          internalRoot,
        ),
        'storage_readonly',
      );
    },
  );

  test(
    'switching storage clears downloads across catalogues, wipes destination leftovers, and keeps progress and keep rules',
    () async {
      final internalRoot = p.join(tmp.path, 'offline');
      final cardRoot = p.join(tmp.path, 'card', 'offline');
      await Directory(internalRoot).create(recursive: true);

      // Active catalogue at root.
      final now = DateTime(2026);
      final activeDb = OfflineDatabase(
        NativeDatabase(File(p.join(internalRoot, 'catalog.sqlite'))),
      );
      addTearDown(activeDb.close);
      await activeDb.upsertMangaMetadata(
        id: 1,
        title: 'Active',
        updatedAt: now,
      );
      await activeDb.setKeepRule(1, OfflineKeepRule.nUnread, 5);
      await activeDb.upsertChapterMetadata(
        id: 101,
        mangaId: 1,
        name: 'Ch 1',
        chapterIndex: 1,
        isRead: false,
        lastPageRead: 0,
        isBookmarked: false,
        serverIsDownloaded: true,
        pageCount: 1,
        updatedAt: now,
      );
      await activeDb.commitDownloadedChapter(
        chapterId: 101,
        pages: [(pageIndex: 0, relPath: '1/101/000.jpg', bytes: 10)],
        downloadedAt: now,
      );
      await activeDb.setChapterProgress(
        101,
        lastPageRead: 7,
        isRead: true,
      );
      await File(
        p.join(internalRoot, '1', '101', '000.jpg'),
      ).create(recursive: true);

      // Inactive account catalogue on an older schema (pre-schema-20 without failure_reason).
      final inactiveDir = p.join(internalRoot, 'accounts', 'acct-b');
      await Directory(inactiveDir).create(recursive: true);
      final legacyDb = sqlite.sqlite3.open(
        p.join(inactiveDir, 'catalog.sqlite'),
      );
      legacyDb.execute(
        'CREATE TABLE offline_chapters ('
        'id INTEGER PRIMARY KEY, '
        'manga_id INTEGER NOT NULL, '
        'device_state TEXT NOT NULL, '
        'bytes INTEGER NOT NULL DEFAULT 0, '
        'pinned INTEGER NOT NULL DEFAULT 0, '
        'download_generation INTEGER NOT NULL DEFAULT 0'
        ')',
      );
      legacyDb.execute(
        'CREATE TABLE offline_pages ('
        'chapter_id INTEGER NOT NULL, '
        'page_index INTEGER NOT NULL, '
        'relative_path TEXT NOT NULL'
        ')',
      );
      legacyDb.execute(
        "INSERT INTO offline_chapters VALUES (202, 2, 'downloaded', 20, 1, 3)",
      );
      legacyDb.execute(
        "INSERT INTO offline_pages VALUES (202, 0, '2/202/000.jpg')",
      );
      legacyDb.close();

      // Leftover numeric folder on the destination SD card.
      final leftover = File(p.join(cardRoot, '99', '999', '000.jpg'));
      await leftover.create(recursive: true);

      await applyStorageLocationSwitch(
        internalOfflineRoot: internalRoot,
        activeDb: activeDb,
        activeBaseDir: internalRoot,
        target: OfflineStorageVolume(
          id: 'SD-1',
          isExternal: true,
          label: 'SD card',
          path: cardRoot,
          freeBytes: 1000000,
          totalBytes: 2000000,
        ),
        nextMediaId: () => 'new-card-id',
      );

      final activeCh = await activeDb.chapterById(101);
      expect(activeCh!.deviceState, OfflineDeviceState.none);
      expect(activeCh.lastPageRead, 7);
      expect(activeCh.isRead, isTrue);
      expect(activeCh.progressDirty, isTrue);
      expect((await activeDb.mangaById(1))!.keepRule, OfflineKeepRule.nUnread);
      expect(await activeDb.downloadedPageCount(101), 0);

      final rawInactive = sqlite.sqlite3.open(
        p.join(inactiveDir, 'catalog.sqlite'),
        mode: sqlite.OpenMode.readOnly,
      );
      try {
        final state = rawInactive
            .select('SELECT device_state FROM offline_chapters WHERE id = 202')
            .single
            .values
            .single;
        expect(state, 'none');
        final pages = rawInactive
            .select('SELECT COUNT(*) FROM offline_pages')
            .single
            .values
            .single;
        expect(pages, 0);
      } finally {
        rawInactive.close();
      }

      expect(await Directory(p.join(internalRoot, '1')).exists(), isFalse);
      expect(await leftover.exists(), isFalse);
      final mediaState = resolveOfflineMediaState(internalRoot);
      expect(mediaState.available, isTrue);
      expect(mediaState.isExternal, isTrue);
      expect(mediaState.config?.mediaId, 'new-card-id');
    },
  );
}
