// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/chapter_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/offline/data/offline_bootstrap.dart';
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

  test('a sync does not overwrite reading progress saved during the sync', () async {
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
}
