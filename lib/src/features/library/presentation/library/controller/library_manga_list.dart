// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../features/offline/data/offline_cover_warmer.dart';
import '../../../../../features/offline/data/offline_read_fallback.dart';
import '../../../../../features/offline/data/offline_repository.dart';
import '../../../../../features/offline/data/offline_runtime_storage.dart';
import '../../../../../features/offline/data/offline_storage_location.dart';
import '../../../../../features/offline/data/offline_sync.dart';
import '../../../../../features/offline/data/server_reachability.dart';
import '../../../../../utils/crash/diagnostics.dart';
import '../../../../../utils/crash/redact_tokens.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../widgets/manga_cover/providers/manga_cover_providers.dart';
import '../../../../auth/data/auth_credentials_store.dart';
import '../../../../manga_book/domain/manga/manga_model.dart';
import '../../../data/category_repository.dart';

part 'library_manga_list.g.dart';

@riverpod
Future<List<MangaDto>?> libraryMangaList(Ref ref) async {
  final sessionCurrent = watchAuthSession(ref);
  bool current() => ref.mounted && sessionCurrent();
  if (!current()) return null;
  final offlineDb = ref.watch(offlineReadDatabaseProvider);
  final categoryRepository = ref.watch(categoryRepositoryProvider);
  // Only the optional continue-reading button needs the costly first-unread query.
  final withFirstUnread = ref
      .watch(showContinueReadingButtonProvider)
      .ifNull(false);
  // Capture dependencies before awaiting; this provider may be disposed during the fetch.
  final reachability = ref.read(serverUnreachableProvider.notifier);
  var sync = ref.read(offlineSyncProvider);
  final coverWarmer = ref.read(offlineCoverWarmerProvider.notifier);
  final postWork = ref.read(libraryPostWorkQueueProvider);
  // Capture generation before fetching to order this response against progress push acknowledgements.
  final fetchGen =
      ref.read(offlineRuntimeStorageProvider)?.db.syncGeneration ?? 0;
  // Never mirror catalog echoes: that reapplies unread corrections and loses timestamp/chapter details.
  var fromServer = false;
  List<MangaDto>? list;
  var mirrored = false;
  // Runs again once offline storage is ready when the list arrived before it;
  // that run supersedes the covers-only one.
  void startPostWork() {
    final mangas = list;
    final mirror = sync;
    if (mirrored || mangas == null || !fromServer || !current()) return;
    mirrored = mirror != null;
    final watch = Stopwatch()..start();
    var written = 0;
    var skipped = 0;
    // Covers warm after the mirror within the same run; time the mirror alone.
    int? mirrorMs;
    // Read once the previous run has finished writing, before the first series.
    Future<MirrorState>? state;
    Future<void> mirrorManga(MangaDto manga) async {
      final known = await (state ??= mirror!.mirrorState());
      if (await mirror!.syncManga(
        manga,
        fetchedAtGen: fetchGen,
        known: known,
      )) {
        written++;
      } else {
        skipped++;
      }
    }

    final run = postWork.start(
      isCurrent: sessionCurrent,
      mangas: mangas,
      sync: mirror == null ? null : mirrorManga,
      prune: mirror == null
          ? null
          : () => mirror.pruneRemovedLibraryManga(mangas),
      // Warm covers even for unopened series so they remain available offline.
      warmCovers: () {
        mirrorMs = watch.elapsedMilliseconds;
        return coverWarmer.warmLibraryCovers(mangas);
      },
    );
    unawaited(
      run.whenComplete(() {
        if (mirror == null) return;
        recordDetail(
          '[${DateTime.now().toIso8601String()}] library-mirror: '
          'manga=${mangas.length} written=$written skipped=$skipped '
          'ms=${mirrorMs ?? watch.elapsedMilliseconds}\n',
        );
      }),
    );
  }

  ref.listen(offlineSyncProvider, (_, next) {
    sync = next;
    if (next != null) startPostWork();
  });
  ref.watch(offlineMediaStateProvider);
  final offlineFirst =
      ref.watch(viewOfflineNowProvider) || ref.watch(serverUnreachableProvider);
  final mediaAvailable =
      offlineDb == null || await offlineMediaAvailable(ref.read);
  final fetchWatch = Stopwatch()..start();
  try {
    list = await libraryWithOfflineFallback(
      fetch: () async {
        final r = await categoryRepository.getAllLibraryMangas(
          withFirstUnread: withFirstUnread,
        );
        fromServer = true;
        return r;
      },
      db: offlineDb,
      offlineEnabled: offlineDb != null && mediaAvailable,
      offlineFirst: offlineFirst,
      // Defer reachability changes until after build; Riverpod forbids provider writes during build.
      onReachability: (reachable) {
        Future(() {
          try {
            if (current()) {
              reachability.set(!reachable, reason: 'library-fetch');
            }
          } catch (_) {}
        });
      },
    );
  } catch (e) {
    // Connection errors bypass the provider-failure log.
    recordDiagnostic(
      redactTokens(
        '[${DateTime.now().toIso8601String()}] library-list: failed '
        'offlineFirst=$offlineFirst ms=${fetchWatch.elapsedMilliseconds} '
        'error=${e.runtimeType}: $e\n',
      ),
    );
    rethrow;
  }
  if (!current()) return null;
  recordDiagnostic(
    '[${DateTime.now().toIso8601String()}] library-list: '
    'source=${fromServer ? 'server' : 'catalog'} manga=${list?.length} '
    'offlineFirst=$offlineFirst ms=${fetchWatch.elapsedMilliseconds}\n',
  );
  startPostWork();
  return list;
}

/// Ids of the library series with duplicate chapters; only the duplicate-chapters filter reads them.
///
/// The library list leaves the field out because it is its costliest on H2.
/// Only watched while that filter is set, this complementary request follows
/// each library refetch. Null offline: the filter then counts no series as
/// having duplicates, as with a catalog-served list. A failure is an error, as
/// that answer would show an empty library.
@riverpod
Future<Set<int>?> libraryDuplicateChapterIds(Ref ref) async {
  final sessionCurrent = watchAuthSession(ref);
  final categoryRepository = ref.watch(categoryRepositoryProvider);
  final offline =
      ref.watch(viewOfflineNowProvider) || ref.watch(serverUnreachableProvider);
  final list = await ref.watch(libraryMangaListProvider.future);
  if (offline || list == null || !ref.mounted || !sessionCurrent()) {
    return null;
  }
  final watch = Stopwatch()..start();
  try {
    final ids = await categoryRepository.getLibraryDuplicateChapterIds();
    if (ids == null) throw StateError('Incomplete duplicate chapters answer');
    recordDiagnostic(
      '[${DateTime.now().toIso8601String()}] library-duplicates: '
      'ids=${ids.length} ms=${watch.elapsedMilliseconds}\n',
    );
    return ids;
  } catch (e) {
    recordDiagnostic(
      redactTokens(
        '[${DateTime.now().toIso8601String()}] library-duplicates: failed '
        'ms=${watch.elapsedMilliseconds} error=${e.runtimeType}: $e\n',
      ),
    );
    rethrow;
  }
}

/// Mirrors fresh libraries into the offline catalog once the list has painted.
///
/// Starting every series' transaction in the same burst as the first content
/// frame competed with it on the UI isolate; series now sync one at a time,
/// then covers warm, so visible covers are not queued behind offline ones.
///
/// The library refetches often (leaving the reader, changing categories), and
/// a mirror over a few hundred series takes seconds. A newer run stops the
/// older one before its next series and mirrors once that one has stopped, so
/// an older list never writes over newer details or puts back a series the
/// newer one pruned. Cover warming is not ordered: the warmer skips covers
/// already cached or in flight.
class LibraryPostWorkQueue {
  int _generation = 0;
  Future<void> _mirrorTail = Future.value();

  Future<void> start({
    required bool Function() isCurrent,
    required List<MangaDto> mangas,
    required Future<void> Function(MangaDto manga)? sync,
    required Future<void> Function()? prune,
    required Future<void> Function() warmCovers,
    @visibleForTesting Future<void> Function()? afterPaint,
  }) async {
    final generation = ++_generation;
    bool latest() => generation == _generation && isCurrent();
    final previous = _mirrorTail;
    final mirrored = Completer<void>();
    _mirrorTail = mirrored.future;
    try {
      await (afterPaint ?? _afterNextFrame)();
      await previous;
      if (!latest()) return;
      final pruning = prune == null ? null : _reported(prune);
      if (sync != null) {
        for (final manga in mangas) {
          if (!latest()) break;
          await _reported(() => sync(manga));
        }
      }
      await pruning;
    } finally {
      mirrored.complete();
    }
    if (!latest()) return;
    await _reported(warmCovers);
  }
}

/// Outlives the library list, whose rebuilds start the runs it orders.
@Riverpod(keepAlive: true)
LibraryPostWorkQueue libraryPostWorkQueue(Ref ref) => LibraryPostWorkQueue();

// Fire-and-forget work must still reach the crash log when it fails.
Future<void> _reported(Future<void> Function() work) => work().catchError(
  (Object error, StackTrace stack) =>
      Zone.current.handleUncaughtError(error, stack),
);

// Bounded so a backgrounded app, which renders no frames, still syncs.
Future<void> _afterNextFrame() async {
  try {
    await SchedulerBinding.instance.endOfFrame.timeout(
      const Duration(milliseconds: 500),
    );
  } catch (_) {}
}
