// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../global_providers/global_providers.dart';
import '../account_storage_paths.dart';
import '../offline_database.dart';
import '../offline_download_providers.dart';
import '../offline_repository.dart';
import '../offline_settings_providers.dart';
import '../offline_storage_identity.dart';
import 'background_schedule.dart';
import 'catchup_work_spec.dart';

typedef CatchupRead = T Function<T>(ProviderListenable<T> provider);

/// Snapshots drift and settings for workers, which must never open drift.
/// [onWrite] learns whether the stored spec changed.
Future<bool> writeCatchupWorkSpec(
  CatchupRead read, {
  void Function(bool changed)? onWrite,
}) =>
    withBackgroundScheduleLock(
      () async {
        if (!read(offlineEnabledProvider) ||
            !read(offlineActiveProvider) ||
            !CatchupStateStore(
              read(sharedPreferencesProvider),
            ).identityAuthorized) {
          return false;
        }
        final serverId = read(
          sharedPreferencesProvider,
        ).getString(offlineCatalogServerIdKey(read(sharedPreferencesProvider)));
        if (serverId == null ||
            CatchupStateStore(
              read(sharedPreferencesProvider),
            ).downloadPermissionPaused(serverId)) {
          return false;
        }

        final db = read(offlineDatabaseProvider);
        final nets = read(safetyNetConfigProvider);
        final specs = <CatchupMangaSpec>[];
        var usedBytes = 0;
        // One query for the chapters the spec describes: loading every
        // chapter of every manga took seconds, under the download lock.
        final tracked = <int, List<OfflineChapter>>{};
        for (final c in await db.chaptersWithWorkerState()) {
          (tracked[c.mangaId] ??= []).add(c);
        }
        for (final m in await db.libraryManga()) {
          final all = tracked[m.id] ?? const <OfflineChapter>[];
          for (final c in all) {
            if (c.deviceState == OfflineDeviceState.downloaded) {
              usedBytes += c.bytes;
            }
          }
          if (m.keepRule == OfflineKeepRule.off) continue;
          final chapters = all;
          specs.add(
            CatchupMangaSpec(
              mangaId: m.id,
              keepRule: m.keepRule,
              keepUnreadCount: m.keepUnreadCount,
              onDeviceChapterIds: {
                for (final c in chapters)
                  if (c.deviceState == OfflineDeviceState.downloaded) c.id,
              },
              failedChapterIds: {
                for (final c in chapters)
                  if (c.deviceState == OfflineDeviceState.error) c.id,
              },
              pinnedChapterIds: {
                for (final c in chapters)
                  if (c.pinned) c.id,
              },
              serverFetchAttempts: {
                for (final c in chapters)
                  if (c.serverFetchAttempts != 0) c.id: c.serverFetchAttempts,
              },
              chapterGenerations: {
                for (final c in chapters)
                  if (c.downloadGeneration != 0) c.id: c.downloadGeneration,
              },
              chapterSortMode: m.chapterSortMode,
            ),
          );
        }

        final store = CatchupStateStore(read(sharedPreferencesProvider));
        final changed = await store.writeSpec(
          CatchupWorkSpec(
            serverId: serverId,
            nonAccountScoped: isNonAccountStoragePath(
              read(offlinePathsProvider).baseDir,
            ),
            accountScoped: isAccountStoragePath(
              read(offlinePathsProvider).baseDir,
            ),
            wifiOnly: read(offlineWifiOnlyProvider) ?? true,
            storageCapEnabled: nets.storageCapEnabled,
            storageCapBytes: nets.storageCapBytes,
            usedBytes: usedBytes,
            manga: specs,
            queuedChapters: [
              for (final c in [
                ...await db.chaptersInState(OfflineDeviceState.queued),
                ...await db.chaptersInState(OfflineDeviceState.downloading),
              ])
                QueuedChapterSpec(
                  chapterId: c.id,
                  mangaId: c.mangaId,
                  generation: c.downloadGeneration,
                  serverFetchAttempts: c.serverFetchAttempts,
                ),
            ],
          ),
        );
        onWrite?.call(changed);
        return true;
      },
      baseDir: read(offlineEnabledProvider)
          ? read(offlinePathsProvider).baseDir
          : null,
    );
