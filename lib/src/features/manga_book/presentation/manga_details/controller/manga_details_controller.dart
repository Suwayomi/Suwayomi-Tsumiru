// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:queue/queue.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../constants/db_keys.dart';
import '../../../../../constants/enum.dart';
import '../../../../../features/offline/data/offline_download_providers.dart';
import '../../../../../features/offline/data/offline_read_fallback.dart';
import '../../../../../features/offline/data/offline_repository.dart';
import '../../../../../features/offline/data/offline_types.dart';
import '../../../../../features/offline/data/server_reachability.dart';
import '../../../../../features/offline/data/webui_chapter_sort_meta.dart';
import '../../../../../features/settings/presentation/library/widgets/refresh_chapters_from_source_tile/refresh_chapters_from_source_tile.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/misc/toast/toast.dart';
import '../../../../../utils/mixin/shared_preferences_client_mixin.dart';
import '../../../../../utils/network/graphql_errors.dart';
import '../../../../../utils/webui_meta/webui_chapter_filter_meta.dart';
import '../../../../../utils/webui_meta/webui_meta_codec.dart';
import '../../../../auth/data/auth_credentials_store.dart';
import '../../../../history/presentation/history_controller.dart';
import '../../../../library/domain/category/category_model.dart';
import '../../../../library/presentation/library/controller/library_manga_list.dart';
import '../../../data/manga_book/manga_book_repository.dart';
import '../../../domain/chapter/chapter_model.dart';
import '../../../domain/manga/manga_model.dart';
import '../../upcoming/controller/upcoming_controller.dart';
import 'chapter_list_entry.dart';
import 'scanlator_dedup.dart';
import 'scanlator_propagation.dart';

part 'manga_details_controller.g.dart';

@riverpod
class MangaWithId extends _$MangaWithId {
  // Reject replies from builds superseded by a newer read.
  int _buildId = 0;

  // The latest request, which outlives the build when a device copy opens first.
  Future<MangaDto?>? _serverAnswer;

  @override
  Future<MangaDto?> build({required int mangaId}) async {
    final buildId = ++_buildId;
    _serverAnswer = null;
    final sessionCurrent = watchAuthSession(ref);
    bool current() => ref.mounted && sessionCurrent();
    if (!current()) return null;
    // Capture before await; the provider may be disposed while fetching.
    final sync = ref.read(offlineSyncProvider);
    // Ordered against push acks: captured before the fetch goes out.
    final fetchGen = sync?.syncGeneration ?? 0;
    // Mirror only genuine server responses — fallback DTOs already carry the
    // unread correction and must not round-trip back as server counts.
    var fromServer = false;
    final offlineDb = ref.watch(offlineReadDatabaseProvider);
    // Watch before await so endpoint/header changes rebuild with the new repository.
    final repository = ref.watch(mangaBookRepositoryProvider);
    final manga = await mangaWithOfflineFallback(
      fetch: () => _serverAnswer = () async {
        final r = await repository.getManga(mangaId: mangaId);
        fromServer = true;
        return r;
      }(),
      db: offlineDb,
      offlineEnabled: ref.watch(offlineActiveProvider),
      offlineFirst:
          ref.watch(viewOfflineNowProvider) ||
          ref.watch(serverUnreachableProvider),
      mangaId: mangaId,
      // Complete device copies render from the catalog immediately while the server refreshes in background.
      deviceCopyOnDisk: offlineDb == null
          ? null
          : () async {
              if (!await offlineMediaAvailable(ref.read)) {
                return false;
              }
              final chapters = await offlineDb.chaptersForManga(mangaId);
              return chapters.any(
                (c) => c.deviceState == OfflineDeviceState.downloaded,
              );
            },
      onServerAnswer: (server) {
        if (!current() || buildId != _buildId) return;
        state = AsyncData(server);
        if (server.user.inLibrary) {
          unawaited(
            sync?.syncManga(server, fetchedAtGen: fetchGen) ?? Future.value(),
          );
        }
      },
    );
    // Check disposal before keeping this cached across detail-page visits.
    if (!current()) return null;
    ref.keepAlive();
    // Don't mirror browsed (non-library) manga into the offline catalog.
    if (manga != null && manga.user.inLibrary && fromServer) {
      unawaited(
        sync?.syncManga(manga, fetchedAtGen: fetchGen) ?? Future.value(),
      );
    }
    return manga;
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
  }

  /// The series once its pending request is answered, rather than the device
  /// copy shown meanwhile. Without a request (offline), that copy.
  Future<MangaDto?> settled() async {
    final shown = await future;
    final answer = _serverAnswer;
    return answer == null ? shown : await answer;
  }
}

@riverpod
class MangaChapterList extends _$MangaChapterList {
  @override
  Future<List<ChapterDto>?> build({required int mangaId}) async {
    final sessionCurrent = watchAuthSession(ref);
    bool current() => ref.mounted && sessionCurrent();
    if (!current()) return null;
    final repo = ref.watch(mangaBookRepositoryProvider);
    final refreshFromSource = ref
        .watch(refreshChaptersFromSourceProvider)
        .ifNull();
    // Source fetches refresh metadata too, so refresh MangaWithId afterwards.
    var didSourceFetch = false;
    // Capture before await; the provider may be disposed while fetching.
    final sync = ref.read(offlineSyncProvider);
    // Mirror only genuine server responses — fallback chapter DTOs carry
    // stub fields (lastReadAt '0') that would clobber real mirrored data.
    var fromServer = false;
    final result = await chaptersWithOfflineFallback(
      fetch: () async {
        final stored = await repo.getStoredChapterList(mangaId);
        if (!current()) return null;
        fromServer = true;
        // Re-scrape only when stored chapters are absent or source refresh is enabled.
        if (!refreshFromSource && stored != null && stored.isNotEmpty) {
          return stored;
        }
        try {
          final fetched = await repo.getMangaAndChapterList(mangaId);
          if (fetched != null && fetched.isNotEmpty) {
            didSourceFetch = true;
            return fetched;
          }
        } catch (_) {
          // Keep stored chapters when the source is unavailable.
        }
        return stored;
      },
      db: ref.watch(offlineReadDatabaseProvider),
      offlineEnabled: ref.watch(offlineActiveProvider),
      offlineFirst:
          ref.watch(viewOfflineNowProvider) ||
          ref.watch(serverUnreachableProvider),
      mangaId: mangaId,
    );
    if (!current()) return null;
    ref.keepAlive();
    if (result != null && fromServer) {
      unawaited(
        (sync?.syncChapters(result) ?? Future.value(<int>{})).then((nr) {
          if (current()) {
            reconcileManga(ref, mangaId, newlyReadChapterIds: nr);
          }
        }),
      );
    }
    if (didSourceFetch) {
      // Refresh metadata after scraping; defer invalidation outside the build phase.
      Future.microtask(() {
        if (current()) ref.invalidate(mangaWithIdProvider(mangaId: mangaId));
      });
    }
    return result;
  }

  Future<void> refresh([bool onlineFetch = false]) async {
    final auth = ref.read(authCredentialsStoreProvider.notifier);
    final epoch = auth.sessionEpoch;
    bool current() =>
        ref.mounted && !auth.sessionChanging && auth.sessionEpoch == epoch;
    if (!current()) return;
    final sync = ref.read(offlineSyncProvider);
    final repo = ref.read(mangaBookRepositoryProvider);
    // Scrape only on explicit request or when source refresh is enabled.
    final refreshFromSource =
        onlineFetch || ref.read(refreshChaptersFromSourceProvider).ifNull();
    // offlineDatabaseProvider throws on web; only touch it when offline is on.
    final offlineDb = ref.read(offlineReadDatabaseProvider);
    // Explicit retry still respects the pinned offline view.
    final viewOffline =
        ref.read(viewOfflineNowProvider) || ref.read(serverUnreachableProvider);
    var didSourceFetch = false;
    // Offline refreshes use the catalog; mirror only genuine server responses.
    var fromServer = false;
    final result = await AsyncValue.guard(
      () => chaptersWithOfflineFallback(
        fetch: () async {
          final stored = await repo.getStoredChapterList(mangaId);
          if (!current()) return null;
          fromServer = true;
          if (!refreshFromSource && stored != null && stored.isNotEmpty) {
            return stored;
          }
          try {
            final fetched = await repo.getMangaAndChapterList(mangaId);
            if (fetched != null && fetched.isNotEmpty) {
              didSourceFetch = true;
              return fetched;
            }
          } catch (_) {
          }
          return stored;
        },
        db: offlineDb,
        offlineEnabled: offlineDb != null,
        offlineFirst: viewOffline,
        // An explicit source scrape can outlast the offline timeout; allow 60 seconds.
        fetchTimeout: const Duration(seconds: 60),
        mangaId: mangaId,
      ),
    );
    if (!current()) return;
    ref.keepAlive();
    // Source scraping also changes metadata, so refresh it alongside chapters.
    if (didSourceFetch && ref.mounted) {
      ref.invalidate(mangaWithIdProvider(mangaId: mangaId));
    }
    // Keep current chapters visible when a refresh fails.
    if (result.hasError) return;
    state = result;
    final chapters = result.value;
    if (chapters != null && fromServer) {
      // Mirror genuine server lists and reconcile chapters removed on the server; never mirror catalog echoes.
      unawaited(
        (sync?.syncChapters(chapters) ?? Future.value(<int>{})).then((nr) {
          if (current()) {
            reconcileManga(ref, mangaId, newlyReadChapterIds: nr);
          }
        }),
      );
    }
  }

  void updateChapter(int index, ChapterDto chapter) {
    final current = state.value;
    if (current == null || index < 0 || index >= current.length) return;
    final newList = [...current];
    newList[index] = chapter;
    state = AsyncData<List<ChapterDto>?>(newList);
  }
}

@riverpod
Set<String> mangaScanlatorList(Ref ref, {required int mangaId}) {
  final chapterList = ref.watch(mangaChapterListProvider(mangaId: mangaId));
  final scanlatorList = <String>{};
  chapterList.whenData((data) {
    if (data == null) return;
    for (final chapter in data) {
      scanlatorList.add(scanlatorGroupOf(chapter));
    }
  });
  return scanlatorList;
}

/// Read the JSON-list preference, falling back to the legacy single group without writing on read.
@riverpod
class MangaPreferredScanlators extends _$MangaPreferredScanlators {
  @override
  List<String> build({required int mangaId}) {
    final meta = ref
        .watch(mangaWithIdProvider(mangaId: mangaId))
        .value
        ?.metaData;
    return meta?.effectivePreferredScanlators ?? const [];
  }

  /// Returns false on write failure so the dialog can remain open.
  Future<bool> setPreference(List<String> groups) async {
    final repo = ref.read(mangaBookRepositoryProvider);
    final result = await AsyncValue.guard(() async {
      await repo.patchMangaMeta(
        mangaId: mangaId,
        key: MangaMetaKeys.preferredScanlators.key,
        value: jsonEncode(groups),
      );
      // Mirror rank-1 into the legacy key so older installs keep a sane filter.
      await repo.patchMangaMeta(
        mangaId: mangaId,
        key: MangaMetaKeys.scanlator.key,
        value: groups.isNotEmpty ? groups.first : MangaMetaKeys.scanlator.key,
      );
    });
    if (result.hasError) return false;
    try {
      if (ref.mounted) {
        state = groups;
        ref.invalidate(mangaWithIdProvider(mangaId: mangaId));
        if (groups.isEmpty) {
          // Stale ON would silently resume show-all on the next preference.
          ref.invalidate(
            mangaShowAllScanlatorVersionsProvider(mangaId: mangaId),
          );
        } else {
          unawaited(
            AsyncValue.guard(
              () => reconcileReadAcrossScanlators(ref, mangaId: mangaId),
            ),
          );
        }
      }
    } catch (_) {}
    return true;
  }
}

@riverpod
class MangaMuteNotifications extends _$MangaMuteNotifications {
  bool? _held;
  bool _inProgress = false;

  @override
  bool build({required int mangaId}) {
    final held = _held;
    if (held != null) return held;
    final meta = ref
        .watch(mangaWithIdProvider(mangaId: mangaId))
        .value
        ?.metaData;
    return meta?.muteNotifications ?? false;
  }

  Future<bool?> setMuted(bool muted) async {
    if (_inProgress) return null;
    _inProgress = true;
    final link = ref.keepAlive();
    try {
      final repo = ref.read(mangaBookRepositoryProvider);
      final String value;
      if (muted) {
        value = 'true';
      } else {
        final MangaDto? latest;
        try {
          latest = await repo.getManga(mangaId: mangaId);
        } catch (_) {
          return false;
        }
        if (latest == null) return false;
        value = latest.latestFetchedChapter?.fetchedAt ?? '0';
      }
      final result = await AsyncValue.guard(() async {
        await repo.patchMangaMeta(
          mangaId: mangaId,
          key: MangaMetaKeys.muteNotifications.key,
          value: value,
        );
      });
      if (result.hasError) return false;
      _held = muted;
      if (ref.mounted) state = muted;
      ref.invalidate(mangaWithIdProvider(mangaId: mangaId));
      try {
        await ref.read(mangaWithIdProvider(mangaId: mangaId).future);
      } catch (_) {
        return true;
      }
      _held = null;
      if (ref.mounted) ref.invalidateSelf();
      return true;
    } finally {
      link.close();
      _inProgress = false;
    }
  }
}

/// Resets after the series screen and its readers stop watching.
@riverpod
class MangaShowAllScanlatorVersions extends _$MangaShowAllScanlatorVersions {
  @override
  bool build({required int mangaId}) => false;
  void update(bool value) => state = value;
}

@riverpod
class MangaChapterListMode extends _$MangaChapterListMode {
  @override
  ChapterListMode build({required int mangaId}) {
    final manga = ref.watch(mangaWithIdProvider(mangaId: mangaId));
    return manga.value?.metaData.chapterListMode ?? ChapterListMode.list;
  }

  Future<void> update(ChapterListMode mode) async {
    await AsyncValue.guard(
      () => ref
          .read(mangaBookRepositoryProvider)
          .patchMangaMeta(
            mangaId: mangaId,
            key: MangaMetaKeys.chapterListMode.key,
            value: mode.name,
          ),
    );
    if (!ref.mounted) return;
    ref.invalidate(mangaWithIdProvider(mangaId: mangaId));
    state = mode;
  }
}

/// Uses per-manga webUI_sortBy meta, falling back to the app-wide sort.
@riverpod
class MangaChapterSortPreference extends _$MangaChapterSortPreference {
  @override
  ChapterSort? build({required int mangaId}) {
    ref.keepAlive();
    final meta = ref.watch(mangaWithIdProvider(mangaId: mangaId)).value?.meta;
    final axis = chapterSortAxisFromMeta(
      (key) => meta?.firstWhereOrNull((m) => m.key == key)?.value,
    );
    if (axis != null) return chapterSortFromAxis(axis);
    return ref.watch(mangaChapterSortProvider);
  }

  /// On write failure, retain the displayed sort and return the error.
  Future<AsyncValue<void>> update(ChapterSort sort) async {
    final repo = ref.read(mangaBookRepositoryProvider);
    final queue = ref.read(mangaWriteQueueProvider(mangaId: mangaId));
    final axis = chapterSortAxisFromChapterSort(sort);
    final alphabeticalKey = MangaMetaKeys.chapterSortAlphabetical.key;
    final result = await queue.add(
      () => AsyncValue.guard(() async {
        if (axis == ChapterSortAxis.alphabetical) {
          // Tsumiru-only flag; webUI_sortBy stays for WebUI and for a later
          // switch back to a real axis.
          await repo.patchMangaMeta(
            mangaId: mangaId,
            key: alphabeticalKey,
            value: 'true',
          );
        } else {
          await repo.deleteMangaMeta(mangaId: mangaId, key: alphabeticalKey);
          await repo.patchMangaMeta(
            mangaId: mangaId,
            key: kWebUiSortByMetaKey,
            value: axis.name,
          );
        }
      }),
    );
    if (!ref.mounted) return result;
    ref.invalidate(mangaWithIdProvider(mangaId: mangaId));
    if (!result.hasError) state = sort;
    return result;
  }
}

/// webUI_reverse true means descending; this display preference does not reverse offline retention.
@riverpod
class MangaChapterSortDirectionPreference
    extends _$MangaChapterSortDirectionPreference {
  @override
  bool? build({required int mangaId}) {
    ref.keepAlive();
    final meta = ref.watch(mangaWithIdProvider(mangaId: mangaId)).value?.meta;
    final raw = meta
        ?.firstWhereOrNull((m) => m.key == kWebUiReverseMetaKey)
        ?.value;
    return chapterSortAscendingFromMetaValue(raw) ??
        ref.watch(mangaChapterSortDirectionProvider);
  }

  Future<AsyncValue<void>> update(bool ascending) async {
    final repo = ref.read(mangaBookRepositoryProvider);
    final queue = ref.read(mangaWriteQueueProvider(mangaId: mangaId));
    final result = await queue.add(
      () => AsyncValue.guard(
        () => repo.patchMangaMeta(
          mangaId: mangaId,
          key: kWebUiReverseMetaKey,
          value: chapterSortAscendingToMetaValue(ascending),
        ),
      ),
    );
    if (!ref.mounted) return result;
    ref.invalidate(mangaWithIdProvider(mangaId: mangaId));
    if (!result.hasError) state = ascending;
    return result;
  }
}

@riverpod
String? mangaMetaValue(Ref ref, {required int mangaId, required String key}) =>
    ref
        .watch(mangaWithIdProvider(mangaId: mangaId))
        .value
        ?.meta
        .firstWhereOrNull((m) => m.key == key)
        ?.value;

enum MangaChapterFilterKind {
  unread(kWebUiUnreadMetaKey),
  downloaded(kWebUiDownloadedMetaKey),
  bookmarked(kWebUiBookmarkedMetaKey);

  const MangaChapterFilterKind(this.metaKey);
  final String metaKey;
}

@Riverpod(keepAlive: true)
Queue mangaWriteQueue(Ref ref, {required int mangaId}) => Queue(parallel: 1);

class ChapterResetNeedsConnection implements Exception {
  const ChapterResetNeedsConnection();
}

@Riverpod(keepAlive: true)
class MangaChapterFilterChoice extends _$MangaChapterFilterChoice {
  bool _unsent = false;
  bool _anySucceeded = false;
  bool _awaitingRefetch = false;
  int _seq = 0;
  int _pending = 0;

  int get choiceSeq => _seq;

  @override
  ({bool? value})? build({required int mangaId, required MangaChapterFilterKind kind}) {
    ref.listen(viewOfflineNowProvider, (previous, next) => _flushUnsent());
    ref.listen(serverUnreachableProvider, (previous, next) => _flushUnsent());
    ref.listen(mangaWithIdProvider(mangaId: mangaId), (previous, next) {
      if (!_awaitingRefetch ||
          next.isLoading ||
          next.hasError ||
          !next.hasValue ||
          _pending != 0 ||
          _unsent) {
        return;
      }
      _awaitingRefetch = false;
      state = null;
    });
    return null;
  }

  bool get _offline =>
      ref.read(viewOfflineNowProvider) || ref.read(serverUnreachableProvider);

  Future<AsyncValue<void>> update(bool? value) async {
    state = (value: value);
    final seq = ++_seq;
    if (_offline) {
      _unsent = true;
      return const AsyncData<void>(null);
    }
    _unsent = false;
    return _send(seq);
  }

  void releaseChoice(int seq) {
    if (seq != _seq || !ref.mounted) return;
    _unsent = false;
    state = null;
  }

  void dropUnsent() {
    if (!_unsent) return;
    _unsent = false;
    state = null;
  }

  void _flushUnsent() {
    if (!_unsent || _offline) return;
    _unsent = false;
    final toast = ref.read(toastProvider);
    _send(_seq).then((result) => result.showToastOnError(toast));
  }

  bool _connectionLost(Object? error) =>
      error != null &&
      isConnectionError(
        error is OperationMessageException ? error.exception : error,
      );

  Future<AsyncValue<void>> _send(int seq) {
    final value = state?.value;
    final repo = ref.read(mangaBookRepositoryProvider);
    final queue = ref.read(mangaWriteQueueProvider(mangaId: mangaId));
    _pending++;
    if (_pending == 1) _anySucceeded = false;
    return queue
        .add(
          () => AsyncValue.guard(
            () => repo.patchMangaMeta(
              mangaId: mangaId,
              key: kind.metaKey,
              value: value == null ? 'undefined' : encodeWebUiBool(value),
            ),
          ),
        )
        .then((result) => _settle(seq, result));
  }

  Future<AsyncValue<void>> _settle(int seq, AsyncValue<void> result) async {
    _pending--;
    if (!result.hasError) _anySucceeded = true;
    if (ref.mounted && seq == _seq && _connectionLost(result.error)) {
      _unsent = true;
      ref
          .read(serverUnreachableProvider.notifier)
          .set(true, reason: 'op=patchMangaMeta key=${kind.metaKey}');
      return const AsyncData<void>(null);
    }
    if (_pending == 0 && seq == _seq && !_unsent) {
      await _finish(seq, result);
    }
    return result.hasError && seq != _seq
        ? const AsyncData<void>(null)
        : result;
  }

  Future<void> _finish(int seq, AsyncValue<void> last) async {
    if (!ref.mounted) return;
    if (_anySucceeded) {
      ref.invalidate(mangaWithIdProvider(mangaId: mangaId));
      final refetch = await AsyncValue.guard(
        () => ref.read(mangaWithIdProvider(mangaId: mangaId).future),
      );
      if (!ref.mounted || seq != _seq || _pending != 0 || _unsent) return;
      if (!last.hasError && refetch.hasError) {
        _awaitingRefetch = true;
        return;
      }
    }
    if (_pending != 0 || _unsent) return;
    state = null;
  }
}

@riverpod
bool? mangaChapterFilterPreference(
  Ref ref, {
  required int mangaId,
  required MangaChapterFilterKind kind,
}) {
  final choice = ref.watch(
    mangaChapterFilterChoiceProvider(mangaId: mangaId, kind: kind),
  );
  if (choice != null) return choice.value;
  final raw = ref.watch(
    mangaMetaValueProvider(mangaId: mangaId, key: kind.metaKey),
  );
  return switch (raw) {
    'true' => true,
    'false' => false,
    'undefined' || 'null' => null,
    _ => switch (kind) {
      MangaChapterFilterKind.unread => ref.watch(
        mangaChapterFilterUnreadProvider,
      ),
      MangaChapterFilterKind.downloaded => ref.watch(
        mangaChapterFilterDownloadedProvider,
      ),
      MangaChapterFilterKind.bookmarked => ref.watch(
        mangaChapterFilterBookmarkedProvider,
      ),
    },
  };
}

@riverpod
int mangaChapterFilterCount(Ref ref, {required int mangaId}) =>
    MangaChapterFilterKind.values
        .where(
          (kind) =>
              ref.watch(
                mangaChapterFilterPreferenceProvider(
                  mangaId: mangaId,
                  kind: kind,
                ),
              ) !=
              null,
        )
        .length;

@riverpod
class MangaChapterFilterMenu extends _$MangaChapterFilterMenu {
  @override
  void build({required int mangaId}) {}

  void setAsDefault() {
    final unread = ref.read(
      mangaChapterFilterPreferenceProvider(
        mangaId: mangaId,
        kind: MangaChapterFilterKind.unread,
      ),
    );
    final downloaded = ref.read(
      mangaChapterFilterPreferenceProvider(
        mangaId: mangaId,
        kind: MangaChapterFilterKind.downloaded,
      ),
    );
    final bookmarked = ref.read(
      mangaChapterFilterPreferenceProvider(
        mangaId: mangaId,
        kind: MangaChapterFilterKind.bookmarked,
      ),
    );
    final sort = ref.read(mangaChapterSortPreferenceProvider(mangaId: mangaId));
    final ascending = ref.read(
      mangaChapterSortDirectionPreferenceProvider(mangaId: mangaId),
    );
    ref.read(mangaChapterFilterUnreadProvider.notifier).update(unread);
    ref.read(mangaChapterFilterDownloadedProvider.notifier).update(downloaded);
    ref.read(mangaChapterFilterBookmarkedProvider.notifier).update(bookmarked);
    ref.read(mangaChapterSortProvider.notifier).update(sort);
    ref.read(mangaChapterSortDirectionProvider.notifier).update(ascending);
  }

  Future<AsyncValue<void>> reset() async {
    final link = ref.keepAlive();
    try {
      final repo = ref.read(mangaBookRepositoryProvider);
      final queue = ref.read(mangaWriteQueueProvider(mangaId: mangaId));
      final filters = [
        for (final kind in MangaChapterFilterKind.values)
          ref.read(
            mangaChapterFilterChoiceProvider(
              mangaId: mangaId,
              kind: kind,
            ).notifier,
          ),
      ];
      final pressed = [for (final filter in filters) filter.choiceSeq];
      final keys = [
        for (final kind in MangaChapterFilterKind.values) kind.metaKey,
        kWebUiSortByMetaKey,
        kWebUiReverseMetaKey,
        MangaMetaKeys.chapterSortAlphabetical.key,
      ];
      if (ref.read(viewOfflineNowProvider) ||
          ref.read(serverUnreachableProvider)) {
        for (final filter in filters) {
          filter.dropUnsent();
        }
        final meta =
            ref.read(mangaWithIdProvider(mangaId: mangaId)).value?.meta ??
            const [];
        return meta.any((m) => keys.contains(m.key))
            ? AsyncValue<void>.error(
                const ChapterResetNeedsConnection(),
                StackTrace.current,
              )
            : const AsyncData<void>(null);
      }
      final result = await queue.add(
        () => AsyncValue.guard(() async {
          for (var i = 0; i < filters.length; i++) {
            if (filters[i].choiceSeq == pressed[i]) filters[i].dropUnsent();
          }
          await repo.deleteMangaMetas(mangaIds: [mangaId], keys: keys);
          ref.invalidate(mangaWithIdProvider(mangaId: mangaId));
          await ref.read(mangaWithIdProvider(mangaId: mangaId).future);
        }),
      );
      if (result.hasError || !ref.mounted) return result;
      for (var i = 0; i < filters.length; i++) {
        filters[i].releaseChoice(pressed[i]);
      }
      return result;
    } finally {
      link.close();
    }
  }
}

/// Personal rating in manga meta: 0 means unrated, 1..5 are stars.
@riverpod
class MangaRating extends _$MangaRating {
  @override
  int build({required int mangaId}) {
    final manga = ref.watch(mangaWithIdProvider(mangaId: mangaId));
    return (manga.value?.metaData.rating ?? 0).clamp(0, 5);
  }

  Future<void> update(int rating) async {
    final next = rating.clamp(0, 5);
    await AsyncValue.guard(
      () => ref
          .read(mangaBookRepositoryProvider)
          .patchMangaMeta(
            mangaId: mangaId,
            key: MangaMetaKeys.rating.key,
            // MangaMetaTypeInput.value is String!; numeric values fail the mutation.
            value: '$next',
          ),
    );
    if (!ref.mounted) return;
    ref.invalidate(mangaWithIdProvider(mangaId: mangaId));
    ref.invalidate(libraryMangaListProvider);
    state = next;
  }
}

/// User tags are a JSON string array in manga meta, distinct from source genres.
@riverpod
class MangaUserTags extends _$MangaUserTags {
  @override
  List<String> build({required int mangaId}) {
    final manga = ref.watch(mangaWithIdProvider(mangaId: mangaId));
    return manga.value?.metaData.userTags ?? const [];
  }

  Future<void> _persist(List<String> tags) async {
    await AsyncValue.guard(
      () => ref
          .read(mangaBookRepositoryProvider)
          .patchMangaMeta(
            mangaId: mangaId,
            key: MangaMetaKeys.tags.key,
            value: jsonEncode(tags),
          ),
    );
    if (!ref.mounted) return;
    ref.invalidate(mangaWithIdProvider(mangaId: mangaId));
    ref.invalidate(libraryMangaListProvider);
    state = tags;
  }

  Future<void> add(String tag) {
    final t = tag.trim();
    if (t.isEmpty || state.contains(t)) return Future.value();
    return _persist([...state, t]);
  }

  Future<void> remove(String tag) =>
      _persist(state.where((t) => t != tag).toList());
}

/// Mounted lists refetch their rows when this changes; the updates list keeps
/// a local paging controller no provider invalidation can reach.
@riverpod
class CustomCoverRevision extends _$CustomCoverRevision {
  @override
  int build() => 0;

  void bump() => state++;
}

@riverpod
class MangaCustomCover extends _$MangaCustomCover {
  @override
  String? build({required int mangaId}) {
    final meta = ref.watch(mangaWithIdProvider(mangaId: mangaId)).value?.meta;
    return meta
        ?.where((m) => m.key == MangaMetaKeys.customCover.key)
        .firstOrNull
        ?.value;
  }

  Future<bool> setCover(String coverUrl) async {
    final result = await AsyncValue.guard(
      () => ref
          .read(mangaBookRepositoryProvider)
          .setCustomCover(mangaId: mangaId, coverUrl: coverUrl),
    );
    if (!ref.mounted || result.hasError) return false;
    state = coverUrl;
    _refreshCovers();
    return true;
  }

  Future<bool> clear() async {
    final result = await AsyncValue.guard(
      () => ref
          .read(mangaBookRepositoryProvider)
          .clearCustomCover(mangaId: mangaId),
    );
    if (!ref.mounted || result.hasError) return false;
    state = null;
    _refreshCovers();
    return true;
  }

  void _refreshCovers() {
    ref.invalidate(mangaWithIdProvider(mangaId: mangaId));
    ref.invalidate(libraryMangaListProvider);
    ref.invalidate(upcomingLibraryMangasProvider);
    ref.invalidate(upcomingPastReleasesProvider);
    ref.invalidate(readingHistoryProvider);
    ref.invalidate(mangaReadingHistoryProvider);
    ref.read(customCoverRevisionProvider.notifier).bump();
  }
}

@riverpod
AsyncValue<List<ChapterDto>?> mangaChapterListWithFilter(
  Ref ref, {
  required int mangaId,
  int? keepChapterId,
  String? readerScanlatorGroup,
}) {
  final chapterList = ref.watch(mangaChapterListProvider(mangaId: mangaId));
  final chapterFilterUnread = ref.watch(
    mangaChapterFilterPreferenceProvider(
      mangaId: mangaId,
      kind: MangaChapterFilterKind.unread,
    ),
  );
  final chapterFilterDownloaded = ref.watch(
    mangaChapterFilterPreferenceProvider(
      mangaId: mangaId,
      kind: MangaChapterFilterKind.downloaded,
    ),
  );
  final chapterFilterBookmark = ref.watch(
    mangaChapterFilterPreferenceProvider(
      mangaId: mangaId,
      kind: MangaChapterFilterKind.bookmarked,
    ),
  );
  final ChapterSort sortedBy =
      ref.watch(mangaChapterSortPreferenceProvider(mangaId: mangaId)) ??
      DBKeys.chapterSort.initial;
  final sortedDirection = ref
      .watch(mangaChapterSortDirectionPreferenceProvider(mangaId: mangaId))
      .ifNull(true);

  final preferredScanlators = ref.watch(
    mangaPreferredScanlatorsProvider(mangaId: mangaId),
  );
  final showAllVersions = ref.watch(
    mangaShowAllScanlatorVersionsProvider(mangaId: mangaId),
  );
  final filterScanlators = preferredScanlators.isNotEmpty && !showAllVersions;
  final offline =
      ref.watch(viewOfflineNowProvider) || ref.watch(serverUnreachableProvider);

  bool applyChapterFilter(ChapterDto chapter) {
    if (chapter.id == keepChapterId) return true;

    if (chapterFilterUnread != null &&
        (chapterFilterUnread ^ !(chapter.user.isRead.ifNull()))) {
      return false;
    }

    if (chapterFilterDownloaded != null &&
        (chapterFilterDownloaded ^ (chapter.user.isDownloaded.ifNull()))) {
      return false;
    }

    if (chapterFilterBookmark != null &&
        (chapterFilterBookmark ^ (chapter.user.isBookmarked.ifNull()))) {
      return false;
    }

    return true;
  }

  return chapterList.copyWithData((data) {
    var list = data ?? const <ChapterDto>[];
    if (readerScanlatorGroup != null) {
      if (filterScanlators) {
        list = filterPreferredScanlators(
          list,
          preferredScanlators,
          keepChapterId: keepChapterId,
        );
      }
      list = applyReaderSessionScanlator(
        list,
        scanlatorGroup: readerScanlatorGroup,
        preferred: preferredScanlators,
        offline: offline,
        keepChapterId: keepChapterId,
      );
    } else if (filterScanlators) {
      list = filterPreferredScanlators(
        list,
        preferredScanlators,
        keepChapterId: keepChapterId,
      );
    }
    return [...list.where(applyChapterFilter)]..sort(
      (first, second) => _compareChapters(
        first,
        second,
        sortedBy: sortedBy,
        ascending: sortedDirection,
      ),
    );
  });
}

int _compareChapters(
  ChapterDto first,
  ChapterDto second, {
  required ChapterSort sortedBy,
  required bool ascending,
}) {
  final key = switch (sortedBy) {
    ChapterSort.fetchedDate => (int.tryParse(first.fetchedAt) ?? 0).compareTo(
      int.tryParse(second.fetchedAt) ?? 0,
    ),
    ChapterSort.source => first.index.compareTo(second.index),
    ChapterSort.uploadDate => (int.tryParse(first.uploadDate) ?? 0).compareTo(
      int.tryParse(second.uploadDate) ?? 0,
    ),
    ChapterSort.chapterNumber => first.chapterNumber.compareTo(
      second.chapterNumber,
    ),
    ChapterSort.alphabetical => first.name.toLowerCase().compareTo(
      second.name.toLowerCase(),
    ),
  };
  // List.sort is unstable; break ties by source order and reverse ties when descending.
  return (key != 0 ? key : first.index.compareTo(second.index)) *
      (ascending ? 1 : -1);
}

/// Details-only entries; reader navigation and bulk actions consume plain chapters.
@riverpod
AsyncValue<List<MangaChapterListEntry>?> mangaChapterListEntries(
  Ref ref, {
  required int mangaId,
}) {
  final allChapters = ref.watch(mangaChapterListProvider(mangaId: mangaId));
  final visibleChapters = ref.watch(
    mangaChapterListWithFilterProvider(mangaId: mangaId),
  );
  final sortedBy =
      ref.watch(mangaChapterSortPreferenceProvider(mangaId: mangaId)) ??
      DBKeys.chapterSort.initial;
  final ascending =
      ref.watch(
        mangaChapterSortDirectionPreferenceProvider(mangaId: mangaId),
      ) ??
      DBKeys.chapterSortDirection.initial;

  return visibleChapters.copyWithData((visible) {
    if (visible == null) return null;
    final sortedAll = [...?allChapters.value]
      ..sort(
        (first, second) => _compareChapters(
          first,
          second,
          sortedBy: sortedBy,
          ascending: ascending,
        ),
      );
    return buildMangaChapterListEntries(
      sortedChapters: sortedAll,
      visibleChapterIds: visible.map((chapter) => chapter.id).toSet(),
      ascending: ascending,
    );
  });
}

/// Preferred-scanlator-filtered but otherwise unfiltered list for bulk actions.
@riverpod
AsyncValue<List<ChapterDto>?> mangaChapterListForBulkActions(
  Ref ref, {
  required int mangaId,
}) {
  final chapterList = ref.watch(mangaChapterListProvider(mangaId: mangaId));
  final preferred = ref.watch(
    mangaPreferredScanlatorsProvider(mangaId: mangaId),
  );
  final showAll = ref.watch(
    mangaShowAllScanlatorVersionsProvider(mangaId: mangaId),
  );
  if (preferred.isEmpty || showAll) return chapterList;
  return chapterList.copyWithData(
    (data) => data == null ? null : filterPreferredScanlators(data, preferred),
  );
}

@riverpod
ChapterDto? firstUnreadInFilteredChapterList(Ref ref, {required int mangaId}) {
  final isAscSorted =
      ref.watch(
        mangaChapterSortDirectionPreferenceProvider(mangaId: mangaId),
      ) ??
      DBKeys.chapterSortDirection.initial;
  final filteredList = ref
      .watch(mangaChapterListWithFilterProvider(mangaId: mangaId))
      .value;
  if (filteredList == null) {
    return null;
  } else {
    if (isAscSorted) {
      return filteredList.firstWhereOrNull(
        (element) => !element.user.isRead.ifNull(true),
      );
    } else {
      return filteredList.lastWhereOrNull(
        (element) => !element.user.isRead.ifNull(true),
      );
    }
  }
}

@riverpod
({ChapterDto? first, ChapterDto? second})? getNextAndPreviousChapters(
  Ref ref, {
  required int mangaId,
  required int chapterId,
  bool shouldAscSort = true,
  String? readerScanlatorGroup,
}) {
  final isAscSorted =
      ref.watch(
        mangaChapterSortDirectionPreferenceProvider(mangaId: mangaId),
      ) ??
      DBKeys.chapterSortDirection.initial;
  final filteredList = ref
      .watch(
        mangaChapterListWithFilterProvider(
          mangaId: mangaId,
          keepChapterId: chapterId,
          readerScanlatorGroup: readerScanlatorGroup,
        ),
      )
      .value;
  if (filteredList == null) {
    return null;
  } else {
    final current = filteredList.indexWhere(
      (element) => element.id == chapterId,
    );
    // Not in the filtered list (e.g. unread-only filter while re-reading):
    // otherwise current == -1 would resolve nextChapter to filteredList[0].
    if (current == -1) return (first: null, second: null);
    final prevChapter = current > 0 ? filteredList[current - 1] : null;
    final nextChapter = current < (filteredList.length - 1)
        ? filteredList[current + 1]
        : null;
    return (
      first: shouldAscSort && isAscSorted ? nextChapter : prevChapter,
      second: shouldAscSort && isAscSorted ? prevChapter : nextChapter,
    );
  }
}

@riverpod
class MangaChapterSort extends _$MangaChapterSort
    with SharedPreferenceEnumClientMixin<ChapterSort> {
  @override
  ChapterSort? build() =>
      initialize(DBKeys.chapterSort, enumList: ChapterSort.values);
}

@riverpod
class MangaChapterSortDirection extends _$MangaChapterSortDirection
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.chapterSortDirection);
}

@riverpod
class MangaChapterDisplayMode extends _$MangaChapterDisplayMode
    with SharedPreferenceEnumClientMixin<ChapterDisplay> {
  @override
  ChapterDisplay? build() =>
      initialize(DBKeys.chapterDisplay, enumList: ChapterDisplay.values);
}

@riverpod
class ChapterSwipeToLeft extends _$ChapterSwipeToLeft
    with SharedPreferenceEnumClientMixin<ChapterSwipeAction> {
  @override
  ChapterSwipeAction? build() => initialize(
    DBKeys.chapterSwipeToLeft,
    enumList: ChapterSwipeAction.values,
  );
}

@riverpod
class ChapterSwipeToRight extends _$ChapterSwipeToRight
    with SharedPreferenceEnumClientMixin<ChapterSwipeAction> {
  @override
  ChapterSwipeAction? build() => initialize(
    DBKeys.chapterSwipeToRight,
    enumList: ChapterSwipeAction.values,
  );
}

@riverpod
class MangaChapterFilterDownloaded extends _$MangaChapterFilterDownloaded
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.chapterFilterDownloaded);
}

@riverpod
class MangaChapterFilterUnread extends _$MangaChapterFilterUnread
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.chapterFilterUnread);
}

@riverpod
class MangaChapterFilterBookmarked extends _$MangaChapterFilterBookmarked
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.chapterFilterBookmarked);
}

@riverpod
class MangaCategoryList extends _$MangaCategoryList {
  @override
  FutureOr<Map<String, CategoryDto>?> build(int mangaId) async {
    final result = await ref
        .watch(mangaBookRepositoryProvider)
        .getMangaCategoryList(mangaId: mangaId);
    return {for (CategoryDto i in (result ?? <CategoryDto>[])) "${i.id}": i};
  }

  Future<void> refresh() async {
    final result = await AsyncValue.guard(
      () => ref
          .read(mangaBookRepositoryProvider)
          .getMangaCategoryList(mangaId: mangaId),
    );
    state = result.copyWithData(
      (data) => {for (CategoryDto i in (data ?? <CategoryDto>[])) "${i.id}": i},
    );
  }
}
