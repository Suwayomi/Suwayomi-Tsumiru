// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io' as io;

import 'package:file/file.dart' hide FileSystem;
import 'package:file/local.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../utils/avif/avif_file_io.dart';

export '../../utils/avif/avif_header.dart' show isAvifHeader;

final _inFlightFileTranscodes = <String, Future<void>>{};
final _failedFileTranscodes = <String, io.FileStat>{};

Future<void> _transcodeAvif(io.File file, int maxPixels) async {
  final path = file.path;
  io.FileStat stat;
  try {
    if (!await file.exists()) return;
    stat = await file.stat();
  } catch (_) {
    return;
  }
  final failed = _failedFileTranscodes[path];
  if (failed != null && sameFileStat(failed, stat)) {
    return;
  }
  try {
    if (!io.Platform.isAndroid) {
      if (await transcodeAvifFileToPng(file)) {
        _failedFileTranscodes.remove(path);
      } else {
        _failedFileTranscodes[path] = stat;
      }
      return;
    }
    if (!await isAvifFile(file)) {
      _failedFileTranscodes.remove(path);
      return;
    }
    if (await transcodeAvifToJpeg(path, path, maxPixels)) {
      _failedFileTranscodes.remove(path);
    } else {
      _failedFileTranscodes[path] = stat;
    }
  } catch (_) {
    _failedFileTranscodes[path] = stat;
  }
}

Future<void> _transcodeAvifIfNeeded(io.File file, int maxPixels) {
  if (!io.Platform.isAndroid && !io.Platform.isLinux) {
    return Future.value();
  }
  return transcodeAvifInFlight(
    file.path,
    () => _transcodeAvif(file, maxPixels),
  );
}

@visibleForTesting
Future<void> transcodeAvifInFlight(
  String path,
  Future<void> Function() transcode,
) {
  return _inFlightFileTranscodes[path] ??= transcode().whenComplete(() {
    _inFlightFileTranscodes.remove(path);
  });
}

Future<FileInfo> _transcodeAvifInfo(FileInfo info, int maxPixels) async {
  await _transcodeAvifIfNeeded(io.File(info.file.path), maxPixels);
  return info;
}

CacheManager createServerPageCacheManager() {
  if (!io.Platform.isLinux && !io.Platform.isAndroid) {
    return DefaultCacheManager();
  }
  final manager = _serverPageCacheManager;
  if (manager != null) return manager;
  final config = Config(DefaultCacheManager.key);
  return _serverPageCacheManager = _ServerPageCacheManager(config);
}

CacheManager? _serverPageCacheManager;

mixin _AvifTranscodingCacheManager on CacheManager {
  int get _maxAvifPixels;

  @override
  Future<FileInfo?> getFileFromCache(
    String key, {
    bool ignoreMemCache = false,
  }) async {
    final info = await super.getFileFromCache(
      key,
      ignoreMemCache: ignoreMemCache,
    );
    return info == null ? null : await _transcodeAvifInfo(info, _maxAvifPixels);
  }

  @override
  Future<File> getSingleFile(
    String url, {
    String? key,
    Map<String, String>? headers,
  }) async {
    final file = await super.getSingleFile(url, key: key, headers: headers);
    await _transcodeAvifIfNeeded(io.File(file.path), _maxAvifPixels);
    return file;
  }

  @override
  Future<FileInfo> downloadFile(
    String url, {
    String? key,
    Map<String, String>? authHeaders,
    bool force = false,
  }) async {
    final info = await super.downloadFile(
      url,
      key: key,
      authHeaders: authHeaders,
      force: force,
    );
    return _transcodeAvifInfo(info, _maxAvifPixels);
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) async* {
    await for (final response in super.getFileStream(
      url,
      key: key,
      headers: headers,
      withProgress: withProgress,
    )) {
      yield response is FileInfo
          ? await _transcodeAvifInfo(response, _maxAvifPixels)
          : response;
    }
  }
}

CacheManager createCoverCacheManager({String? serverOrigin}) =>
    _CoverCacheManager(
      Config(
        'tsumiruCovers',
        stalePeriod: const Duration(days: 90),
        maxNrOfCacheObjects: 5000,
        fileSystem: _AppSupportFileSystem('tsumiruCovers'),
      ),
    );

class _CoverCacheManager extends CacheManager
    with _AvifTranscodingCacheManager {
  _CoverCacheManager(super.config);

  @override
  int get _maxAvifPixels => 16000000;

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) async* {
    final cached = await getFileFromCache(key ?? url);
    if (cached != null) {
      yield cached;
      return;
    }
    yield* super.getFileStream(
      url,
      key: key,
      headers: headers,
      withProgress: withProgress,
    );
  }
}

class _ServerPageCacheManager extends CacheManager
    with _AvifTranscodingCacheManager {
  _ServerPageCacheManager(super.config);

  @override
  int get _maxAvifPixels => avifPageMaxPixels;
}

/// Package IOFileSystem layout rooted in durable application-support.
class _AppSupportFileSystem implements FileSystem {
  _AppSupportFileSystem(this._cacheKey)
    : _fileDir = _createDirectory(_cacheKey);

  final Future<Directory> _fileDir;
  final String _cacheKey;

  static Future<Directory> _createDirectory(String key) async {
    final baseDir = await getApplicationSupportDirectory();
    final directory = const LocalFileSystem().directory(
      p.join(baseDir.path, key),
    );
    await directory.create(recursive: true);
    return directory;
  }

  @override
  Future<File> createFile(String name) async {
    final directory = await _fileDir;
    if (!(await directory.exists())) {
      await _createDirectory(_cacheKey);
    }
    return directory.childFile(name);
  }
}
