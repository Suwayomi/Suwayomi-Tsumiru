// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'offline_media_storage_stub.dart'
    if (dart.library.io) 'offline_media_storage_io.dart'
    as platform;
import 'offline_paths.dart';

const kMediaConfigFileName = '.media-config.json';
const kMediaMarkerFileName = '.tsumiru-media';

enum OfflineStorageLocation { internal, sdCard }

class OfflineMediaConfig {
  const OfflineMediaConfig({
    required this.location,
    this.mediaRoot,
    this.mediaId,
    this.volumeUuid,
    this.volumeLabel,
  });

  final OfflineStorageLocation location;
  final String? mediaRoot;
  final String? mediaId;
  final String? volumeUuid;
  final String? volumeLabel;

  bool get isExternal =>
      location == OfflineStorageLocation.sdCard &&
      mediaRoot != null &&
      mediaRoot!.isNotEmpty &&
      mediaId != null &&
      mediaId!.isNotEmpty;

  Map<String, Object?> toJson() => {
    'location': location.name,
    if (mediaRoot != null) 'mediaRoot': mediaRoot,
    if (mediaId != null) 'mediaId': mediaId,
    if (volumeUuid != null) 'volumeUuid': volumeUuid,
    if (volumeLabel != null) 'volumeLabel': volumeLabel,
  };

  static OfflineMediaConfig? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final locName = raw['location'];
    final location = switch (locName) {
      'internal' => OfflineStorageLocation.internal,
      'sdCard' => OfflineStorageLocation.sdCard,
      _ => null,
    };
    if (location == null) return null;
    return OfflineMediaConfig(
      location: location,
      mediaRoot: raw['mediaRoot'] as String?,
      mediaId: raw['mediaId'] as String?,
      volumeUuid: raw['volumeUuid'] as String?,
      volumeLabel: raw['volumeLabel'] as String?,
    );
  }
}

class OfflineMediaState {
  const OfflineMediaState({
    required this.available,
    required this.isExternal,
    required this.mediaRoot,
    this.config,
  });

  final bool available;
  final bool isExternal;
  final String mediaRoot;
  final OfflineMediaConfig? config;
}

class OfflineStorageUnavailableException implements Exception {
  const OfflineStorageUnavailableException(this.reason);

  /// One of 'storage_missing', 'storage_full', or 'storage_readonly'.
  final String reason;

  @override
  String toString() => 'OfflineStorageUnavailableException($reason)';
}

bool isStorageStallReason(String? reason) =>
    reason == 'storage_missing' ||
    reason == 'storage_full' ||
    reason == 'storage_readonly';

OfflineMediaConfig? readOfflineMediaConfig(String internalOfflineRoot) =>
    platform.readOfflineMediaConfig(internalOfflineRoot);

Future<void> writeOfflineMediaConfig(
  String internalOfflineRoot,
  OfflineMediaConfig? config,
) => platform.writeOfflineMediaConfig(internalOfflineRoot, config);

Future<void> writeMediaMarker(String mediaRoot, String mediaId) =>
    platform.writeMediaMarker(mediaRoot, mediaId);

OfflineMediaState resolveOfflineMediaState(String internalOfflineRoot) =>
    platform.resolveOfflineMediaState(internalOfflineRoot);

String mapMediaDir({
  required String baseDir,
  required String internalOfflineRoot,
  required String mediaRoot,
}) => platform.mapMediaDir(
  baseDir: baseDir,
  internalOfflineRoot: internalOfflineRoot,
  mediaRoot: mediaRoot,
);

OfflinePaths resolveOfflinePaths(String baseDir) =>
    platform.resolveOfflinePaths(baseDir);

String? classifyStorageWriteError(Object error, String internalOfflineRoot) =>
    platform.classifyStorageWriteError(error, internalOfflineRoot);

Future<int> numericMangaTreeBytes(
  String mediaDir, {
  bool Function()? isCancelled,
}) => platform.numericMangaTreeBytes(mediaDir, isCancelled: isCancelled);

Future<void> deleteNumericMangaDirs(String mediaDir) =>
    platform.deleteNumericMangaDirs(mediaDir);

Future<void> wipeMediaRootDownloads(String mediaRoot) =>
    platform.wipeMediaRootDownloads(mediaRoot);
