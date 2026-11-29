// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart'
    show Notifier, NotifierProvider, Provider;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../features/offline/data/offline_cover_warmer.dart';
import '../../../../../features/offline/data/offline_read_fallback.dart';
import '../../../../../features/offline/data/offline_repository.dart';
import '../../../../../features/offline/data/server_reachability.dart';
import '../../../../../features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import '../../../../../features/settings/presentation/server/widget/credential_popup/login_credentials_popup.dart';
import '../../../../../global_providers/global_providers.dart';
import '../../../../../utils/crash/diagnostics.dart';
import '../../../../../utils/crash/redact_tokens.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../widgets/manga_cover/providers/manga_cover_providers.dart';
import '../../../../auth/data/auth_credentials_store.dart';
import '../../../../manga_book/domain/manga/manga_model.dart';
import '../../../data/category_repository.dart';
import '../../../data/library_snapshot_store.dart';
import '../../../data/startup_handoff.dart';

part 'library_manga_list.g.dart';

typedef LibraryFetch = ({List<MangaDto>? list, bool fromServer});

typedef LibraryStartupHandoff = StartupHandoff<LibraryFetch>;

/// True while the library on screen is the cold-start snapshot and the server
/// has not answered yet, so the screen can show it is refreshing.
class LibraryShowsSnapshot extends Notifier<bool> {
  @override
  bool build() => false;

  void set(bool value) {
    if (state != value) state = value;
  }
}

final libraryShowsSnapshotProvider =
    NotifierProvider<LibraryShowsSnapshot, bool>(LibraryShowsSnapshot.new);

/// One per session container, so a new account starts without a claim.
final libraryStartupHandoffProvider = Provider<LibraryStartupHandoff>(
  (ref) => LibraryStartupHandoff(),
);

typedef LibrarySnapshots = ({LibrarySnapshotStore store, String scope});

/// The snapshot store and this session's scope in it, which separates servers
/// and accounts sharing one device; null without file storage or settings.
LibrarySnapshots? librarySnapshotsFor(Ref ref) {
  final store = ref.read(librarySnapshotStoreProvider);
  if (store == null) return null;
  try {
    final binding = ref
        .read(authCredentialsStoreProvider)
        .value
        ?.accountBinding;
    final scope = [
      ref.read(serverExternalUrlProvider) ?? '',
      ref.read(authTypeKeyProvider)?.name ?? '',
      ref.read(authUsernameProvider) ?? '',
      binding?.catalogId ?? '',
      binding?.userId ?? '',
    ].join('|');
    return (store: store, scope: scope);
  } catch (_) {
    return null;
  }
}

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
  final sync = ref.read(offlineSyncProvider);
  final coverWarmer = ref.read(offlineCoverWarmerProvider.notifier);
  final snapshots = librarySnapshotsFor(ref);
  final handoff = ref.read(libraryStartupHandoffProvider);
  final showsSnapshot = ref.read(libraryShowsSnapshotProvider.notifier);
  // Deferred: providers may not change others while they build.
  void markSnapshot(bool value) => Future(() {
    try {
      showsSnapshot.set(value);
    } catch (_) {}
  });
  // Capture generation before fetching to order this response against progress push acknowledgements.
  var fetchGen = sync?.syncGeneration ?? 0;
  final offlineFirst =
      ref.watch(viewOfflineNowProvider) || ref.watch(serverUnreachableProvider);

  // Never mirror catalog echoes: that reapplies unread corrections and loses timestamp/chapter details.
  Future<LibraryFetch> fetch() async {
    var fromServer = false;
    final list = await libraryWithOfflineFallback(
      fetch: () async {
        final r = await categoryRepository.getAllLibraryMangas(
          withFirstUnread: withFirstUnread,
        );
        fromServer = true;
        return r;
      },
      db: offlineDb,
      offlineEnabled: offlineDb != null,
      offlineFirst: offlineFirst,
      // Defer reachability changes until after build; Riverpod forbids provider writes during build.
      onReachability: (reachable) {
        Future(() {
          try {
            // A fetch handed to a later build still reports for this session.
            if (sessionCurrent()) {
              reachability.set(!reachable, reason: 'library-fetch');
            }
          } catch (_) {}
        });
      },
    );
    return (list: list, fromServer: fromServer);
  }

  // The same client and options make an offered fetch this build's answer.
  final source = (categoryRepository, withFirstUnread);
  Future<LibraryFetch>? started;
  if (offlineFirst) {
    handoff.discard();
  } else {
    final offered = handoff.take(source);
    if (offered != null) {
      started = offered.future;
      fetchGen = offered.tag;
    } else if (snapshots != null && handoff.claimColdStart()) {
      // Ask the server first so reading the snapshot never delays it.
      final future = fetch();
      var settled = false;
      future.ignore();
      final answered = future
          .then((_) => null, onError: (Object _) => null)
          .whenComplete(() => settled = true);
      // An answer that beats the read is used at once: waiting on would let
      // its deferred reachability update rebuild this provider mid-build.
      final snapshot = await Future.any<List<MangaDto>?>([
        snapshots.store.read(snapshots.scope),
        answered,
      ]);
      if (!current()) return null;
      if (!settled && snapshot != null && snapshot.isNotEmpty) {
        handoff.offer(source, future, tag: fetchGen);
        unawaited(
          future.then((_) {}, onError: (Object _) {}).whenComplete(() {
            if (ref.mounted && handoff.isOffered(future)) ref.invalidateSelf();
          }),
        );
        recordDiagnostic(
          '[${DateTime.now().toIso8601String()}] library-list: '
          'source=snapshot manga=${snapshot.length}\n',
        );
        markSnapshot(true);
        return snapshot;
      }
      started = future;
    }
  }

  final List<MangaDto>? list;
  final bool fromServer;
  try {
    (:list, :fromServer) = await (started ?? fetch());
  } catch (e) {
    // Connection errors bypass the provider-failure log.
    recordDiagnostic(
      redactTokens(
        '[${DateTime.now().toIso8601String()}] library-list: failed '
        'offlineFirst=$offlineFirst error=${e.runtimeType}: $e\n',
      ),
    );
    markSnapshot(false);
    rethrow;
  }
  if (!current()) return null;
  recordDiagnostic(
    '[${DateTime.now().toIso8601String()}] library-list: '
    'source=${fromServer ? 'server' : 'catalog'} manga=${list?.length} '
    'offlineFirst=$offlineFirst\n',
  );
  if (list != null && fromServer) {
    if (snapshots != null) snapshots.store.scheduleWrite(snapshots.scope, list);
    if (sync != null) {
      for (final manga in list) {
        unawaited(sync.syncManga(manga, fetchedAtGen: fetchGen));
      }
      unawaited(sync.pruneRemovedLibraryManga(list));
    }
    // Warm covers even for unopened series so they remain available offline.
    unawaited(coverWarmer.warmLibraryCovers(list));
  }
  markSnapshot(false);
  return list;
}
