// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'account_storage_paths.dart';
import 'offline_media_storage.dart';
import 'offline_paths.dart';

final _numericDirPattern = RegExp(r'^[0-9]+$');

OfflineMediaConfig? readOfflineMediaConfig(String internalOfflineRoot) {
  final path = p.join(internalOfflineRoot, kMediaConfigFileName);
  try {
    if (FileSystemEntity.typeSync(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final decoded = jsonDecode(File(path).readAsStringSync());
    return OfflineMediaConfig.tryFromJson(decoded);
  } catch (_) {
    return null;
  }
}

Future<void> writeOfflineMediaConfig(
  String internalOfflineRoot,
  OfflineMediaConfig? config,
) async {
  final file = File(p.join(internalOfflineRoot, kMediaConfigFileName));
  if (config == null || !config.isExternal) {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
    return;
  }
  await Directory(internalOfflineRoot).create(recursive: true);
  final temp = File('${file.path}.tmp');
  await temp.writeAsString(jsonEncode(config.toJson()), flush: true);
  await temp.rename(file.path);
}

Future<void> writeMediaMarker(String mediaRoot, String mediaId) async {
  await Directory(mediaRoot).create(recursive: true);
  final marker = File(p.join(mediaRoot, kMediaMarkerFileName));
  final temp = File('${marker.path}.tmp');
  await temp.writeAsString(mediaId, flush: true);
  await temp.rename(marker.path);
}

OfflineMediaState resolveOfflineMediaState(String internalOfflineRoot) {
  final config = readOfflineMediaConfig(internalOfflineRoot);
  if (config == null || !config.isExternal) {
    return OfflineMediaState(
      available: true,
      isExternal: false,
      mediaRoot: internalOfflineRoot,
      config: config,
    );
  }
  final root = config.mediaRoot!;
  final expectedId = config.mediaId!;
  try {
    if (FileSystemEntity.typeSync(root, followLinks: false) !=
        FileSystemEntityType.directory) {
      return OfflineMediaState(
        available: false,
        isExternal: true,
        mediaRoot: root,
        config: config,
      );
    }
    final markerPath = p.join(root, kMediaMarkerFileName);
    if (FileSystemEntity.typeSync(markerPath, followLinks: false) !=
        FileSystemEntityType.file) {
      return OfflineMediaState(
        available: false,
        isExternal: true,
        mediaRoot: root,
        config: config,
      );
    }
    final actualId = File(markerPath).readAsStringSync().trim();
    return OfflineMediaState(
      available: actualId == expectedId,
      isExternal: true,
      mediaRoot: root,
      config: config,
    );
  } catch (_) {
    return OfflineMediaState(
      available: false,
      isExternal: true,
      mediaRoot: root,
      config: config,
    );
  }
}

String mapMediaDir({
  required String baseDir,
  required String internalOfflineRoot,
  required String mediaRoot,
}) {
  if (p.equals(internalOfflineRoot, mediaRoot)) return baseDir;
  final rel = p.relative(baseDir, from: internalOfflineRoot);
  if (rel == '.' || rel.isEmpty) return mediaRoot;
  if (p.isAbsolute(rel) || rel == '..' || rel.startsWith('..${p.separator}')) {
    return baseDir;
  }
  return p.join(mediaRoot, rel);
}

OfflinePaths resolveOfflinePaths(String baseDir) {
  final controlRoot = offlineControlRoot(baseDir);
  final state = resolveOfflineMediaState(controlRoot);
  if (!state.isExternal) return OfflinePaths(baseDir);
  return OfflinePaths(
    baseDir,
    mediaDir: mapMediaDir(
      baseDir: baseDir,
      internalOfflineRoot: controlRoot,
      mediaRoot: state.mediaRoot,
    ),
  );
}

String? classifyStorageWriteError(Object error, String internalOfflineRoot) {
  if (error is! FileSystemException) return null;
  final state = resolveOfflineMediaState(internalOfflineRoot);
  if (!state.available) return 'storage_missing';
  final code = error.osError?.errorCode;
  return switch (code) {
    // Linux/Android POSIX errnos: ENOSPC=28, EROFS=30, EIO=5, ENODEV=19, ENOTCONN=107.
    28 => 'storage_full',
    30 => 'storage_readonly',
    5 || 19 || 107 when state.isExternal => 'storage_missing',
    _ => null,
  };
}

Future<int> numericMangaTreeBytes(
  String mediaDir, {
  bool Function()? isCancelled,
}) async {
  final root = Directory(mediaDir);
  if (await FileSystemEntity.type(mediaDir, followLinks: false) !=
      FileSystemEntityType.directory) {
    return 0;
  }
  var total = 0;
  await for (final mangaEntry in root.list(followLinks: false)) {
    if (isCancelled?.call() ?? false) return total;
    if (mangaEntry is! Directory) continue;
    if (!_numericDirPattern.hasMatch(p.basename(mangaEntry.path))) continue;
    await for (final chapterEntry in mangaEntry.list(followLinks: false)) {
      if (isCancelled?.call() ?? false) return total;
      if (chapterEntry is! Directory) continue;
      if (p.basename(chapterEntry.path).endsWith('.superseded')) continue;
      await for (final file in chapterEntry.list(
        recursive: true,
        followLinks: false,
      )) {
        if (isCancelled?.call() ?? false) return total;
        if (file is File) total += await file.length();
      }
    }
  }
  return total;
}

Future<void> deleteNumericMangaDirs(String mediaDir) async {
  final root = Directory(mediaDir);
  if (await FileSystemEntity.type(mediaDir, followLinks: false) !=
      FileSystemEntityType.directory) {
    return;
  }
  await for (final entry in root.list(followLinks: false)) {
    if (entry is! Directory) continue;
    if (!_numericDirPattern.hasMatch(p.basename(entry.path))) continue;
    try {
      await entry.delete(recursive: true);
    } catch (_) {}
  }
}

Future<void> wipeMediaRootDownloads(String mediaRoot) async {
  if (await FileSystemEntity.type(mediaRoot, followLinks: false) !=
      FileSystemEntityType.directory) {
    return;
  }
  await deleteNumericMangaDirs(mediaRoot);
  await deleteNumericMangaDirs(nonAccountStoragePath(mediaRoot));
  final accountsDir = Directory(p.join(mediaRoot, 'accounts'));
  if (await FileSystemEntity.type(accountsDir.path, followLinks: false) ==
      FileSystemEntityType.directory) {
    await for (final entry in accountsDir.list(followLinks: false)) {
      if (entry is Directory) {
        await deleteNumericMangaDirs(entry.path);
      }
    }
  }
}
