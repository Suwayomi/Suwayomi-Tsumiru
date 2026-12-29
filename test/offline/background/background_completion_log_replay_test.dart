// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/offline/data/background/background_completion_log.dart';
import 'package:tsumiru/src/features/offline/data/chapter_commit.dart';
import 'package:tsumiru/src/features/offline/data/chapter_manifest.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/offline_page_store_io.dart';
import 'package:tsumiru/src/features/offline/data/offline_paths.dart';

import '../../helpers/offline_test_db.dart';

/// Recovery runs against the real page store on a real temp directory: the
/// whole point of the design is what the filesystem looks like after a kill, so
/// a mocked store would test the mock.
void main() {
  late OfflineDatabase db;
  late Directory tmp;
  late OfflinePaths paths;
  late IoOfflinePageStore store;
  late BackgroundCompletionLog log;

  setUp(() async {
    ChapterFileLock.resetForTest();
    db = testOfflineDatabase();
    tmp = await Directory.systemTemp.createTemp('replay');
    paths = OfflinePaths(tmp.path);
    store = IoOfflinePageStore(paths);
    log = BackgroundCompletionLog(File('${tmp.path}/.bg_completion.log'));
    await db.upsertMangaMetadata(id: 1, title: 'M', updatedAt: DateTime(2026));
    await db.upsertChapterMetadata(
      id: 5,
      mangaId: 1,
      name: 'c',
      chapterIndex: 0,
      isRead: false,
      lastPageRead: 0,
      isBookmarked: false,
      serverIsDownloaded: true,
      pageCount: 2,
      updatedAt: DateTime(2026),
    );
    await db.setChapterDeviceState(5, OfflineDeviceState.downloading);
  });
  tearDown(() async {
    await db.close();
    // A _quietDeleteDir retry (50 ms backoff) may leave a .superseded dir
    // briefly locked by the Windows file indexer. If tmp.delete then throws,
    // the framework marks the test itself failed — so silence the error here;
    // the test's own assertions already validated the correct outcome.
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  Future<void> replay() => replayCompletionLog(
    db: db,
    store: store,
    log: log,
    catalogServerId: 'srv',
  );

  /// Stage [pages] of chapter [c], as an interrupted or finished worker would.
  Future<void> stage(
    int m,
    int c,
    List<int> indices,
    List<int> pages, {
    int generation = 0,
  }) async {
    await store.beginChapter(
      m,
      c,
      ChapterManifest(generation: generation, indices: indices),
    );
    for (final i in pages) {
      await store.writePage(m, c, i, List.filled(10, 0), 'jpg');
    }
  }

  bool finalDirExists(int m, int c) =>
      Directory(paths.absolute(paths.chapterDirRel(m, c))).existsSync();
  bool stagingExists(int m, int c) =>
      Directory(paths.absolute(paths.chapterStagingDirRel(m, c))).existsSync();

  test(
    'a chapter whose files saved before a crash shows as downloaded',
    () async {
      // Exactly the crash the design leaves open: the directory is in place and
      // complete, but the transaction that would have recorded it never ran.
      await stage(1, 5, [0, 1], [0, 1]);
      expect(await store.commitStaging(1, 5), isNotNull);
      // No commitDownloadedChapter — that is the write we are pretending was lost.
      expect(await db.downloadedPageCount(5), 0);

      await replay();

      expect(
        (await db.chapterById(5))!.deviceState,
        OfflineDeviceState.downloaded,
      );
      expect(await db.downloadedPageCount(5), 2);
    },
  );

  test(
    'a deleted chapter is not resurrected and its files are swept',
    () async {
      await stage(1, 5, [0, 1], [0, 1]);
      await db.setChapterDeviceState(5, OfflineDeviceState.none);

      await replay();

      expect((await db.chapterById(5))!.deviceState, OfflineDeviceState.none);
      expect(await db.downloadedPageCount(5), 0);
      expect(stagingExists(1, 5), isFalse);
      expect(finalDirExists(1, 5), isFalse);
    },
  );

  test(
    'a server give-up replays with 5 attempts and a device failure with 0',
    () async {
      await db.upsertChapterMetadata(
        id: 6,
        mangaId: 1,
        name: 'd',
        chapterIndex: 1,
        isRead: false,
        lastPageRead: 0,
        isBookmarked: false,
        serverIsDownloaded: true,
        pageCount: 2,
        updatedAt: DateTime(2026),
      );
      await db.setChapterDeviceState(6, OfflineDeviceState.downloading);
      for (var i = 0; i < 5; i++) {
        await db.incrementServerFetchAttempts(6);
      }
      await log.appendChapter(
        chapterId: 5,
        status: 'error',
        pages: 0,
        bytes: 0,
        serverGaveUp: true,
      );
      await log.appendChapter(
        chapterId: 6,
        status: 'error',
        pages: 0,
        bytes: 0,
      );

      await replay();

      final gaveUp = (await db.chapterById(5))!;
      expect(gaveUp.deviceState, OfflineDeviceState.error);
      expect(gaveUp.serverFetchAttempts, 5);
      final deviceFailed = (await db.chapterById(6))!;
      expect(deviceFailed.deviceState, OfflineDeviceState.error);
      expect(deviceFailed.serverFetchAttempts, 0);
    },
  );

  group('after a run', () {
    // Chapter 5 is the run's own, finished and logged; chapter 6 is a deleted
    // chapter's leftover files, which only a check of the whole disk sweeps.
    setUp(() async {
      await db.upsertChapterMetadata(
        id: 6,
        mangaId: 1,
        name: 'd',
        chapterIndex: 1,
        isRead: false,
        lastPageRead: 0,
        isBookmarked: false,
        serverIsDownloaded: true,
        pageCount: 2,
        updatedAt: DateTime(2026),
      );
      await stage(1, 5, [0, 1], [0, 1]);
      await log.appendChapter(
        chapterId: 5,
        status: 'downloaded',
        pages: 2,
        bytes: 0,
        generation: 0,
      );
      await stage(1, 6, [0, 1], [0, 1]);
    });

    Future<void> replayAfterRun({Set<int> pending = const {}}) =>
        replayCompletionLog(
          db: db,
          store: store,
          log: log,
          catalogServerId: 'srv',
          runChapters: pending,
        );

    test('checks only the chapters of that run', () async {
      await replayAfterRun();

      expect(
        (await db.chapterById(5))!.deviceState,
        OfflineDeviceState.downloaded,
      );
      expect(stagingExists(1, 6), isTrue);
    });

    test('checks every chapter when the run timed out', () async {
      await log.appendTimeout();

      await replayAfterRun();

      expect(
        (await db.chapterById(5))!.deviceState,
        OfflineDeviceState.downloaded,
      );
      expect(stagingExists(1, 6), isFalse);
    });

    test('checks the chapters still pending from that run', () async {
      await db.setChapterDeviceState(6, OfflineDeviceState.queued);

      await replayAfterRun(pending: {6});

      expect(
        (await db.chapterById(6))!.deviceState,
        OfflineDeviceState.downloaded,
      );
    });
  });
}
