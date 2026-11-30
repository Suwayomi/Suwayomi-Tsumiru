// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/library/presentation/library/controller/library_manga_list.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';

MangaDto _manga(int id) => Fragment$MangaDto(
  id: id,
  genre: const [],
  initialized: true,
  meta: const [],
  sourceId: '1',
  status: Enum$MangaStatus.ONGOING,
  thumbnailUrl: '/thumb/$id',
  title: 'Series $id',
  updateStrategy: Enum$UpdateStrategy.ALWAYS_UPDATE,
  url: '/manga/$id',
  user: Fragment$MangaDto$user(
    inLibrary: true,
    inLibraryAt: '0',
    unreadCount: 0,
    bookmarkCount: 0,
    downloadCount: 0,
  ),
  chapters: Fragment$MangaDto$chapters(totalCount: 0),
  categories: Fragment$MangaDto$categories(nodes: const []),
  trackRecords: Fragment$MangaDto$trackRecords(nodes: const []),
);

void main() {
  test(
    'waits for paint, syncs one series at a time, then warms covers',
    () async {
      final log = <String>[];
      final paint = Completer<void>();
      var running = 0;
      var maxRunning = 0;
      final work = LibraryPostWorkQueue().start(
        isCurrent: () => true,
        mangas: [_manga(1), _manga(2), _manga(3)],
        afterPaint: () => paint.future,
        sync: (manga) async {
          running++;
          maxRunning = running > maxRunning ? running : maxRunning;
          await Future<void>.delayed(Duration.zero);
          log.add('sync ${manga.id}');
          running--;
        },
        prune: () async => log.add('prune'),
        warmCovers: () async => log.add('covers'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(log, isEmpty, reason: 'nothing runs before the list paints');

      paint.complete();
      await work;
      expect(maxRunning, 1);
      expect(log.where((e) => e.startsWith('sync')), [
        'sync 1',
        'sync 2',
        'sync 3',
      ]);
      expect(log, contains('prune'));
      expect(log.last, 'covers');
    },
  );

  test('stops once the session that fetched the list has ended', () async {
    var current = true;
    final synced = <int>[];
    var warmed = false;
    await LibraryPostWorkQueue().start(
      isCurrent: () => current,
      mangas: [_manga(1), _manga(2), _manga(3)],
      afterPaint: () async {},
      sync: (manga) async {
        synced.add(manga.id);
        current = false;
      },
      prune: null,
      warmCovers: () async => warmed = true,
    );
    expect(synced, [1]);
    expect(warmed, isFalse);
  });

  test(
    'a newer run stops the older one and mirrors once it has stopped',
    () async {
      final queue = LibraryPostWorkQueue();
      final log = <String>[];
      final release = Completer<void>();
      var running = 0;
      var maxRunning = 0;
      Future<void> Function(MangaDto) sync(String run) => (manga) async {
        running++;
        maxRunning = running > maxRunning ? running : maxRunning;
        if (manga.id == 1) await release.future;
        await Future<void>.delayed(Duration.zero);
        log.add('$run sync ${manga.id}');
        running--;
      };

      final older = queue.start(
        isCurrent: () => true,
        mangas: [_manga(1), _manga(2), _manga(3)],
        afterPaint: () async {},
        sync: sync('older'),
        prune: () async => log.add('older prune'),
        warmCovers: () async => log.add('older covers'),
      );
      await Future<void>.delayed(Duration.zero);
      final newer = queue.start(
        isCurrent: () => true,
        mangas: [_manga(4), _manga(5)],
        afterPaint: () async {},
        sync: sync('newer'),
        prune: () async => log.add('newer prune'),
        warmCovers: () async => log.add('newer covers'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(log, ['older prune'], reason: 'the newer run waits for the older');

      release.complete();
      await Future.wait([older, newer]);
      expect(maxRunning, 1);
      expect(log, [
        'older prune',
        'older sync 1',
        'newer prune',
        'newer sync 4',
        'newer sync 5',
        'newer covers',
      ]);
    },
  );

  test(
    'an older run warming covers does not hold back a newer mirror',
    () async {
      final queue = LibraryPostWorkQueue();
      unawaited(
        queue.start(
          isCurrent: () => true,
          mangas: [_manga(1)],
          afterPaint: () async {},
          sync: null,
          prune: null,
          warmCovers: () => Completer<void>().future,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final synced = <int>[];
      await queue.start(
        isCurrent: () => true,
        mangas: [_manga(1)],
        afterPaint: () async {},
        sync: (manga) async => synced.add(manga.id),
        prune: null,
        warmCovers: () async {},
      );
      expect(synced, [1]);
    },
  );

  test('a failing series is reported and the rest still sync', () async {
    final errors = <Object>[];
    final synced = <int>[];
    await runZonedGuarded(
      () => LibraryPostWorkQueue().start(
        isCurrent: () => true,
        mangas: [_manga(1), _manga(2)],
        afterPaint: () async {},
        sync: (manga) async {
          if (manga.id == 1) throw StateError('db busy');
          synced.add(manga.id);
        },
        prune: null,
        warmCovers: () async {},
      ),
      (error, _) => errors.add(error),
    );
    expect(synced, [2]);
    expect(errors.single, isStateError);
  });
}
