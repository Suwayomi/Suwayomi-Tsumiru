// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../constants/enum.dart';
import '../../../global_providers/global_providers.dart';
import '../../auth/data/auth_credentials_store.dart';
import '../../manga_book/data/manga_book/manga_book_repository.dart';
import '../../offline/data/offline_server_identity_repository.dart';
import '../data/bulk_migration_runner.dart';
import '../domain/chapter_matcher.dart';

Future<double?> latestStoredChapter(
  MangaBookRepository repo,
  int mangaId,
) async {
  try {
    return latestChapterNumber(
      (await repo.getStoredChapterList(mangaId))?.map((c) => c.chapterNumber),
    );
  } catch (_) {
    return null;
  }
}

class MigrationRunnerState {
  const MigrationRunnerState({
    required this.runner,
    required this.unavailable,
    required this.startupError,
    required this.retryIdentity,
    required this.retryStartup,
  });

  final BulkMigrationRunner? runner;
  final bool unavailable;
  final String? startupError;
  final Future<void> Function() retryIdentity;
  final VoidCallback retryStartup;
}

MigrationRunnerState useMigrationRunner(
  BuildContext context,
  WidgetRef ref, {
  required List<Object?> readyKeys,
  required bool Function() isReady,
  required BulkMigrationRunner Function(ProviderContainer container)
  createRunner,
  required Future<void> Function(BulkMigrationRunner runner) start,
  VoidCallback? onRetryIdentity,
}) {
  final runner = useState<BulkMigrationRunner?>(null);
  final unavailable = useState(false);
  final startupError = useState<String?>(null);
  final retry = useState(0);
  final authState = ref.watch(authCredentialsStoreProvider);
  final authType = ref.watch(authTypeKeyProvider);
  final serverIdentity = authType == AuthType.uiLogin
      ? null
      : ref.watch(serverInstanceIdProvider);
  final identityUnavailable =
      serverIdentity?.hasError == true ||
      (serverIdentity?.asData?.value.isEmpty ?? false);
  final identityReady =
      serverIdentity == null ||
      (!serverIdentity.isLoading &&
          !serverIdentity.hasError &&
          (serverIdentity.asData?.value.isNotEmpty ?? false));
  final origin = useMemoized(() {
    final store = ref.read(authCredentialsStoreProvider.notifier);
    return (store: store, epoch: store.sessionEpoch);
  }, const []);
  final sameSession =
      !origin.store.sessionChanging && origin.store.sessionEpoch == origin.epoch;
  // Resolve outside useEffect; hook initialization cannot look up inherited widgets.
  final container = ProviderScope.containerOf(context, listen: false);

  useEffect(() {
    return () {
      runner.value?.cancel();
    };
  }, const []);

  useEffect(() {
    if (!sameSession) {
      runner.value?.cancel();
      unavailable.value = true;
      return null;
    }
    if (runner.value != null) return null;
    if (identityUnavailable) {
      unavailable.value = true;
      return null;
    }
    if (!identityReady) {
      unavailable.value = false;
      return null;
    }
    if (!isReady()) return null;
    BulkMigrationRunner r;
    try {
      r = createRunner(container);
    } catch (_) {
      unavailable.value = true;
      return null;
    }
    unavailable.value = false;
    startupError.value = null;
    runner.value = r;
    Future<void>(() async {
      try {
        if (r.isCancelled) return;
        await start(r);
      } catch (error) {
        if (!r.isCancelled) {
          startupError.value = '$error';
        }
      }
    });
    return null;
  }, [
    ...readyKeys,
    retry.value,
    sameSession,
    authState.value?.sessionEpoch,
    identityReady,
    identityUnavailable,
  ]);

  final activeRunner =
      sameSession && !unavailable.value && startupError.value == null
      ? runner.value
      : null;

  return MigrationRunnerState(
    runner: activeRunner,
    unavailable: unavailable.value || !sameSession,
    startupError: startupError.value,
    retryIdentity: () async {
      ref.invalidate(serverInstanceIdProvider);
      try {
        await container.read(serverInstanceIdProvider.future);
      } catch (_) {}
      if (!context.mounted) return;
      onRetryIdentity?.call();
      retry.value++;
    },
    retryStartup: () {
      runner.value?.cancel();
      runner.value = null;
      startupError.value = null;
      retry.value++;
    },
  );
}
