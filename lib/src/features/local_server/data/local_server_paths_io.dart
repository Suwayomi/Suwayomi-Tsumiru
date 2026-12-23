// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class LocalServerPaths {
  const LocalServerPaths(this.rootDir);

  final String rootDir;

  String get runtimeRoot => p.join(rootDir, 'runtime');
  String get jreDir => p.join(rootDir, 'runtime', 'jre');
  String get jreMetaPath => p.join(rootDir, 'runtime', 'jre-meta.json');
  String get serverDir => p.join(rootDir, 'server');
  String get serverJarPath => p.join(rootDir, 'server', 'Suwayomi-Server.jar');
  String get serverMetaPath => p.join(rootDir, 'server', 'server-meta.json');
  String get stagingDir => p.join(rootDir, 'server', 'staging');
  String get stagedJarPath =>
      p.join(rootDir, 'server', 'staging', 'Suwayomi-Server.jar');
  String get stagedMetaPath =>
      p.join(rootDir, 'server', 'staging', 'staged-meta.json');
  String get defaultDataDir => p.join(rootDir, 'data');
  String get pidPath => p.join(rootDir, 'server.pid');
  String get logPath => p.join(rootDir, 'logs', 'local-server.log');

  String get javaExecutablePath {
    if (Platform.isWindows) {
      return p.join(jreDir, 'bin', 'java.exe');
    }
    if (Platform.isMacOS) {
      return p.join(jreDir, 'Contents', 'Home', 'bin', 'java');
    }
    return p.join(jreDir, 'bin', 'java');
  }
}

Future<LocalServerPaths> resolveLocalServerPaths() async {
  final support = await getApplicationSupportDirectory();
  return LocalServerPaths(p.join(support.path, 'local-server'));
}

const _networkFsTypes = {
  'cifs',
  'smb',
  'smb2',
  'smb3',
  'smbfs',
  'nfs',
  'nfs4',
  'afpfs',
  'webdav',
  'fuse.sshfs',
  'fuse.gvfsd-fuse',
  'fuse.rclone',
  'fuse.smbnetfs',
  '9p',
};

Future<bool> isLikelyNetworkPath(String path) async {
  final trimmed = path.trim();
  if (trimmed.isEmpty) return false;
  if (Platform.isWindows) {
    if (trimmed.startsWith(r'\\') || trimmed.startsWith('//')) return true;
    try {
      final drive = trimmed.length >= 2 && trimmed[1] == ':'
          ? trimmed.substring(0, 2)
          : null;
      if (drive != null) {
        final res = await Process.run('net', ['use', drive]);
        if (res.exitCode == 0) return true;
      }
    } catch (_) {}
    return false;
  }
  if (trimmed.contains('/gvfs/') || trimmed.startsWith('smb://') || trimmed.startsWith('nfs://')) {
    return true;
  }
  if (Platform.isLinux) {
    try {
      final mounts = await File('/proc/mounts').readAsLines();
      final norm = p.normalize(trimmed);
      String? bestMount;
      String? bestFs;
      for (final line in mounts) {
        final parts = line.split(' ');
        if (parts.length < 3) continue;
        final mountPoint = parts[1].replaceAll(r'\040', ' ');
        final fsType = parts[2].toLowerCase();
        if (norm == mountPoint ||
            norm.startsWith(mountPoint == '/' ? '/' : '$mountPoint/')) {
          if (bestMount == null || mountPoint.length > bestMount.length) {
            bestMount = mountPoint;
            bestFs = fsType;
          }
        }
      }
      if (bestFs != null && _networkFsTypes.contains(bestFs)) {
        return true;
      }
    } catch (_) {}
    return false;
  }
  if (Platform.isMacOS && trimmed.startsWith('/Volumes/')) {
    try {
      final res = await Process.run('mount', const []);
      if (res.exitCode == 0) {
        final norm = p.normalize(trimmed);
        for (final line in LineSplitter.split(res.stdout as String)) {
          final match = RegExp(r' on (.+?) \(([^,]+)').firstMatch(line);
          if (match == null) continue;
          final mountPoint = match.group(1)!;
          final fsType = match.group(2)!.toLowerCase();
          if ((norm == mountPoint || norm.startsWith('$mountPoint/')) &&
              _networkFsTypes.contains(fsType)) {
            return true;
          }
        }
      }
    } catch (_) {}
  }
  return false;
}

Future<bool> isDataDirAccessible(String path) async {
  try {
    final dir = Directory(path);
    if (!await dir.exists()) return false;
    final probe = File(p.join(dir.path, '.tsumiru-access-probe-$pid'));
    await probe.writeAsBytes(const [], flush: true);
    await probe.delete();
    return true;
  } catch (_) {
    return false;
  }
}

Future<bool> directoryExists(String path) => Directory(path).exists();

Future<void> ensureDirectoryExists(String path) async {
  final dir = Directory(path);
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
}

final _flatpakDocPattern = RegExp(r'^/run/user/\d+/doc/[^/]+/(.+)$');

bool isFlatpakPortalPath(String path) =>
    _flatpakDocPattern.hasMatch(path.trim());

String friendlyDataDirLabel(String path, {String? savedDisplayName}) {
  if (savedDisplayName != null && savedDisplayName.trim().isNotEmpty) {
    return savedDisplayName.trim();
  }
  final match = _flatpakDocPattern.firstMatch(path);
  if (match != null) return match.group(1)!;
  return path;
}

Future<bool> openDirectoryInFileManager(String path) async {
  try {
    final dir = Directory(path);
    if (!await dir.exists()) await dir.create(recursive: true);
    if (Platform.isWindows) {
      await Process.start('explorer.exe', [dir.path], mode: ProcessStartMode.detached);
      return true;
    }
    if (Platform.isMacOS) {
      final res = await Process.run('open', [dir.path]);
      return res.exitCode == 0;
    }
    if (Platform.isLinux) {
      final res = await Process.run('xdg-open', [dir.path]);
      return res.exitCode == 0;
    }
  } catch (_) {}
  return false;
}

Future<String> readLocalServerLogTail(
  String logPath, {
  int maxBytes = 65536,
}) async {
  try {
    final file = File(logPath);
    if (!await file.exists()) return '';
    final length = await file.length();
    final raf = await file.open();
    try {
      final start = length > maxBytes ? length - maxBytes : 0;
      if (start > 0) await raf.setPosition(start);
      final bytes = await raf.read(length - start);
      return utf8.decode(bytes, allowMalformed: true);
    } finally {
      await raf.close();
    }
  } catch (_) {
    return '';
  }
}

Future<void> deleteLocalServerFiles(
  LocalServerPaths paths, {
  required bool includeDefaultData,
}) async {
  for (final target in [
    Directory(paths.runtimeRoot),
    Directory(paths.serverDir),
    Directory(p.dirname(paths.logPath)),
    if (includeDefaultData) Directory(paths.defaultDataDir),
  ]) {
    try {
      if (await target.exists()) await target.delete(recursive: true);
    } catch (_) {}
  }
  try {
    final pidFile = File(paths.pidPath);
    if (await pidFile.exists()) await pidFile.delete();
  } catch (_) {}
}
