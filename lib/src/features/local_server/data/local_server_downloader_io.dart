// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../../utils/network/verified_download.dart';
import '../domain/local_server_state.dart';
import 'local_server_paths.dart';
import 'local_server_release.dart';

const _userAgent = 'Tsumiru-LocalServer (+https://tsumiru.app)';
const _maxExtractBytes = 768 * 1024 * 1024;
const _updateCheckInterval = Duration(hours: 24);

DesktopTarget? detectDesktopTarget() => resolveDesktopTarget(
  operatingSystem: Platform.operatingSystem,
  platformVersion: Platform.version,
);

class LocalServerCancelToken {
  bool _cancelled = false;
  VerifiedDownloadTask? _task;
  final List<void Function()> _onCancel = [];

  bool get isCancelled => _cancelled;

  void attach(VerifiedDownloadTask task) {
    _task = task;
    if (_cancelled) task.cancel();
  }

  void detach(VerifiedDownloadTask task) {
    if (identical(_task, task)) _task = null;
  }

  void addOnCancel(void Function() callback) {
    if (_cancelled) {
      callback();
    } else {
      _onCancel.add(callback);
    }
  }

  void removeOnCancel(void Function() callback) {
    _onCancel.remove(callback);
  }

  void cancel() {
    _cancelled = true;
    _task?.cancel();
    for (final cb in List.of(_onCancel)) {
      try {
        cb();
      } catch (_) {}
    }
    _onCancel.clear();
  }

  void throwIfCancelled() {
    if (_cancelled) throw const VerifiedDownloadCancelled();
  }
}

class LocalServerDownloader {
  LocalServerDownloader({http.Client Function()? clientFactory})
      : _clientFactory = clientFactory;

  final http.Client Function()? _clientFactory;
  LocalServerCancelToken? _updateCancelToken;
  Future<String?>? _inFlightUpdateCheck;

  http.Client _newClient() => (_clientFactory ?? http.Client.new)();

  void cancelUpdateCheck() {
    _updateCancelToken?.cancel();
  }

  Future<void> cancelAndWaitUpdateCheck() async {
    _updateCancelToken?.cancel();
    final pending = _inFlightUpdateCheck;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>?> _readJson(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final decoded = json.decode(await file.readAsString());
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeJson(String path, Map<String, dynamic> data) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    final tmp = File('$path.tmp');
    await tmp.writeAsString(json.encode(data), flush: true);
    await tmp.rename(path);
  }

  Future<String?> readInstalledJreVersion(LocalServerPaths paths) async {
    final target = detectDesktopTarget();
    if (target == null) return null;
    if (!await File(paths.javaExecutablePath).exists()) return null;
    final meta = await _readJson(paths.jreMetaPath);
    if (meta == null) return null;
    if (meta['major'] != kRequiredJavaMajor || meta['target'] != target.key) {
      return null;
    }
    return meta['version'] as String?;
  }

  Future<String?> readInstalledServerVersion(
    LocalServerPaths paths, {
    LocalServerChannel channel = LocalServerChannel.stable,
  }) async {
    if (!await File(paths.serverJarPath).exists()) return null;
    final meta = await _readJson(paths.serverMetaPath);
    if (meta == null) return null;
    final installedChannel = LocalServerChannel.fromName(
      meta['channel'] as String?,
    );
    if (installedChannel != channel) return null;
    return meta['tag'] as String?;
  }

  Future<String?> readStagedUpdateVersion(
    LocalServerPaths paths, {
    LocalServerChannel channel = LocalServerChannel.stable,
  }) async {
    if (!await File(paths.stagedJarPath).exists()) return null;
    final meta = await _readJson(paths.stagedMetaPath);
    if (meta == null) return null;
    final stagedChannel = LocalServerChannel.fromName(
      meta['channel'] as String?,
    );
    if (stagedChannel != channel) return null;
    return meta['tag'] as String?;
  }

  Future<String> ensureRuntime({
    required LocalServerPaths paths,
    required LocalServerCancelToken cancelToken,
    required void Function(int received, int total) onProgress,
    required void Function() onExtracting,
  }) async {
    final existing = await readInstalledJreVersion(paths);
    if (existing != null) return existing;

    final target = detectDesktopTarget();
    if (target == null) {
      throw UnsupportedError('Unsupported desktop platform');
    }

    final asset = await _fetchAdoptiumAsset(target, cancelToken: cancelToken);
    cancelToken.throwIfCancelled();

    final archiveExt = target.isTarGz ? 'tar.gz' : 'zip';
    final archiveFile = File(p.join(paths.stagingDir, 'jre.$archiveExt'));
    final task = VerifiedDownloadTask(
      client: _clientFactory?.call(),
      userAgent: _userAgent,
    );
    cancelToken.attach(task);
    try {
      await task.downloadToFile(
        url: asset.url,
        destination: archiveFile,
        expectedSha256: asset.sha256,
        expectedSize: asset.size,
        onProgress: onProgress,
      );
    } finally {
      cancelToken.detach(task);
    }

    cancelToken.throwIfCancelled();
    onExtracting();

    final incomingDir = p.join(paths.runtimeRoot, 'jre.incoming');
    final targetDir = paths.jreDir;
    final isTarGz = target.isTarGz;
    final archivePath = archiveFile.path;

    final extracted = await Isolate.run(
      () => _extractJreArchive(archivePath, incomingDir, isTarGz: isTarGz),
    );
    try {
      if (await archiveFile.exists()) await archiveFile.delete();
    } catch (_) {}

    if (cancelToken.isCancelled) {
      try {
        final dir = Directory(incomingDir);
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
      throw const VerifiedDownloadCancelled();
    }

    if (!extracted) {
      throw StateError('Failed to extract Java runtime');
    }

    if (!Platform.isWindows) {
      await _ensurePosixRuntimePermissions(incomingDir);
    }

    final backupDir = Directory(p.join(paths.runtimeRoot, 'jre.old'));
    final liveDir = Directory(targetDir);
    try {
      if (await backupDir.exists()) await backupDir.delete(recursive: true);
      if (await liveDir.exists()) await liveDir.rename(backupDir.path);
      await Directory(incomingDir).rename(targetDir);
      if (await backupDir.exists()) await backupDir.delete(recursive: true);
    } catch (_) {
      if (!await liveDir.exists() && await backupDir.exists()) {
        await backupDir.rename(targetDir);
      }
      rethrow;
    }

    if (!await File(paths.javaExecutablePath).exists()) {
      throw StateError('Java executable missing after extraction');
    }

    await _writeJson(paths.jreMetaPath, {
      'major': kRequiredJavaMajor,
      'version': asset.version,
      'target': target.key,
      'sha256': asset.sha256,
    });
    return asset.version;
  }

  Future<({File stagedFile, String tag, String sha256})>
  downloadChannelJarToStaging({
    required LocalServerPaths paths,
    required LocalServerChannel channel,
    required LocalServerCancelToken cancelToken,
    required void Function(int received, int total) onProgress,
  }) async {
    final asset = await _fetchLatestSuwayomiRelease(
      channel,
      cancelToken: cancelToken,
    );
    cancelToken.throwIfCancelled();

    final staged = File(
      p.join(
        paths.stagingDir,
        'channel-${channel.name}-${DateTime.now().microsecondsSinceEpoch}.jar',
      ),
    );
    final task = VerifiedDownloadTask(
      client: _clientFactory?.call(),
      userAgent: _userAgent,
    );
    cancelToken.attach(task);
    try {
      await task.downloadToFile(
        url: asset.jarUrl,
        destination: staged,
        expectedSha256: asset.sha256,
        expectedSize: asset.size,
        onProgress: onProgress,
      );
      cancelToken.throwIfCancelled();
      return (stagedFile: staged, tag: asset.tag, sha256: asset.sha256);
    } catch (_) {
      try {
        if (await staged.exists()) await staged.delete();
      } catch (_) {}
      rethrow;
    } finally {
      cancelToken.detach(task);
    }
  }

  Future<void> installStagedChannelJar({
    required LocalServerPaths paths,
    required File stagedFile,
    required LocalServerChannel channel,
    required String tag,
    required String sha256,
    required String dataDir,
    bool alreadyVerified = false,
  }) async {
    final valid =
        await stagedFile.exists() &&
        (alreadyVerified ||
            await sha256FileHex(stagedFile) == sha256.toLowerCase());
    if (!valid) {
      try {
        if (await stagedFile.exists()) await stagedFile.delete();
      } catch (_) {}
      throw StateError('Staged channel JAR failed checksum verification');
    }
    final prevMeta = await _readJson(paths.serverMetaPath);
    await _backupDatabaseBeforeSwap(
      dataDir: dataDir,
      oldTag: prevMeta?['tag'] as String?,
    );
    await _swapJarAtomically(stagedFile, File(paths.serverJarPath));
    await _writeJson(paths.serverMetaPath, {
      'channel': channel.name,
      'tag': tag,
      'sha256': sha256.toLowerCase(),
      'checkedAt': DateTime.now().toUtc().toIso8601String(),
    });
    try {
      final oldStaged = File(paths.stagedJarPath);
      if (await oldStaged.exists()) await oldStaged.delete();
      final oldStagedMeta = File(paths.stagedMetaPath);
      if (await oldStagedMeta.exists()) await oldStagedMeta.delete();
    } catch (_) {}
  }

  Future<String> ensureServerJar({
    required LocalServerPaths paths,
    required LocalServerChannel channel,
    required String dataDir,
    required LocalServerCancelToken cancelToken,
    required void Function(int received, int total) onProgress,
  }) async {
    final existing = await readInstalledServerVersion(paths, channel: channel);
    if (existing != null) return existing;

    final dest = File(paths.serverJarPath);
    if (await dest.exists()) {
      final downloaded = await downloadChannelJarToStaging(
        paths: paths,
        channel: channel,
        cancelToken: cancelToken,
        onProgress: onProgress,
      );
      try {
        await installStagedChannelJar(
          paths: paths,
          stagedFile: downloaded.stagedFile,
          channel: channel,
          tag: downloaded.tag,
          sha256: downloaded.sha256,
          dataDir: dataDir,
          alreadyVerified: true,
        );
      } catch (_) {
        try {
          if (await downloaded.stagedFile.exists()) {
            await downloaded.stagedFile.delete();
          }
        } catch (_) {}
        rethrow;
      }
      return downloaded.tag;
    }

    final asset = await _fetchLatestSuwayomiRelease(
      channel,
      cancelToken: cancelToken,
    );
    cancelToken.throwIfCancelled();

    final task = VerifiedDownloadTask(
      client: _clientFactory?.call(),
      userAgent: _userAgent,
    );
    cancelToken.attach(task);
    try {
      await task.downloadToFile(
        url: asset.jarUrl,
        destination: dest,
        expectedSha256: asset.sha256,
        expectedSize: asset.size,
        onProgress: onProgress,
      );
    } finally {
      cancelToken.detach(task);
    }
    cancelToken.throwIfCancelled();

    await _writeJson(paths.serverMetaPath, {
      'channel': channel.name,
      'tag': asset.tag,
      'sha256': asset.sha256,
      'checkedAt': DateTime.now().toUtc().toIso8601String(),
    });
    try {
      final stagedJar = File(paths.stagedJarPath);
      if (await stagedJar.exists()) await stagedJar.delete();
      final stagedMeta = File(paths.stagedMetaPath);
      if (await stagedMeta.exists()) await stagedMeta.delete();
    } catch (_) {}
    return asset.tag;
  }

  Future<String?> checkAndStageUpdate({
    required LocalServerPaths paths,
    required LocalServerChannel channel,
    bool force = false,
  }) {
    final existing = _inFlightUpdateCheck;
    if (existing != null) return existing;
    final token = LocalServerCancelToken();
    _updateCancelToken = token;
    final run = _checkAndStageUpdateInternal(
      paths: paths,
      channel: channel,
      cancelToken: token,
      force: force,
    );
    _inFlightUpdateCheck = run;
    return run.whenComplete(() {
      if (identical(_inFlightUpdateCheck, run)) _inFlightUpdateCheck = null;
      if (identical(_updateCancelToken, token)) _updateCancelToken = null;
    });
  }

  Future<String?> _checkAndStageUpdateInternal({
    required LocalServerPaths paths,
    required LocalServerChannel channel,
    required LocalServerCancelToken cancelToken,
    bool force = false,
  }) async {
    cancelToken.throwIfCancelled();
    final meta = await _readJson(paths.serverMetaPath);
    final currentTag = meta?['tag'] as String?;
    final currentChannel = LocalServerChannel.fromName(
      meta?['channel'] as String?,
    );
    if (currentTag == null || currentChannel != channel) return null;

    if (!force) {
      final checkedRaw = meta?['checkedAt'] as String?;
      final checkedAt = checkedRaw == null ? null : DateTime.tryParse(checkedRaw);
      if (checkedAt != null &&
          DateTime.now().toUtc().difference(checkedAt) < _updateCheckInterval) {
        return readStagedUpdateVersion(paths, channel: channel);
      }
    }

    final asset = await _fetchLatestSuwayomiRelease(
      channel,
      cancelToken: cancelToken,
    );
    cancelToken.throwIfCancelled();

    Future<bool> installedMatches() async {
      final fresh = await _readJson(paths.serverMetaPath);
      return fresh?['tag'] == currentTag &&
          LocalServerChannel.fromName(fresh?['channel'] as String?) == channel;
    }

    if (asset.tag == currentTag) {
      if (await installedMatches()) {
        await _writeJson(paths.serverMetaPath, {
          ...?meta,
          'channel': channel.name,
          'checkedAt': DateTime.now().toUtc().toIso8601String(),
        });
      }
      return null;
    }

    final stagedMeta = await _readJson(paths.stagedMetaPath);
    final stagedFile = File(paths.stagedJarPath);
    if (LocalServerChannel.fromName(stagedMeta?['channel'] as String?) ==
            channel &&
        stagedMeta?['tag'] == asset.tag &&
        stagedMeta?['sha256'] == asset.sha256 &&
        await stagedFile.exists() &&
        await sha256FileHex(stagedFile) == asset.sha256) {
      if (await installedMatches()) {
        await _writeJson(paths.serverMetaPath, {
          ...?meta,
          'channel': channel.name,
          'checkedAt': DateTime.now().toUtc().toIso8601String(),
        });
      }
      return asset.tag;
    }

    final task = VerifiedDownloadTask(
      client: _clientFactory?.call(),
      userAgent: _userAgent,
    );
    cancelToken.attach(task);
    try {
      await task.downloadToFile(
        url: asset.jarUrl,
        destination: stagedFile,
        expectedSha256: asset.sha256,
        expectedSize: asset.size,
      );
    } finally {
      cancelToken.detach(task);
    }
    cancelToken.throwIfCancelled();
    if (!await installedMatches()) {
      try {
        if (await stagedFile.exists()) await stagedFile.delete();
      } catch (_) {}
      return null;
    }
    await _writeJson(paths.stagedMetaPath, {
      'channel': channel.name,
      'tag': asset.tag,
      'sha256': asset.sha256,
    });
    await _writeJson(paths.serverMetaPath, {
      ...?meta,
      'channel': channel.name,
      'checkedAt': DateTime.now().toUtc().toIso8601String(),
    });
    return asset.tag;
  }

  Future<String?> applyStagedUpdateIfPresent(
    LocalServerPaths paths, {
    required LocalServerChannel channel,
    required String dataDir,
  }) async {
    final stagedFile = File(paths.stagedJarPath);
    final stagedMeta = await _readJson(paths.stagedMetaPath);
    if (!await stagedFile.exists() || stagedMeta == null) return null;

    final stagedChannel = LocalServerChannel.fromName(
      stagedMeta['channel'] as String?,
    );
    final tag = stagedMeta['tag'] as String?;
    final sha = stagedMeta['sha256'] as String?;
    if (stagedChannel != channel || tag == null || sha == null) {
      try {
        await stagedFile.delete();
        await File(paths.stagedMetaPath).delete();
      } catch (_) {}
      return null;
    }

    if (await sha256FileHex(stagedFile) != sha.toLowerCase()) {
      try {
        await stagedFile.delete();
        await File(paths.stagedMetaPath).delete();
      } catch (_) {}
      return null;
    }

    final currentMeta = await _readJson(paths.serverMetaPath);
    if (LocalServerChannel.fromName(currentMeta?['channel'] as String?) ==
            channel &&
        currentMeta?['tag'] == tag) {
      try {
        await stagedFile.delete();
        await File(paths.stagedMetaPath).delete();
      } catch (_) {}
      return null;
    }
    await _backupDatabaseBeforeSwap(
      dataDir: dataDir,
      oldTag: currentMeta?['tag'] as String?,
    );

    await _swapJarAtomically(stagedFile, File(paths.serverJarPath));
    try {
      await File(paths.stagedMetaPath).delete();
    } catch (_) {}

    await _writeJson(paths.serverMetaPath, {
      'channel': channel.name,
      'tag': tag,
      'sha256': sha.toLowerCase(),
      'checkedAt': DateTime.now().toUtc().toIso8601String(),
    });
    return tag;
  }

  Future<void> _backupDatabaseBeforeSwap({
    required String dataDir,
    required String? oldTag,
  }) async {
    final safeTag = (oldTag ?? 'previous')
        .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final dbFile = File(p.join(dataDir, 'database.mv.db'));
    if (!await dbFile.exists()) return;
    final now = DateTime.now().toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp =
        '${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}${two(now.second)}';
    final backup = File(
      p.join(dataDir, 'database.mv.db.pre-$safeTag-$stamp.bak'),
    );
    final tmp = File('${backup.path}.tmp');
    try {
      if (await tmp.exists()) await tmp.delete();
      await dbFile.copy(tmp.path);
      await tmp.rename(backup.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
    await _pruneOldDatabaseBackups(dataDir, keep: 3);
  }

  Future<void> _pruneOldDatabaseBackups(String dataDir, {int keep = 3}) async {
    try {
      final dir = Directory(dataDir);
      if (!await dir.exists()) return;
      final backups = <File>[];
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is File) {
          final name = p.basename(entity.path);
          if (name.startsWith('database.mv.db.pre-') && name.endsWith('.bak')) {
            backups.add(entity);
          }
        }
      }
      if (backups.length <= keep) return;
      final dated = <({File file, DateTime modified})>[];
      for (final file in backups) {
        final stat = await file.stat();
        dated.add((file: file, modified: stat.modified));
      }
      dated.sort((a, b) => b.modified.compareTo(a.modified));
      for (final old in dated.skip(keep)) {
        try {
          await old.file.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  Future<void> _swapJarAtomically(File stagedFile, File liveJar) async {
    final backupJar = File('${liveJar.path}.old');
    await liveJar.parent.create(recursive: true);
    try {
      if (await backupJar.exists()) await backupJar.delete();
      if (await liveJar.exists()) await liveJar.rename(backupJar.path);
      await stagedFile.rename(liveJar.path);
      if (await backupJar.exists()) await backupJar.delete();
    } catch (_) {
      if (!await liveJar.exists() && await backupJar.exists()) {
        await backupJar.rename(liveJar.path);
      }
      rethrow;
    }
  }

  Future<JreReleaseAsset> _fetchAdoptiumAsset(
    DesktopTarget target, {
    LocalServerCancelToken? cancelToken,
  }) async {
    final client = _newClient();
    void closeOnCancel() => client.close();
    cancelToken?.addOnCancel(closeOnCancel);
    try {
      cancelToken?.throwIfCancelled();
      final uri = Uri.https(
        'api.adoptium.net',
        '/v3/assets/latest/$kRequiredJavaMajor/hotspot',
        {
          'image_type': 'jre',
          'os': target.adoptiumOs,
          'architecture': target.adoptiumArch,
        },
      );
      final res = await client
          .get(uri, headers: const {'User-Agent': _userAgent})
          .timeout(const Duration(seconds: 20));
      cancelToken?.throwIfCancelled();
      if (res.statusCode != 200) {
        throw StateError('Adoptium API returned HTTP ${res.statusCode}');
      }
      final asset = parseAdoptiumAsset(json.decode(res.body));
      if (asset == null) {
        throw StateError('No Java $kRequiredJavaMajor JRE found for ${target.key}');
      }
      return asset;
    } catch (_) {
      if (cancelToken?.isCancelled == true) {
        throw const VerifiedDownloadCancelled();
      }
      rethrow;
    } finally {
      cancelToken?.removeOnCancel(closeOnCancel);
      client.close();
    }
  }

  Future<SuwayomiReleaseAsset> _fetchLatestSuwayomiRelease(
    LocalServerChannel channel, {
    LocalServerCancelToken? cancelToken,
  }) async {
    final client = _newClient();
    void closeOnCancel() => client.close();
    cancelToken?.addOnCancel(closeOnCancel);
    try {
      cancelToken?.throwIfCancelled();
      final releaseUri = Uri.https(
        'api.github.com',
        '/repos/${suwayomiReleaseRepo(channel)}/releases/latest',
      );
      final releaseRes = await client
          .get(
            releaseUri,
            headers: const {
              'User-Agent': _userAgent,
              'Accept': 'application/vnd.github+json',
            },
          )
          .timeout(const Duration(seconds: 20));
      cancelToken?.throwIfCancelled();
      if (releaseRes.statusCode != 200) {
        throw StateError('GitHub release lookup failed: HTTP ${releaseRes.statusCode}');
      }
      final releaseJson =
          json.decode(releaseRes.body) as Map<String, dynamic>;
      final checksumsUri = findChecksumsAssetUrl(releaseJson);
      final checksumsBody = checksumsUri != null
          ? await fetchHttpsText(
              client: client,
              url: checksumsUri,
              userAgent: _userAgent,
            )
          : null;
      cancelToken?.throwIfCancelled();
      final asset = selectSuwayomiReleaseAsset(releaseJson, checksumsBody);
      if (asset == null) {
        throw StateError('No verified Suwayomi-Server JAR found in release');
      }
      return asset;
    } catch (_) {
      if (cancelToken?.isCancelled == true) {
        throw const VerifiedDownloadCancelled();
      }
      rethrow;
    } finally {
      cancelToken?.removeOnCancel(closeOnCancel);
      client.close();
    }
  }
}

Future<bool> _extractJreArchive(
  String archivePath,
  String destPath, {
  required bool isTarGz,
}) async {
  final destDir = Directory(destPath);
  try {
    if (await destDir.exists()) await destDir.delete(recursive: true);
    await destDir.create(recursive: true);

    final bytes = await File(archivePath).readAsBytes();
    final Archive archive;
    if (isTarGz) {
      final tarBytes = GZipDecoder().decodeBytes(bytes);
      archive = TarDecoder().decodeBytes(tarBytes);
    } else {
      archive = ZipDecoder().decodeBytes(bytes, verify: true);
    }

    var totalBytes = 0;
    String? commonRoot;
    var hasSingleRoot = true;
    for (final entry in archive) {
      if (entry.size < 0) return false;
      totalBytes += entry.size;
      if (totalBytes > _maxExtractBytes) return false;
      final cleaned = entry.name
          .replaceAll('\\', '/')
          .replaceFirst(RegExp(r'^(\./)+'), '')
          .replaceFirst(RegExp(r'^/+'), '');
      if (cleaned.isEmpty) continue;
      final firstSeg = cleaned.split('/').first;
      if (commonRoot == null) {
        commonRoot = firstSeg;
      } else if (commonRoot != firstSeg) {
        hasSingleRoot = false;
      }
    }

    final rootNorm = p.normalize(destDir.path);
    final stripDir = hasSingleRoot ? commonRoot : null;
    final deferredLinks = <({String linkPath, String linkTarget})>[];
    for (final entry in archive) {
      final target = resolveSafeArchiveEntryPath(
        rootNorm: rootNorm,
        rawName: entry.name,
        stripLeadingDir: stripDir,
      );
      if (target == null) return false;
      if (target.isEmpty) continue;

      if (entry.isSymbolicLink) {
        final linkTarget = entry.symbolicLink;
        if (linkTarget == null ||
            linkTarget.isEmpty ||
            p.isAbsolute(linkTarget)) {
          return false;
        }
        final resolved = p.normalize(p.join(p.dirname(target), linkTarget));
        if (!p.isWithin(rootNorm, resolved)) return false;
        deferredLinks.add((linkPath: target, linkTarget: linkTarget));
        continue;
      }

      if (entry.isDirectory) {
        await Directory(target).create(recursive: true);
      } else {
        await Directory(p.dirname(target)).create(recursive: true);
        final out = OutputFileStream(target);
        try {
          entry.writeContent(out);
        } finally {
          await out.close();
        }
      }
    }

    for (final link in deferredLinks) {
      await Directory(p.dirname(link.linkPath)).create(recursive: true);
      final sym = Link(link.linkPath);
      if (await sym.exists()) await sym.delete();
      await sym.create(link.linkTarget);
    }
    return true;
  } catch (_) {
    try {
      if (await destDir.exists()) await destDir.delete(recursive: true);
    } catch (_) {}
    return false;
  }
}

Future<void> _ensurePosixRuntimePermissions(String jreDir) async {
  final binDirs = [
    Directory(p.join(jreDir, 'bin')),
    Directory(p.join(jreDir, 'Contents', 'Home', 'bin')),
  ];
  for (final dir in binDirs) {
    if (!await dir.exists()) continue;
    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) {
        await Process.run('chmod', ['755', entity.path]);
      }
    }
  }
  for (final helper in [
    File(p.join(jreDir, 'lib', 'jspawnhelper')),
    File(p.join(jreDir, 'lib', 'jexec')),
    File(p.join(jreDir, 'Contents', 'Home', 'lib', 'jspawnhelper')),
    File(p.join(jreDir, 'Contents', 'Home', 'lib', 'jexec')),
  ]) {
    if (await helper.exists()) {
      await Process.run('chmod', ['755', helper.path]);
    }
  }
}
