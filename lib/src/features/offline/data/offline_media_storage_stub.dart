// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'offline_media_storage.dart';
import 'offline_paths.dart';

OfflineMediaConfig? readOfflineMediaConfig(String internalOfflineRoot) => null;

Future<void> writeOfflineMediaConfig(
  String internalOfflineRoot,
  OfflineMediaConfig? config,
) async {}

Future<void> writeMediaMarker(String mediaRoot, String mediaId) async {}

OfflineMediaState resolveOfflineMediaState(String internalOfflineRoot) =>
    OfflineMediaState(
      available: true,
      isExternal: false,
      mediaRoot: internalOfflineRoot,
    );

String mapMediaDir({
  required String baseDir,
  required String internalOfflineRoot,
  required String mediaRoot,
}) => baseDir;

OfflinePaths resolveOfflinePaths(String baseDir) => OfflinePaths(baseDir);

String? classifyStorageWriteError(Object error, String internalOfflineRoot) =>
    null;

Future<int> numericMangaTreeBytes(
  String mediaDir, {
  bool Function()? isCancelled,
}) async => 0;

Future<void> deleteNumericMangaDirs(String mediaDir) async {}

Future<void> wipeMediaRootDownloads(String mediaRoot) async {}
