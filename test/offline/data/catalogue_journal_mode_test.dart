// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/chapter_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/offline/data/offline_bootstrap.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/offline_sync.dart';

class _Support extends PathProviderPlatform {
  _Support(this.path);
  final String path;
  @override
  Future<String?> getApplicationSupportPath() async => path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory support;
  setUp(() async {
    support = await Directory.systemTemp.createTemp('catalogue-journal-');
    PathProviderPlatform.instance = _Support(support.path);
  });

  Future<String> journalOf(OfflineDatabase db) async =>
      (await db.customSelect('PRAGMA journal_mode').getSingle())
              .data
              .values
              .single
          as String;

  test('an account catalogue reads beside an open write', () async {
    final storage = (await initOfflineStorage(
      accountId: 'A',
      accountOwner: '2',
    ))!;
    final db = storage.db;
    addTearDown(db.close);
    expect(await journalOf(db), 'wal');
    await db.upsertMangaMetadata(
      id: 1,
      title: 'Before',
      updatedAt: DateTime(2026),
    );

    final release = Completer<void>();
    final writing = db.transaction(() async {
      await db.upsertMangaMetadata(
        id: 1,
        title: 'During',
        updatedAt: DateTime(2026),
      );
      await release.future;
    });
    // With one connection this read would wait for the transaction.
    final seen = await db.mangaById(1).timeout(const Duration(seconds: 5));
    expect(
      seen!.title,
      'Before',
      reason: 'the last commit, not the open write',
    );
    release.complete();
    await writing;
    expect((await db.mangaById(1))!.title, 'During');
  });

  test('a chapter sync keeps a local progress write still in flight', () async {
    final storage = (await initOfflineStorage(
      accountId: 'A',
      accountOwner: '2',
    ))!;
    final db = storage.db;
    addTearDown(db.close);
    ChapterDto chapter(int lastPageRead) => Fragment$ChapterDto(
      id: 1,
      mangaId: 1,
      name: 'c1',
      chapterNumber: 1,
      sourceOrder: 1,
      pageCount: 30,
      fetchedAt: '0',
      uploadDate: '0',
      url: '',
      meta: const <Fragment$ChapterDto$meta>[],
      user: Fragment$ChapterDto$user(
        isRead: false,
        isBookmarked: false,
        isDownloaded: false,
        lastPageRead: lastPageRead,
        lastReadAt: '0',
      ),
    );
    final sync = OfflineSync(db);
    await sync.syncChapters([chapter(0)]);

    // Not awaited: the sync starts while the write is still queued.
    final writing = db.setChapterProgress(1, lastPageRead: 12);
    await sync.syncChapters([chapter(3)]);
    await writing;

    final row = (await db.chapterById(1))!;
    expect(row.lastPageRead, 12, reason: 'the local page must survive');
    expect(row.progressDirty, isTrue);
  });

  test('an unclaimed root catalogue keeps a single file', () async {
    final storage = (await initOfflineStorage())!;
    addTearDown(storage.db.close);
    expect(await journalOf(storage.db), 'delete');
  });

  test('a root catalogue left in WAL goes back to a single file', () async {
    final root = Directory(p.join(support.path, 'offline'))
      ..createSync(recursive: true);
    final raw = sqlite3.open(p.join(root.path, 'catalog.sqlite'));
    raw.execute('PRAGMA journal_mode = WAL');
    raw.dispose();

    final storage = (await initOfflineStorage())!;
    addTearDown(storage.db.close);
    expect(await journalOf(storage.db), 'delete');
  });
}
