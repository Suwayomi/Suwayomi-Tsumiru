// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/painting.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../utils/platform/is_android_native.dart';
import '../../account/data/account_session_storage.dart';
import '../../manga_book/presentation/reader/utils/native_page_decoder.dart';
import 'account_catalogue_providers.dart';
import 'account_storage_paths.dart';
import 'account_storage_recovery_state.dart';
import 'background/background_download_controller_shim.dart';
import 'background/catchup_spec_writer.dart';
import 'offline_background_downloads.dart';
import 'offline_download_coordinator.dart';
import 'offline_download_providers.dart';
import 'offline_download_stall.dart';
import 'offline_media_storage.dart';
import 'offline_repository.dart';
import 'offline_runtime_storage.dart';
import 'offline_storage_location_stub.dart'
    if (dart.library.io) 'offline_storage_location_io.dart'
    as platform;

class OfflineStorageVolume {
  const OfflineStorageVolume({
    required this.id,
    required this.isExternal,
    required this.label,
    required this.path,
    required this.freeBytes,
    required this.totalBytes,
  });

  final String id;
  final bool isExternal;
  final String label;
  final String path;
  final int freeBytes;
  final int totalBytes;

  static OfflineStorageVolume? tryFromMap(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final isExternal = raw['isExternal'];
    final label = raw['label'];
    final path = raw['path'];
    final freeBytes = raw['freeBytes'];
    final totalBytes = raw['totalBytes'];
    if (id is! String ||
        isExternal is! bool ||
        label is! String ||
        path is! String ||
        freeBytes is! num ||
        totalBytes is! num) {
      return null;
    }
    return OfflineStorageVolume(
      id: id,
      isExternal: isExternal,
      label: label,
      path: path,
      freeBytes: freeBytes.toInt(),
      totalBytes: totalBytes.toInt(),
    );
  }
}

final androidStorageVolumesProvider =
    FutureProvider<List<OfflineStorageVolume>>((ref) async {
      if (!isAndroidNative) return const [];
      return platform.listAndroidStorageVolumes();
    });

final offlineMediaStateProvider = Provider<OfflineMediaState>((ref) {
  final storage = ref.watch(offlineRuntimeStorageProvider);
  if (storage == null) {
    return const OfflineMediaState(
      available: true,
      isExternal: false,
      mediaRoot: '',
    );
  }
  return resolveOfflineMediaState(offlineControlRoot(storage.paths.baseDir));
});

final offlineStorageLocationVisibleProvider = Provider<bool>((ref) {
  if (!isAndroidNative) return false;
  if (!ref.watch(offlineEnabledProvider)) return false;
  if (ref.watch(accountStorageRecoveryProvider) != null) return false;
  final media = ref.watch(offlineMediaStateProvider);
  if (media.isExternal) return true;
  final volumes = ref.watch(androidStorageVolumesProvider).value ?? const [];
  return volumes.any((v) => v.isExternal);
});

Future<int> totalDeviceDownloadBytesForSwitch(ProviderContainer container) {
  final storage = container.read(offlineRuntimeStorageProvider);
  if (storage == null) return Future.value(0);
  return platform.totalDeviceDownloadBytesAcrossCatalogues(
    internalOfflineRoot: offlineControlRoot(storage.paths.baseDir),
    activeDb: storage.db,
    activeBaseDir: storage.paths.baseDir,
  );
}

Future<void> retryMissingStorageMedia(ProviderContainer container) async {
  container.invalidate(offlineMediaStateProvider);
  container.invalidate(androidStorageVolumesProvider);
  final state = container.read(offlineMediaStateProvider);
  if (!state.available) return;
  await container.read(offlineDownloadsStalledProvider.notifier).set(null);
  container.read(offlineDownloadRestrictionProvider.notifier).set(null);
  if (isAndroidNative && container.read(offlineActiveProvider)) {
    await container
        .read(backgroundDownloadControllerProvider)
        .replayAtLaunchAndMaybeStart();
  }
}

bool _switchingStorageLocation = false;

Future<void> switchOfflineStorageLocation(
  ProviderContainer container, {
  required OfflineStorageVolume target,
}) async {
  if (_switchingStorageLocation) {
    throw StateError('Storage location switch already in progress');
  }
  final storage = container.read(offlineRuntimeStorageProvider);
  if (storage == null) return;
  _switchingStorageLocation = true;
  final internalRoot = offlineControlRoot(storage.paths.baseDir);
  final background = container.read(backgroundDownloadControllerProvider);
  final coordinator = container.read(offlineDownloadCoordinatorProvider);

  try {
    await background.withOwnership(() async {
      final live = container.read(offlineRuntimeStorageProvider);
      if (live == null) return;
      var detached = false;
      try {
        await platform.applyStorageLocationSwitch(
          internalOfflineRoot: internalRoot,
          activeDb: live.db,
          activeBaseDir: live.paths.baseDir,
          ownedLockDir: background.ownedStorageRoot,
          target: target,
          onReadyToCommit: () async {
            coordinator?.pause();
            await OfflineDownloadCoordinator.stopAll();
            await background.stopAndClearWorkOrder();
            await background.detachStorage();
            detached = true;
            await NativePageDecoder.clearMemoryCache();
            PaintingBinding.instance.imageCache.clear();
          },
        );
        await container
            .read(accountSessionStorageProvider)
            .restore(ownedRoot: background.ownedStorageRoot);
      } finally {
        if (detached) {
          background.finishCatalogClear();
          await background.rebindStorage();
        }
      }
    });

    await container.read(offlineDownloadsStalledProvider.notifier).set(null);
    container.read(offlineDownloadRestrictionProvider.notifier).set(null);
    container.invalidate(offlineMediaStateProvider);
    container.invalidate(androidStorageVolumesProvider);
    container.invalidate(offlineUsageBytesProvider);
    container.invalidate(inactiveAccountCataloguesProvider);
    if (container.read(offlineActiveProvider)) {
      await writeCatchupWorkSpec(container.read);
      await reconcileAllAtLaunch(container);
      await container.read(downloadStarterProvider)();
    }
  } finally {
    _switchingStorageLocation = false;
  }
}
