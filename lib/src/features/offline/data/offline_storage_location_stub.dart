// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'offline_database.dart';
import 'offline_storage_location.dart';

Future<List<OfflineStorageVolume>> listAndroidStorageVolumes() async =>
    const [];

Future<int> totalDeviceDownloadBytesAcrossCatalogues({
  required String internalOfflineRoot,
  required OfflineDatabase activeDb,
  required String activeBaseDir,
}) async => 0;

Future<void> applyStorageLocationSwitch({
  required String internalOfflineRoot,
  required OfflineDatabase activeDb,
  required String activeBaseDir,
  required OfflineStorageVolume target,
  String? ownedLockDir,
  Future<void> Function()? onReadyToCommit,
}) async {}
