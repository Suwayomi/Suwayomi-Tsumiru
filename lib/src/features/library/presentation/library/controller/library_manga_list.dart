// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart' show Provider;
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

part 'library_manga_list.g.dart';

typedef LibraryFetch = ({List<MangaDto>? list, bool fromServer});

/// Hands the server fetch started at cold start, behind a snapshot, to the
/// rebuild that publishes it, so that rebuild does not request again.
class LibraryStartupHandoff {
  LibraryStartupHandoff({DateTime Function()? now})
    : _now = now ?? DateTime.now;

  /// Older fetches are dropped rather than published over newer state.
  static const maxAge = Duration(seconds: 60);

  final DateTime Function() _now;
  bool _claimed = false;
  ({
    Object source,
    Future<LibraryFetch> future,
    int fetchGen,
    DateTime startedAt,
  })?
  _offered;

  /// True once per session: only the first library build may show a snapshot.
  bool claimColdStart() {
    if (_claimed) return false;
    _claimed = true;
    return true;
  }

  void offer(Object source, Future<LibraryFetch> future, int fetchGen) =>
      _offered = (
        source: source,
        future: future,
        fetchGen: fetchGen,
        startedAt: _now(),
      );

  bool isOffered(Future<LibraryFetch> future) =>
      identical(_offered?.future, future);

  /// The offered fetch when it came from the same [source] and is recent.
  ({Future<LibraryFetch> future, int fetchGen})? take(Object source) {
    final offered = _offered;
    _offered = null;
    if (offered == null ||
        offered.source != source ||
        _now().difference(offered.startedAt) > maxAge) {
      return null;
    }
    return (future: offered.future, fetchGen: offered.fetchGen);
  }

  void discard() => _offered = null;
}

/// One per session container, so a new account starts without a claim.
final libraryStartupHandoffProvider = Provider<LibraryStartupHandoff>(
  (ref) => LibraryStartupHandoff(),
);

/// Separates snapshots of different servers and accounts sharing one device.
String librarySnapshotScope(Ref ref) {
  final binding = ref.read(authCredentialsStoreProvider).value?.accountBinding;
  return [
    ref.read(serverExternalUrlProvider) ?? '',
    ref.read(authTypeKeyProvider)?.name ?? '',
    ref.read(authUsernameProvider) ?? '',
    binding?.catalogId ?? '',
    binding?.userId ?? '',
  ].join('|');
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
  final snapshots = ref.read(librarySnapshotStoreProvider);
  final handoff = ref.read(libraryStartupHandoffProvider);
  final scope = librarySnapshotScope(ref);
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
            if (current()) {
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
      fetchGen = offered.fetchGen;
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
        snapshots.read(scope),
        answered,
      ]);
      if (!current()) return null;
      if (!settled && snapshot != null && snapshot.isNotEmpty) {
        handoff.offer(source, future, fetchGen);
        unawaited(
          future.then((_) {}, onError: (Object _) {}).whenComplete(() {
            if (ref.mounted && handoff.isOffered(future)) ref.invalidateSelf();
          }),
        );
        recordDiagnostic(
          '[${DateTime.now().toIso8601String()}] library-list: '
          'source=snapshot manga=${snapshot.length}\n',
        );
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
    rethrow;
  }
  if (!current()) return null;
  recordDiagnostic(
    '[${DateTime.now().toIso8601String()}] library-list: '
    'source=${fromServer ? 'server' : 'catalog'} manga=${list?.length} '
    'offlineFirst=$offlineFirst\n',
  );
  if (list != null && fromServer) {
    snapshots?.scheduleWrite(scope, list);
    if (sync != null) {
      for (final manga in list) {
        unawaited(sync.syncManga(manga, fetchedAtGen: fetchGen));
      }
      unawaited(sync.pruneRemovedLibraryManga(list));
    }
    // Warm covers even for unopened series so they remain available offline.
    unawaited(coverWarmer.warmLibraryCovers(list));
  }
  return list;
}
