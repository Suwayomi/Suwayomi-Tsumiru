// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../constants/db_keys.dart';
import '../../../global_providers/global_providers.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/logger/logger.dart';
import '../../../utils/misc/toast/toast.dart';
import '../../../utils/network/first_screen_load.dart';
import '../../auth/data/auth_credentials_store.dart';
import '../../manga_book/data/downloads/downloads_repository.dart';
import '../../manga_book/data/manga_book/manga_book_repository.dart';
import '../../manga_book/data/updates/updates_repository.dart';
import '../../manga_book/domain/downloads/downloads_model.dart';
import '../../manga_book/domain/manga/manga_model.dart';
import '../../manga_book/presentation/downloads/controller/downloads_controller.dart';
import '../../settings/presentation/downloads/data/delete_chapters_settings_repository.dart';
import 'background/background_download_controller_shim.dart';
import 'background/background_download_lock.dart';
import 'background/catchup_spec_writer.dart';
import 'background/catchup_work_spec.dart';
import 'offline_awaiting_server_downloads.dart';
import 'offline_background_downloads.dart';
import 'offline_database.dart';
import 'offline_download_permission.dart';
import 'offline_download_providers.dart';
import 'offline_repository.dart';
import 'offline_runtime_storage.dart';
import 'offline_storage_identity.dart';
import 'reconcile_logic.dart';


// Feed-page budget; unreached watermarks fall back to a full keep-rule pass.
const _maxCatchUpPages = 3;

bool _running = false;

/// A catch-up waiting, running or with chapters to pull once the server
/// downloads them: it needs the subscription socket's events.
bool get catchUpNeedsSocket =>
    _passWaiting ||
    _pullWaiting ||
    _running ||
    awaitingServerDownloads.isNotEmpty;

void _changed() => offlineCatchUpActivity.changed();

final _subscriptions = <ProviderSubscription<Object?>>[];

/// Completed and replaced on detach, so what waits for the first screen stops.
var _detached = Completer<void>();

void detachChapterCatchUp() {
  _detached.complete();
  _detached = Completer<void>();
  for (final subscription in _subscriptions) {
    subscription.close();
  }
  _subscriptions.clear();
}

void resetChapterCatchUp() {
  if (_running) throw StateError('Chapter catch-up is still running');
  _drainMissedDuringPass = false;
  awaitingServerDownloads.clear();
  _changed();
}

// Replay drains received mid-pass so newly server-downloaded chapters are pulled promptly.
bool _drainMissedDuringPass = false;

@visibleForTesting
void resetChapterCatchUpStateForTest() {
  _running = false;
  _waitingPass = null;
  _pullWaiting = false;
  _drainMissedDuringPass = false;
  awaitingServerDownloads.clear();
  _changed();
}

@visibleForTesting
void seedAwaitingServerDownloadsForTest(Iterable<int> mangaIds) {
  awaitingServerDownloads
    ..clear()
    ..addAll(mangaIds);
  _changed();
}

@visibleForTesting
void simulateQueueDrainForTest(ProviderContainer container) {
  if (_running) {
    _drainMissedDuringPass = true;
  } else {
    unawaited(pullAfterServerDownloads(container));
  }
}

void initChapterCatchUp(ProviderContainer container) {
  detachChapterCatchUp();
  resetChapterCatchUp();
  // Persist second-hop obligations because the watermark has already passed these manga.
  awaitingServerDownloads.addAll(
    container
            .read(sharedPreferencesProvider)
            .getStringList(
              offlinePreferenceKey(
                container.read,
                DBKeys.offlineCatchUpAwaitingPull,
              ),
            )
            ?.map(int.tryParse)
            .whereType<int>() ??
        const [],
  );
  _changed();
  unawaited(adoptWorkerObligations(container.read));
  final updateSubscription = container.listen(updateRunningSocketProvider, (
    previous,
    next,
  ) {
    final wasRunning = previous?.value ?? false;
    final isRunning = next.value ?? wasRunning;
    if (wasRunning && !isRunning) {
      unawaited(runKeepRuleCatchUp(container));
    }
  });
  _subscriptions.add(updateSubscription);
  // Watching the server queue asks for it, so that waits for the screen on
  // display, as passes do. It is registered before the pass below, so it is in
  // place when that pass runs.
  final current = container
      .read(authCredentialsStoreProvider.notifier)
      .captureSession();
  final detached = _detached;
  unawaited(
    container.read(firstScreenLoadProvider).wait().then((_) {
      if (detached.isCompleted || !current()) return;
      _subscriptions.add(
        container.listen<Map<int, DownloadDto>>(downloadsMapProvider, (
          previous,
          next,
        ) {
          if ((previous?.isNotEmpty ?? false) && next.isEmpty) {
            if (_running) {
              _drainMissedDuringPass = true;
            } else {
              unawaited(pullAfterServerDownloads(container));
            }
          }
        }),
      );
    }),
  );
  unawaited(runKeepRuleCatchUp(container));
}

/// Reads the worker ledger under its lock with freshly reloaded preferences.
Future<bool> adoptWorkerObligations(OfflineRead read) => read(
  offlineRuntimeStorageProvider.notifier,
).track(() => _runWorkerObligations(read));

Future<bool> _runWorkerObligations(OfflineRead read) async {
  final current = read(authCredentialsStoreProvider.notifier).captureSession();
  if (!current() || !downloadPermissionAllowed(read)) return false;
  try {
    final catalogServerId = read(
      sharedPreferencesProvider,
    ).getString(offlineCatalogServerIdKey(read(sharedPreferencesProvider)));
    if (catalogServerId == null) return true;
    final paths = read(offlinePathsProvider);
    final catchupStore = await CatchupStateStore.open();
    if (!current()) return false;
    final ledger = catchupStore.readLedger(catalogServerId);
    if (ledger.pendingServerFetch.isEmpty &&
        ledger.pendingDownloads.isEmpty &&
        ledger.queuedServerRetries.isEmpty &&
        ledger.queuedDownloadRetries.isEmpty) {
      return true;
    }

    final alreadyOwned =
        read(backgroundDownloadControllerProvider).ownedStorageRoot ==
        paths.baseDir;
    final lock = alreadyOwned
        ? null
        : BackgroundDownloadLock(File('${paths.baseDir}/.bg_lock'));
    // Ask the active worker to yield ownership before retrying the lock.
    if (lock != null) {
      var acquired = await lock.acquire('handoff');
      if (!acquired) await lock.requestYield();
      for (var i = 0; !acquired && i < 50; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (!current()) return false;
        acquired = await lock.acquire('handoff');
        if (!acquired) await lock.requestYield();
      }
      if (!acquired) return false;
    }
    try {
      // Reload preferences inside the lock to include the last worker write.
      final lockedStore = await CatchupStateStore.open();
      if (!current()) return false;
      final fresh = lockedStore.readLedger(catalogServerId);
      if (fresh.pendingServerFetch.isEmpty &&
          fresh.pendingDownloads.isEmpty &&
          fresh.queuedServerRetries.isEmpty &&
          fresh.queuedDownloadRetries.isEmpty) {
        return true;
      }
      awaitingServerDownloads.addAll(fresh.pendingServerFetch.values);
      await persistAwaitingServerDownloads(read);
      if (!current()) return false;
      final pending = {...fresh.pendingServerFetch};
      final retries = {...fresh.serverFetchRetries};
      final generations = {...fresh.chapterGenerations};
      final devicePending = {...fresh.pendingDownloads};
      final deviceRetries = {...fresh.downloadRetries};
      final queuedServerRetries = {...fresh.queuedServerRetries};
      final queuedDownloadRetries = {...fresh.queuedDownloadRetries};
      final db = read(offlineDatabaseProvider);
      await db.transaction(() async {
        for (final entry in fresh.pendingDownloads.entries) {
          if ((deviceRetries[entry.key] ?? 0) < catchupMaxChapterAttempts) {
            continue;
          }
          if (!current()) throw StateError('Authentication session changed');
          final chapter = await db.chapterById(entry.key);
          if (chapter == null) continue;
          if (chapter.mangaId == entry.value &&
              chapter.downloadGeneration ==
                  (fresh.chapterGenerations[entry.key] ?? 0) &&
              chapter.deviceState != OfflineDeviceState.downloaded) {
            await db.setChapterDeviceState(entry.key, OfflineDeviceState.error);
          }
          devicePending.remove(entry.key);
          deviceRetries.remove(entry.key);
          if (!pending.containsKey(entry.key) &&
              !retries.containsKey(entry.key)) {
            generations.remove(entry.key);
          }
        }
        for (final entry in {
          ...fresh.pendingServerFetch,
          for (final entry in fresh.pendingDownloads.entries)
            if (fresh.serverFetchRetries.containsKey(entry.key))
              entry.key: entry.value,
        }.entries) {
          if (!current()) throw StateError('Authentication session changed');
          final chapter = await db.chapterById(entry.key);
          if (chapter == null) continue;
          if (chapter.mangaId == entry.value &&
              chapter.downloadGeneration ==
                  (fresh.chapterGenerations[entry.key] ?? 0) &&
              chapter.deviceState != OfflineDeviceState.downloaded) {
            final spent = retries[entry.key] ?? 0;
            for (
              var count = chapter.serverFetchAttempts;
              count < spent;
              count++
            ) {
              await db.incrementServerFetchAttempts(entry.key);
            }
          }
          pending.remove(entry.key);
          retries.remove(entry.key);
          if (!devicePending.containsKey(entry.key) &&
              !deviceRetries.containsKey(entry.key)) {
            generations.remove(entry.key);
          }
        }
        for (final key in {
          ...fresh.queuedServerRetries.keys,
          ...fresh.queuedDownloadRetries.keys,
        }) {
          if (!current()) throw StateError('Authentication session changed');
          final parts = key.split(':');
          if (parts.length != 2) continue;
          final chapterId = int.tryParse(parts[0]);
          final generation = int.tryParse(parts[1]);
          if (chapterId == null || generation == null) continue;
          final chapter = await db.chapterById(chapterId);
          if (chapter == null) continue;
          if (!current()) throw StateError('Authentication session changed');
          final ownsChapter =
              chapter.downloadGeneration == generation &&
              chapter.deviceState != OfflineDeviceState.downloaded;
          final spent = queuedServerRetries[key] ?? 0;
          if (ownsChapter) {
            for (
              var count = chapter.serverFetchAttempts;
              count < spent;
              count++
            ) {
              await db.incrementServerFetchAttempts(chapterId);
            }
          }
          queuedServerRetries.remove(key);
          if ((queuedDownloadRetries[key] ?? 0) >= catchupMaxChapterAttempts) {
            if (ownsChapter) {
              await db.setChapterDeviceState(
                chapterId,
                OfflineDeviceState.error,
              );
            }
            queuedDownloadRetries.remove(key);
          }
        }
      });
      if (!current()) return false;
      if (!await writeCatchupWorkSpec(read) || !current()) return false;
      await lockedStore.writeLedger(
        catalogServerId,
        fresh.copyWith(
          chapterGenerations: generations,
          pendingDownloads: devicePending,
          downloadRetries: deviceRetries,
          pendingServerFetch: pending,
          serverFetchRetries: retries,
          queuedServerRetries: queuedServerRetries,
          queuedDownloadRetries: queuedDownloadRetries,
          idleServerFetchRuns: 0,
        ),
      );
    } finally {
      await lock?.release();
    }
    return true;
  } catch (e) {
    logger.w('Offline: adopting worker obligations failed: $e');
    return false;
  }
}

// A pass or pull waiting to run; later triggers join it instead of queueing
// behind it. A pass waits for the download service to stop, and at launch for
// the screen on display. One waiting since before a detach is not joined.
Completer<void>? _waitingPass;
bool get _passWaiting => identical(_waitingPass, _detached);
bool _pullWaiting = false;

/// Waits outside [OfflineRuntimeStorage.track], which a storage switch drains
/// within seconds, for the download service to stop by itself: each revisited
/// manga takes the download lock, which would pause it.
Future<void Function()> _holdWhenServiceIdle(
  ProviderContainer container,
  String reason,
) {
  final current = container
      .read(authCredentialsStoreProvider.notifier)
      .captureSession();
  return container
      .read(backgroundDownloadControllerProvider)
      .holdWhenServiceIdle(reason: reason, keepWaiting: current);
}

/// Single-flight; update triggers wait for the next pass, while drain events replay at this pass end.
///
/// A pass waits until the server answered the screen on display: its queries
/// slowed that screen's own on the server. It holds the download service from
/// the start, so that downloads left from the last run do not go first.
Future<void> runKeepRuleCatchUp(ProviderContainer container) async {
  if (_passWaiting) return;
  final detached = _waitingPass = _detached;
  _changed();
  void Function()? release;
  try {
    final firstScreen = container.read(firstScreenLoadProvider);
    release = await _holdWhenServiceIdle(container, 'catch-up');
    if (!firstScreen.isSettled) {
      await Future.any([firstScreen.wait(), detached.future]);
    }
  } finally {
    if (identical(_waitingPass, detached)) _waitingPass = null;
    _changed();
  }
  try {
    if (detached.isCompleted) return;
    await container
        .read(offlineRuntimeStorageProvider.notifier)
        .track(() => _runRunKeepRuleCatchUp(container));
  } finally {
    release();
  }
}

Future<void> _runRunKeepRuleCatchUp(ProviderContainer container) async {
  final current = container
      .read(authCredentialsStoreProvider.notifier)
      .captureSession();
  if (!current() || !downloadPermissionAllowed(container.read)) return;
  if (_running) return;
  if (!container.read(offlineServerAccessProvider)) return;
  _running = true;
  _changed();
  try {
    final keepRuleManga = {
      for (final m
          in await container.read(offlineDatabaseProvider).libraryManga())
        if (m.keepRule != OfflineKeepRule.off) m.id,
    };
    if (!current()) return;
    final stuckMangaIds = {
      for (final c in await container
          .read(offlineDatabaseProvider)
          .chaptersInState(OfflineDeviceState.error))
        if (c.serverFetchAttempts >= catchupMaxChapterAttempts &&
            (keepRuleManga.contains(c.mangaId) || c.pinned))
          c.mangaId,
    };
    if (!current()) return;
    if (keepRuleManga.isEmpty) {
      if (stuckMangaIds.isNotEmpty) {
        await _syncAndReconcile(container, stuckMangaIds, current);
        if (!current()) return;
        await container.read(downloadStarterProvider)();
      }
      await _pullAwaiting(container, current);
      if (current() && _drainMissedDuringPass) {
        _drainMissedDuringPass = false;
        await _pullAwaiting(container, current);
      }
      return;
    }

    final prefs = container.read(sharedPreferencesProvider);
    final watermark =
        prefs.getInt(
          offlinePreferenceKey(container.read, DBKeys.offlineCatchUpWatermark),
        ) ??
        0;

    final scan = await touchedSinceWatermark(
      fetchPage: (pageNo) async {
        if (!current()) return null;
        final page = await container
            .read(updatesRepositoryProvider)
            .getRecentChaptersPage(pageNo: pageNo);
        final nodes = page?.nodes;
        if (nodes == null) return null;
        return [
          for (final n in nodes)
            (mangaId: n.mangaId, fetchedAt: int.tryParse(n.fetchedAt) ?? 0),
        ];
      },
      keepRuleManga: keepRuleManga,
      watermark: watermark,
    );
    if (!current()) return;
    final feedTouched = scan.sawWatermark ? scan.touched : keepRuleManga;
    // Server download state can change without a feed entry; always revisit outstanding pulls.
    final touched = {
      ...feedTouched,
      ...awaitingServerDownloads.where(keepRuleManga.contains),
      ...stuckMangaIds,
    };
    final allSynced = await _syncAndReconcile(container, touched, current);

    // Advance the watermark only after every manga succeeds so skipped work remains retryable.
    if (!current()) return;
    if (allSynced && scan.newestFetchedAt > watermark) {
      await prefs.setInt(
        offlinePreferenceKey(container.read, DBKeys.offlineCatchUpWatermark),
        scan.newestFetchedAt,
      );
    }
    if (!current()) return;
    if (touched.isNotEmpty) {
      await container.read(downloadStarterProvider)();
    }
    await _pullAwaiting(container, current, skip: touched);
    // Replay a drain deferred during this pass so newly available server copies are not stranded.
    if (current() && _drainMissedDuringPass) {
      _drainMissedDuringPass = false;
      await _pullAwaiting(container, current);
    }
    if (!current()) return;
    await writeCatchupWorkSpec(container.read);
  } catch (e) {
    logger.w('Offline: chapter catch-up pass failed: $e');
  } finally {
    _running = false;
    _changed();
  }
}

/// Pulls server-fetch obligations after queue drain; mid-pass drain events replay at pass end.
Future<void> pullAfterServerDownloads(ProviderContainer container) async {
  // A waiting pass pulls at its end.
  if (_pullWaiting || _passWaiting) return;
  _pullWaiting = true;
  _changed();
  final void Function() release;
  try {
    release = await _holdWhenServiceIdle(container, 'server-pull');
  } finally {
    _pullWaiting = false;
    _changed();
  }
  try {
    await container
        .read(offlineRuntimeStorageProvider.notifier)
        .track(() => _runPullAfterServerDownloads(container));
  } finally {
    release();
  }
}

Future<void> _runPullAfterServerDownloads(ProviderContainer container) async {
  final current = container
      .read(authCredentialsStoreProvider.notifier)
      .captureSession();
  if (!current() || !downloadPermissionAllowed(container.read)) return;
  if (_running) return;
  _running = true;
  _changed();
  try {
    await _pullAwaiting(container, current);
    if (current() && _drainMissedDuringPass) {
      _drainMissedDuringPass = false;
      await _pullAwaiting(container, current);
    }
  } finally {
    _running = false;
    _changed();
  }
}

Future<void> _pullAwaiting(
  ProviderContainer container,
  bool Function() current, {
  Set<int> skip = const {},
}) async {
  if (!current() || !downloadPermissionAllowed(container.read)) return;
  if (awaitingServerDownloads.isEmpty) return;
  if (!container.read(offlineServerAccessProvider)) return;
  var pulled = false;
  // Persist each consumed obligation separately so a crash preserves the unprocessed remainder.
  for (final mangaId in {...awaitingServerDownloads}) {
    if (!current() || !downloadPermissionAllowed(container.read)) return;
    if (skip.contains(mangaId)) continue;
    pulled = true;
    awaitingServerDownloads.remove(mangaId);
    // Reconciliation may create a fresh obligation for the same manga; preserve it.
    final ok = await _syncAndReconcile(container, {mangaId}, current);
    if (!current()) return;
    if (!ok) awaitingServerDownloads.add(mangaId);
    await persistAwaitingServerDownloads(container.read);
  }
  if (!current()) return;
  if (pulled) await container.read(downloadStarterProvider)();
}

/// Re-includes watermark-second ties; sawWatermark false means the unscanned tail is unknown.
@visibleForTesting
Future<({Set<int> touched, int newestFetchedAt, bool sawWatermark})>
touchedSinceWatermark({
  required Future<List<({int mangaId, int fetchedAt})>?> Function(int pageNo)
  fetchPage,
  required Set<int> keepRuleManga,
  required int watermark,
}) async {
  final touched = <int>{};
  var newest = watermark;
  // First run seeds one page, then falls back to the full keep-rule pass.
  final pageBudget = watermark == 0 ? 1 : _maxCatchUpPages;
  for (var page = 0; page < pageBudget; page++) {
    final nodes = await fetchPage(page);
    if (nodes == null) break;
    if (nodes.isEmpty) {
      return (touched: touched, newestFetchedAt: newest, sawWatermark: true);
    }
    for (final node in nodes) {
      if (node.fetchedAt < watermark) {
        return (touched: touched, newestFetchedAt: newest, sawWatermark: true);
      }
      newest = math.max(newest, node.fetchedAt);
      if (keepRuleManga.contains(node.mangaId)) touched.add(node.mangaId);
    }
    if (nodes.length < updatesPageSize) {
      return (touched: touched, newestFetchedAt: newest, sawWatermark: true);
    }
  }
  return (touched: touched, newestFetchedAt: newest, sawWatermark: false);
}

/// Fetches fresh server state before reconciling; stale isDownloaded flags can misroute either hop.
/// Starts queued downloads immediately after reconciliation.
Future<void> syncAndReconcileMangaSet(
  ProviderContainer container,
  Set<int> mangaIds, {
  bool userInitiated = false,
}) async {
  if (mangaIds.isEmpty) return;
  if (!container.read(offlineActiveProvider)) return;
  final current = container
      .read(authCredentialsStoreProvider.notifier)
      .captureSession();
  if (!current() || !downloadPermissionAllowed(container.read)) return;
  await _syncAndReconcile(container, mangaIds, current);
  if (!current()) return;
  try {
    await writeCatchupWorkSpec(container.read);
  } catch (e) {
    logger.w('Offline: work spec after bulk keep-rule change failed: $e');
  }
  if (!current()) return;
  await container.read(downloadStarterProvider)(userInitiated: userInitiated);
}

/// Retries failed device chapters; a null [chapterIds] retries all of them.
Future<void> retryDeviceChapters(WidgetRef ref, {List<int>? chapterIds}) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  final toast = container.read(toastProvider);
  final result = await AsyncValue.guard(
    () => _retryDeviceChapters(container, chapterIds),
  );
  result.showToastOnError(toast);
}

Future<void> _retryDeviceChapters(
  ProviderContainer container,
  List<int>? chapterIds,
) async {
  final current = container
      .read(authCredentialsStoreProvider.notifier)
      .captureSession();
  if (!current() || !container.read(offlineActiveProvider)) return;
  final failed = [
    for (final chapter in await container
        .read(offlineDatabaseProvider)
        .chaptersInState(OfflineDeviceState.error))
      if (chapterIds == null || chapterIds.contains(chapter.id)) chapter,
  ];
  if (failed.isEmpty) return;
  final generations = <int, Map<int, int>>{};
  for (final chapter in failed) {
    (generations[chapter.mangaId] ??= {})[chapter.id] =
        chapter.downloadGeneration;
  }
  await container.read(offlineRuntimeStorageProvider.notifier).track(() async {
    await verifyDownloadPermission(container.read);
    if (!current()) return;
    Object? firstError;
    for (final entry in generations.entries) {
      if (!current()) return;
      try {
        await _retryManga(container, entry.key, entry.value, current);
      } catch (error) {
        firstError ??= error;
        logger.w('Offline: retry skipped manga ${entry.key}: $error');
      }
    }
    if (!current()) return;
    try {
      await writeCatchupWorkSpec(container.read);
    } catch (e) {
      logger.w('Offline: work spec after retry failed: $e');
    }
    if (!current()) return;
    await container.read(downloadStarterProvider)(userInitiated: true);
    if (firstError != null) throw firstError;
  });
}

Future<void> _retryManga(
  ProviderContainer container,
  int mangaId,
  Map<int, int> generations,
  bool Function() current,
) async {
  final sync = container.read(offlineSyncProvider);
  final chapters = await container
      .read(mangaBookRepositoryProvider)
      .getStoredChapterList(mangaId);
  if (!current()) return;
  if (chapters == null || sync == null) {
    throw StateError('The chapter list could not be loaded');
  }
  final newlyRead = await sync.syncChapters(chapters);
  if (!current()) return;
  final resets = await _markRetriedChapters(
    container.read(offlineDatabaseProvider),
    mangaId,
    generations,
  );
  if (!current()) return;
  var queued = false;
  try {
    queued = await _reconcileTracked(
      container,
      mangaId,
      current,
      newlyReadChapterIds: newlyRead,
    );
  } catch (_) {
    await _registerPendingPull(container, mangaId, current);
    rethrow;
  }
  if (!queued) await _registerPendingPull(container, mangaId, current);
  await _queueRetriedServerCopies(container, resets, current);
}

// The storage cap can stop the reconcile before a retried chapter with a server copy.
Future<void> _queueRetriedServerCopies(
  ProviderContainer container,
  Map<int, int> resets,
  bool Function() current,
) async {
  final coordinator = container.read(offlineDownloadCoordinatorProvider);
  if (coordinator == null) return;
  final db = container.read(offlineDatabaseProvider);
  for (final entry in resets.entries) {
    if (!current()) return;
    final chapter = await db.chapterById(entry.key);
    if (chapter == null ||
        chapter.downloadGeneration != entry.value ||
        chapter.deviceState != OfflineDeviceState.none) {
      continue;
    }
    if (!chapter.serverIsDownloaded) {
      final manga = await db.mangaById(chapter.mangaId);
      if (!isLocalSourceId(manga?.sourceId)) continue;
    }
    await coordinator.queueChapter(entry.key, expectedGeneration: entry.value);
  }
}

// The retried chapters are already none, so the next pull must pick the manga up.
Future<void> _registerPendingPull(
  ProviderContainer container,
  int mangaId,
  bool Function() current,
) async {
  if (!current()) return;
  awaitingServerDownloads.add(mangaId);
  await persistAwaitingServerDownloads(container.read);
}

Future<Map<int, int>> _markRetriedChapters(
  OfflineDatabase db,
  int mangaId,
  Map<int, int> generations,
) => db.transaction<Map<int, int>>(() async {
  final manga = await (db.select(
    db.offlineMangas,
  )..where((t) => t.id.equals(mangaId))).getSingleOrNull();
  if (manga == null) return <int, int>{};
  final chapters = await db.chaptersForManga(mangaId);
  final retried = {
    for (final c in chapters)
      if (generations[c.id] == c.downloadGeneration &&
          c.deviceState == OfflineDeviceState.error)
        c.id,
  };
  if (retried.isEmpty) return <int, int>{};
  final resets = <int, int>{};
  final wanted = desiredChapterIds(
    [
      for (final c in chapters)
        if (retried.contains(c.id))
          c.copyWith(deviceState: OfflineDeviceState.none)
        else
          c,
    ],
    manga.keepRule,
    manga.keepUnreadCount,
    sortAxis: manga.chapterSortMode,
  );
  for (final chapter in chapters) {
    if (!retried.contains(chapter.id)) continue;
    resets[chapter.id] = await db.bumpChapterGeneration(chapter.id);
    await db.setChapterDeviceState(chapter.id, OfflineDeviceState.none);
    await db.resetServerFetchAttempts(chapter.id);
    if (!wanted.contains(chapter.id) && !chapter.pinned) {
      await db.setChapterPinned(chapter.id, true);
    }
  }
  return resets;
});

// Process manga sequentially to keep a large catch-up behind the UI.
Future<bool> _syncAndReconcile(
  ProviderContainer container,
  Set<int> mangaIds,
  bool Function() current,
) async {
  var allSynced = true;
  for (final mangaId in mangaIds) {
    if (!current()) return false;
    try {
      final sync = container.read(offlineSyncProvider);
      final chapters = await container
          .read(mangaBookRepositoryProvider)
          .getStoredChapterList(mangaId);
      if (!current()) return false;
      if (chapters == null || sync == null) {
        allSynced = false;
        continue;
      }
      final newlyRead = await sync.syncChapters(chapters);
      if (!current()) return false;
      if (!await _reconcileTracked(
        container,
        mangaId,
        current,
        newlyReadChapterIds: newlyRead,
      )) {
        allSynced = false;
      }
    } catch (e) {
      // Never evict against a chapter list whose fetch failed.
      allSynced = false;
      logger.w('Offline: catch-up skipped manga $mangaId: $e');
    }
  }
  return allSynced;
}

/// Tracks server-fetch obligations; false on failed enqueue prevents watermark advancement.
Future<bool> _reconcileTracked(
  ProviderContainer container,
  int mangaId,
  bool Function() current, {
  Set<int> newlyReadChapterIds = const {},
}) async {
  if (!current() || !downloadPermissionAllowed(container.read)) return false;
  final manager = container.read(offlineDownloadManagerProvider);
  final coordinator = container.read(offlineDownloadCoordinatorProvider);
  if (manager == null || coordinator == null) return false;
  final watch = Stopwatch()..start();
  // Worker obligations can change the chapter states the plan reads.
  if (await adoptWorkerObligations(container.read)) {
    if (!current()) return false;
    // The plan only decides whether to wait for the lock; the locked
    // reconcile reads the settings and protections again.
    final preview = await previewMangaReconcile(
      db: container.read(offlineDatabaseProvider),
      nets: container.read(safetyNetConfigProvider),
      mangaId: mangaId,
      serverDownloads: true,
      sessionProtected: container.read(sessionReadChaptersProvider),
      deleteWhileReadingSlots: container
          .read(localDeleteSettingsProvider)
          .deleteWhileReading,
      newlyReadChapterIds: newlyReadChapterIds,
      downloadProtectionWindow:
          container.read(localDownloadProtectionWindowProvider) ?? false,
    );
    if (!preview.effective) {
      logReconcileTiming(
        'skip mangaId=$mangaId from=catch-up '
        'planMs=${watch.elapsedMilliseconds}',
      );
      return current();
    }
  }
  final planMs = watch.elapsedMilliseconds;
  final reconciled = await container
      .read(backgroundDownloadControllerProvider)
      .withOwnership(() async {
        if (!current()) return false;
        if (!await adoptWorkerObligations(container.read)) return false;
        var enqueueFailed = false;
        await reconcileMangaCore(
          verifyPermission: () => verifyDownloadPermission(container.read),
          onPermissionDenied: () async {
            if (current()) await pauseDownloadsForPermission(container.read);
          },
          isCurrent: current,
          db: container.read(offlineDatabaseProvider),
          repo: container.read(offlineRepositoryProvider),
          manager: manager,
          coordinator: coordinator,
          nets: container.read(safetyNetConfigProvider),
          mangaId: mangaId,
          sessionProtected: container.read(sessionReadChaptersProvider),
          deleteWhileReadingSlots: container
              .read(localDeleteSettingsProvider)
              .deleteWhileReading,
          newlyReadChapterIds: newlyReadChapterIds,
          downloadProtectionWindow:
              container.read(localDownloadProtectionWindowProvider) ?? false,
          enqueueServerDownload: (ids) async {
            if (!current()) throw StateError('Authentication session changed');
            try {
              await container
                  .read(downloadsRepositoryProvider)
                  .addChaptersBatchToDownloadQueue(ids);
              // Failed enqueues create no drain edge to retry an obligation.
              if (!current()) {
                throw StateError('Authentication session changed');
              }
              awaitingServerDownloads.add(mangaId);
            } catch (_) {
              enqueueFailed = true;
              rethrow;
            }
          },
          waitingChapterIds: () async {
            if (!current()) throw StateError('Authentication session changed');
            try {
              final waiting = await container
                  .read(downloadsRepositoryProvider)
                  .getWaitingChapterIds();
              if (!current()) {
                throw StateError('Authentication session changed');
              }
              return waiting;
            } catch (_) {
              enqueueFailed = true;
              rethrow;
            }
          },
          removeFromWorker: (id, gen) async {
            if (!current()) throw StateError('Authentication session changed');
            final ctrl = container.read(backgroundDownloadControllerProvider);
            await ctrl.onRemoved(id);
            if (!current()) throw StateError('Authentication session changed');
            await ctrl.recordChapterDeleted(id, gen);
          },
        );
        if (!current()) return false;
        await persistAwaitingServerDownloads(container.read);
        return current() && !enqueueFailed;
      });
  logReconcileTiming(
    'locked mangaId=$mangaId from=catch-up planMs=$planMs '
    'totalMs=${watch.elapsedMilliseconds}',
  );
  return reconciled;
}
