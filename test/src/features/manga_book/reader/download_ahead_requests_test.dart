// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// What the reader asks the server for while pages are turned.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:tsumiru/src/features/account/data/account_permission.dart';
import 'package:tsumiru/src/features/manga_book/data/downloads/downloads_repository.dart';
import 'package:tsumiru/src/features/manga_book/data/manga_book/manga_book_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/chapter_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/downloads_queue/downloads_queue_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/downloads/controller/downloads_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/controller/manga_details_controller.dart';
import 'package:tsumiru/src/features/manga_book/presentation/reader/utils/download_ahead.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/utils/webui_meta/webui_settings.dart';

import 'reader_test_fixtures.dart';

/// Records what is requested, however the real repository is built.
class _Downloads implements DownloadsRepository {
  _Downloads(this.onEnqueue);
  final void Function(List<int> ids) onEnqueue;

  @override
  Future<void> addChaptersBatchToDownloadQueue(List<int> chapterIds) async =>
      onEnqueue(chapterIds);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late DownloadAheadRequests requests;
  late List<ChapterDto> list;
  late Set<int> onServer;
  late Set<int> queued;
  late List<List<int>> checks;
  late List<List<int>> enqueued;
  late bool failing;
  late bool refusing;
  late bool silent;
  Completer<void>? gate;

  ChapterDto chapter(
    int id, {
    bool downloaded = false,
    bool read = false,
    int pages = 20,
  }) {
    final base = testChapter(id: id);
    return base.copyWith(
      pageCount: pages,
      user: base.user.copyWith(isDownloaded: downloaded, isRead: read),
    );
  }

  setUp(() {
    requests = DownloadAheadRequests();
    // As when the series was opened: two chapters were downloaded.
    list = [
      chapter(1, downloaded: true),
      chapter(2, downloaded: true),
      for (var id = 3; id <= 8; id++) chapter(id),
    ];
    onServer = {1, 2};
    queued = {};
    checks = [];
    enqueued = [];
    failing = refusing = silent = false;
    gate = null;
  });

  Future<void> turnTo(int page, {int reading = 1, int limit = 3}) =>
      requests.request(
        chapter: list.firstWhere((c) => c.id == reading),
        chapters: list,
        nextChapter: list.where((c) => c.id == reading + 1).firstOrNull,
        pageIndex: page,
        limit: limit,
        queued: queued,
        fetchStored: (ids) async {
          checks.add(ids);
          await gate?.future;
          if (failing) throw StateError('No answer');
          if (silent) return null;
          return [
            for (final id in ids)
              chapter(id, downloaded: onServer.contains(id)),
          ];
        },
        enqueue: (ids) async {
          if (refusing) {
            throw const AccountPermissionDenied(
              Enum$UserPermission.DOWNLOAD_CHAPTERS,
            );
          }
          enqueued.add(ids);
          queued = {...queued, ...ids};
        },
      );

  Future<void> read({int reading = 1, int from = 0}) async {
    for (var page = from; page < 20; page++) {
      await turnTo(page, reading: reading);
    }
  }

  test('only what the server lacks is requested', () async {
    onServer = {1, 2, 3};
    await read();
    expect(checks, [
      [1, 2, 3, 4],
    ]);
    expect(enqueued, [
      [4],
    ]);
  });

  test('chapters the server downloaded are not requested again', () async {
    await turnTo(10);
    expect(enqueued, [
      [3, 4],
    ]);
    // Done, they leave the queue; the list still shows them as missing.
    onServer = {1, 2, 3, 4};
    queued = {};
    await read(from: 11);
    expect(checks, hasLength(1));
    expect(enqueued, hasLength(1));
  });

  test('a chapter downloaded since the series was opened counts', () async {
    onServer = {1, 2, 3, 4, 5};
    await read(reading: 3);
    expect(checks, hasLength(1));
    expect(enqueued, [
      [6],
    ]);
  });

  test('a cancelled download is requested again by the next chapter', () async {
    await turnTo(10);
    // The server downloaded chapter 3, and chapter 4 was cancelled.
    onServer = {1, 2, 3};
    queued = {};
    await read(from: 11);
    expect(enqueued, [
      [3, 4],
    ]);
    await turnTo(10, reading: 2, limit: 2);
    expect(enqueued, [
      [3, 4],
      [4],
    ]);
  });

  test('nothing is asked before a quarter of the chapter', () async {
    for (var page = 0; page < 5; page++) {
      await turnTo(page);
    }
    expect(checks, isEmpty);
    await turnTo(5);
    expect(checks, hasLength(1));
  });

  test('nothing is asked when the whole window is downloaded', () async {
    list = [for (final c in list) chapter(c.id, downloaded: true)];
    await read();
    expect(checks, isEmpty);
  });

  test('a series that is not downloaded is checked once a chapter', () async {
    onServer = {};
    await read(reading: 3);
    await read(reading: 4);
    expect(checks, hasLength(2));
    expect(enqueued, isEmpty);
  });

  test('the next chapter still downloading resumes the window', () async {
    onServer = {1, 2, 3};
    queued = {4};
    await turnTo(10, reading: 3);
    expect(enqueued, isEmpty);
    onServer = {1, 2, 3, 4};
    queued = {};
    await read(reading: 3, from: 11);
    expect(enqueued, [
      [5, 6],
    ]);
  });

  test('a failed check is made again on the next page', () async {
    failing = true;
    await expectLater(turnTo(10), throwsStateError);
    expect(enqueued, isEmpty);
    failing = false;
    await turnTo(11);
    expect(enqueued, [
      [3, 4],
    ]);
  });

  test('pages turned during a check do not start another', () async {
    gate = Completer();
    final first = turnTo(10);
    await turnTo(11, limit: 5);
    expect(checks, hasLength(1));
    gate!.complete();
    await first;
    await turnTo(12, limit: 5);
    expect(enqueued, [
      [3, 4],
      [5, 6],
    ]);
  });

  test('a refused account is not asked for at every page', () async {
    refusing = true;
    await expectLater(turnTo(10), throwsA(isA<AccountPermissionDenied>()));
    await read(from: 11);
    expect(checks, hasLength(1));
    expect(enqueued, isEmpty);
  });

  test('read chapters are skipped, the window goes further', () async {
    list = [
      for (final c in list)
        chapter(c.id, downloaded: c.user.isDownloaded, read: c.id == 3),
    ];
    await read();
    expect(enqueued, [
      [4, 5],
    ]);
  });

  test(
    'reading again asks for the chapters that follow, read or not',
    () async {
      // Chapters 1 to 6 were read before; only the first two are downloaded.
      list = [
        for (final c in list)
          chapter(c.id, downloaded: c.user.isDownloaded, read: c.id <= 6),
      ];
      for (var reading = 1; reading <= 5; reading++) {
        await read(reading: reading);
        onServer = {...onServer, ...queued};
        queued = {};
      }
      expect(enqueued, [
        [3, 4],
        [5],
        [6],
        [7],
        [8],
      ]);
    },
  );

  test('from an unread chapter, read ones are still skipped', () async {
    list = [
      for (final c in list)
        chapter(
          c.id,
          downloaded: c.user.isDownloaded,
          read: c.id == 1 || c.id == 3,
        ),
    ];
    onServer = {1, 2, 3};
    await read(reading: 2);
    expect(enqueued, [
      [4, 5, 6],
    ]);
  });

  test('a list sorted the other way is followed too', () async {
    list = list.reversed.toList();
    onServer = {1, 2, 3, 4};
    await read(reading: 3);
    expect(enqueued, hasLength(1));
    expect(enqueued.single, unorderedEquals([5, 6]));
  });

  test('the last chapters ask for what is left, then nothing', () async {
    onServer = {1, 2, 3, 4, 5, 6, 7};
    await read(reading: 6);
    expect(enqueued, [
      [8],
    ]);
    checks.clear();
    await read(reading: 8);
    expect(checks, isEmpty);
  });

  test('without an answer about a chapter, the list decides', () async {
    silent = true;
    await turnTo(10);
    expect(enqueued, [
      [3, 4],
    ]);
  });

  test('a long session never runs out of chapters', () async {
    // The server downloads what is asked before the next chapter is opened.
    for (var reading = 1; reading <= 7; reading++) {
      await read(reading: reading);
      onServer = {...onServer, ...queued};
      queued = {};
      final ahead = {
        for (var id = reading + 1; id <= 8 && id <= reading + 3; id++) id,
      };
      expect(onServer.containsAll(ahead), isTrue, reason: 'chapter $reading');
    }
    // Each chapter was requested once, whatever the number of pages.
    expect(enqueued.expand((ids) => ids).toList(), [3, 4, 5, 6, 7, 8]);
  });

  group('from the reader', () {
    late List<(String, Map<String, dynamic>)> sent;
    late GraphQLClient client;
    late WidgetRef ref;
    late Set<int> stored;

    setUp(() {
      sent = [];
      stored = {1, 2, 3};
      client = GraphQLClient(
        cache: GraphQLCache(),
        defaultPolicies: DefaultPolicies(
          query: Policies(fetch: FetchPolicy.noCache),
          mutate: Policies(fetch: FetchPolicy.noCache),
        ),
        link: Link.function((request, [forward]) async* {
          final name = request.operation.document.definitions
              .whereType<OperationDefinitionNode>()
              .single
              .name!
              .value;
          sent.add((name, request.variables));
          yield Response(
            response: const {},
            data: {
              '__typename': 'Query',
              'chapters': {
                '__typename': 'ChapterNodeList',
                'nodes': [
                  for (final id in request.variables['filter']['id']['in'])
                    chapter(id, downloaded: stored.contains(id)).toJson(),
                ],
              },
            },
          );
        }),
      );
    });

    Future<void> open(
      WidgetTester tester, {
      int reading = 1,
      int limit = 3,
      bool offline = false,
      bool unreachable = false,
      AsyncValue<DownloadStatusDto?> queue = const AsyncData(null),
    }) => tester.pumpWidget(
      ProviderScope(
        overrides: [
          viewOfflineNowProvider.overrideWithValue(offline),
          serverUnreachableProvider.overrideWithValue(unreachable),
          downloadAheadLimitProvider.overrideWithValue(limit),
          downloadsMapProvider.overrideWithValue(const {}),
          downloadStatusProvider.overrideWithValue(queue),
          mangaBookRepositoryProvider.overrideWithValue(
            MangaBookRepository(client),
          ),
          downloadsRepositoryProvider.overrideWithValue(
            _Downloads((ids) => sent.add(('enqueue', {'ids': ids}))),
          ),
          mangaChapterListWithFilterProvider(
            mangaId: 1,
            keepChapterId: reading,
          ).overrideWithValue(AsyncData(list)),
          getNextAndPreviousChaptersProvider(
            mangaId: 1,
            chapterId: reading,
          ).overrideWithValue((first: list[reading], second: null)),
        ],
        child: Consumer(
          builder: (context, value, _) {
            ref = value;
            return const SizedBox();
          },
        ),
      ),
    );

    Future<void> readAll({int reading = 1, int pages = 20}) async {
      for (var page = 0; page < 20; page++) {
        await downloadAhead(ref, 1, reading, page, pageCount: pages);
      }
    }

    testWidgets('the window is checked, then what is missing is requested', (
      tester,
    ) async {
      await open(tester);
      await readAll();
      expect(sent.map((s) => s.$1), ['GetChapterPage', 'enqueue']);
      expect(sent.first.$2['filter'], {
        'id': {
          'in': [1, 2, 3, 4],
        },
      });
      expect(sent.last.$2, {
        'ids': [4],
      });
    });

    testWidgets('nothing is sent when it is off, offline or not ready', (
      tester,
    ) async {
      await open(tester, limit: 0);
      await readAll();
      await open(tester, offline: true);
      await readAll();
      await open(tester, unreachable: true);
      await readAll();
      await open(tester, queue: const AsyncLoading());
      await readAll();
      expect(sent, isEmpty);
    });

    testWidgets('a chapter never opened before the session counts too', (
      tester,
    ) async {
      // The server does not know its pages before it downloads or opens it.
      list = [
        for (final c in list)
          chapter(c.id, downloaded: c.id <= 2, pages: c.id <= 2 ? 20 : -1),
      ];
      stored = {1, 2, 3, 4, 5};
      await open(tester, reading: 3);
      for (var page = 0; page < 5; page++) {
        await downloadAhead(ref, 1, 3, page, pageCount: 20);
      }
      expect(sent, isEmpty);
      await readAll(reading: 3);
      expect(sent.map((s) => s.$1), ['GetChapterPage', 'enqueue']);
      expect(sent.last.$2, {
        'ids': [6],
      });
    });

    testWidgets('the quarter is counted on the pages the reader loaded', (
      tester,
    ) async {
      await open(tester);
      // The list says 20 pages.
      for (var page = 0; page < 15; page++) {
        await downloadAhead(ref, 1, 1, page, pageCount: 60);
      }
      expect(sent, isEmpty);
      await downloadAhead(ref, 1, 1, 15, pageCount: 60);
      expect(sent, hasLength(2));
    });

    testWidgets('without loaded pages, the list decides', (tester) async {
      await open(tester);
      await readAll(pages: 0);
      expect(sent.map((s) => s.$1), ['GetChapterPage', 'enqueue']);
    });

    testWidgets('another server is checked again', (tester) async {
      await open(tester);
      await readAll();
      sent.clear();
      await open(tester);
      await readAll();
      expect(sent.map((s) => s.$1), ['GetChapterPage', 'enqueue']);
    });
  });
}
