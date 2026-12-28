// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.
//
// Proves the chapter sort setting is now resolved PER MANGA (via the
// server's per-manga meta store, same convention WebUI itself uses) rather
// than the single app-wide setting it used to be exclusively driven by.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/manga_book/data/manga_book/manga_book_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/graphql/__generated__/fragment.graphql.dart';
import 'package:tsumiru/src/features/manga_book/domain/manga/manga_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/manga_details/controller/manga_details_controller.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/utils/misc/toast/toast.dart';

GraphQLClient _dummyClient() =>
    GraphQLClient(link: HttpLink('http://localhost:0'), cache: GraphQLCache());

class _RecordingRepo extends MangaBookRepository {
  _RecordingRepo() : super(_dummyClient());

  final List<(int, String, dynamic)> patched = [];
  @override
  Future<void> patchMangaMeta({
    required int mangaId,
    required String key,
    required dynamic value,
  }) async {
    patched.add((mangaId, key, value));
  }
}

/// A manga carrying the given raw meta entries — mirrors what a live sync
/// (or WebUI itself) would have written into MangaDto.meta.
class _MetaManga extends MangaWithId {
  _MetaManga(this.meta);
  final Map<String, String> meta;
  @override
  Future<MangaDto?> build({required int mangaId}) async => Fragment$MangaDto(
    id: mangaId,
    title: 'M$mangaId',
    chapters: Fragment$MangaDto$chapters(totalCount: 0),
    genre: const [],
    initialized: true,
    meta: [
      for (final e in meta.entries)
        Fragment$MangaDto$meta(key: e.key, value: e.value),
    ],
    sourceId: '1',
    status: Enum$MangaStatus.ONGOING,
    categories: Fragment$MangaDto$categories(nodes: const []),
    trackRecords: Fragment$MangaDto$trackRecords(nodes: const []),
    updateStrategy: Enum$UpdateStrategy.ALWAYS_UPDATE,
    url: '/manga/$mangaId',
    user: Fragment$MangaDto$user(
      bookmarkCount: 0,
      downloadCount: 0,
      inLibrary: true,
      inLibraryAt: '0',
      unreadCount: 0,
    ),
  );
}

class _SlowRepo extends _RecordingRepo {
  _SlowRepo(this.meta);

  final Map<String, String> meta;
  bool refuse = false;
  Object refusal = StateError('refused');
  int _calls = 0;

  @override
  Future<void> patchMangaMeta({
    required int mangaId,
    required String key,
    required dynamic value,
  }) async {
    await Future<void>.delayed(
      Duration(milliseconds: ++_calls == 1 ? 40 : 5),
    );
    if (refuse) throw refusal;
    patched.add((mangaId, key, value));
    meta[key] = value as String;
  }

  @override
  Future<void> deleteMangaMetas({
    required Iterable<int> mangaIds,
    required Iterable<String> keys,
  }) async {
    for (final key in keys) {
      meta.remove(key);
    }
  }
}

Future<ProviderContainer> _containerFor(
  _RecordingRepo repo,
  Map<int, Map<String, String>> mangaMetaById,
) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final c = ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(prefs),
      mangaBookRepositoryProvider.overrideWithValue(repo),
      toastProvider.overrideWithValue(null),
      for (final entry in mangaMetaById.entries)
        mangaWithIdProvider(
          mangaId: entry.key,
        ).overrideWith(() => _MetaManga(entry.value)),
    ],
  );
  addTearDown(c.dispose);
  for (final id in mangaMetaById.keys) {
    await c.read(mangaWithIdProvider(mangaId: id).future);
  }
  return c;
}

void main() {
  group('MangaChapterSortPreference — per-manga, not global', () {
    test('each manga keeps its own chapter sort from the WebUI', () async {
      final repo = _RecordingRepo();
      final c = await _containerFor(repo, {
        1: {'webUI_sortBy': 'uploadedAt'},
        2: {'webUI_sortBy': 'chapterNumber'},
      });

      expect(
        c.read(mangaChapterSortPreferenceProvider(mangaId: 1)),
        ChapterSort.uploadDate,
      );
      expect(
        c.read(mangaChapterSortPreferenceProvider(mangaId: 2)),
        ChapterSort.chapterNumber,
      );
    });
  });

  group('MangaChapterSortDirectionPreference — per-manga, not global', () {
    test('ascending and descending chapter order are saved for the WebUI', () async {
      final repo = _RecordingRepo();
      final c = await _containerFor(repo, {1: {}});
      final notifier = c.read(
        mangaChapterSortDirectionPreferenceProvider(mangaId: 1).notifier,
      );
      await notifier.update(true);
      await notifier.update(false);
      expect(repo.patched, [
        (1, 'webUI_reverse', 'false'),
        (1, 'webUI_reverse', 'true'),
      ]);
    });
  });

  group('MangaChapterFilterPreference — per-manga, falls back to app-wide', () {
    test('series choice overrides the app-wide filter, absent key inherits it', () async {
      final repo = _RecordingRepo();
      final c = await _containerFor(repo, {
        1: {'webUI_unread': 'undefined'},
        2: {'webUI_unread': 'false'},
        3: {},
      });
      c.read(mangaChapterFilterUnreadProvider.notifier).update(true);
      bool? unreadFor(int id) => c.read(
        mangaChapterFilterPreferenceProvider(
          mangaId: id,
          kind: MangaChapterFilterKind.unread,
        ),
      );
      expect(unreadFor(1), isNull);
      expect(unreadFor(2), isFalse);
      expect(unreadFor(3), isTrue);
    });

    test('choosing Any writes the WebUI cleared marker, not a deletion', () async {
      final repo = _RecordingRepo();
      final c = await _containerFor(repo, {1: {'webUI_unread': 'true'}});
      await c
          .read(
            mangaChapterFilterChoiceProvider(
              mangaId: 1,
              kind: MangaChapterFilterKind.unread,
            ).notifier,
          )
          .update(null);
      expect(repo.patched, [(1, 'webUI_unread', 'undefined')]);
    });

    test('quick taps end on the last choice, and a refused write returns to the server value', () async {
      final meta = {'webUI_unread': 'false'};
      final repo = _SlowRepo(meta);
      final c = await _containerFor(repo, {1: meta});
      final provider = mangaChapterFilterPreferenceProvider(
        mangaId: 1,
        kind: MangaChapterFilterKind.unread,
      );
      final notifier = c.read(
        mangaChapterFilterChoiceProvider(
          mangaId: 1,
          kind: MangaChapterFilterKind.unread,
        ).notifier,
      );
      final first = notifier.update(null);
      final second = notifier.update(true);
      expect(c.read(provider), isTrue);
      await Future.wait([first, second]);
      expect(c.read(provider), isTrue);
      expect(repo.patched.last, (1, 'webUI_unread', 'true'));
      repo.refuse = true;
      await notifier.update(false);
      expect(c.read(provider), isTrue);
    });

    test('a choice made while the server drops is held across a page close, sent once back and cleared by reset', () async {
      final meta = <String, String>{};
      final repo = _SlowRepo(meta)
        ..refusal = OperationException(
          linkException: ServerException(
            originalException: const SocketException('unreachable'),
          ),
        );
      final c = await _containerFor(repo, {1: meta});
      final provider = mangaChapterFilterPreferenceProvider(
        mangaId: 1,
        kind: MangaChapterFilterKind.unread,
      );
      final choice = mangaChapterFilterChoiceProvider(
        mangaId: 1,
        kind: MangaChapterFilterKind.unread,
      );
      final page = c.listen(provider, (_, _) {});
      repo.refuse = true;
      await c.read(choice.notifier).update(true);
      expect(c.read(provider), isTrue);
      expect(c.read(serverUnreachableProvider), isTrue);
      page.close();
      c.read(mangaChapterFilterUnreadProvider.notifier).update(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      c.read(serverUnreachableProvider.notifier).set(false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c.read(serverUnreachableProvider), isTrue);
      repo.refuse = false;
      c.read(serverUnreachableProvider.notifier).set(false);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(repo.patched, [(1, 'webUI_unread', 'true')]);

      final shown = <bool?>[];
      c.listen(provider, (_, next) => shown.add(next), fireImmediately: true);
      expect(shown.last, isTrue);
      c.read(mangaChapterFilterUnreadProvider.notifier).update(null);
      await c.read(choice.notifier).update(null);
      await c.read(choice.notifier).update(false);
      await c.read(mangaChapterFilterMenuProvider(mangaId: 1).notifier).reset();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(shown.last, isNull);
    });
  });
}
