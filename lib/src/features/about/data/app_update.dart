import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:pub_semver/pub_semver.dart';

import '../../../constants/app_distribution.dart';

const _channel = MethodChannel('tsumiru/app_update');

class AppUpdateAsset {
  final String downloadUrl;
  final int size;
  final String? digest;
  const AppUpdateAsset({
    required this.downloadUrl,
    required this.size,
    this.digest,
  });
}

class AppUpdateInfo {
  final Version version;
  final AppUpdateAsset? asset;
  const AppUpdateInfo({required this.version, this.asset});

  @override
  String toString() => version.toString();
}

const _windowsUpdateDirName = '.tsumiru-update';

Directory windowsInstallDir() =>
    Directory(p.dirname(Platform.resolvedExecutable));

Future<bool> _canWriteUpdateDir(Directory install) async {
  try {
    final dir = Directory(p.join(install.path, _windowsUpdateDirName));
    await dir.create(recursive: true);
    final probe = File(p.join(dir.path, '.write-probe-$pid'));
    await probe.writeAsBytes(const [], flush: true);
    await probe.delete();
    return true;
  } catch (_) {
    return false;
  }
}

bool get isLinuxX64 =>
    !kIsWeb && Platform.isLinux && Platform.version.contains('"linux_x64"');

Future<bool> _canWriteExecutableInDir(Directory dir) async {
  File? probe;
  try {
    probe = File(p.join(dir.path, '.tsumiru-update-probe-$pid'));
    await probe.writeAsBytes(const [], flush: true);
    final chmod = await Process.run('chmod', ['755', probe.path]);
    return chmod.exitCode == 0;
  } catch (_) {
    return false;
  } finally {
    try {
      if (probe != null && await probe.exists()) await probe.delete();
    } catch (_) {}
  }
}

Future<File?> linuxAppImageFile({
  Map<String, String>? environment,
  String? resolvedExecutable,
}) async {
  final env = environment ?? Platform.environment;
  if (env['FLATPAK_ID'] != null) return null;
  final raw = env['APPIMAGE'];
  final rawAppDir = env['APPDIR'];
  if (raw == null ||
      raw.isEmpty ||
      !p.isAbsolute(raw) ||
      rawAppDir == null ||
      rawAppDir.isEmpty ||
      !p.isAbsolute(rawAppDir)) {
    return null;
  }
  try {
    final resolvedAppDir = await Directory(rawAppDir).resolveSymbolicLinks();
    final resolvedExec = await File(
      resolvedExecutable ?? Platform.resolvedExecutable,
    ).resolveSymbolicLinks();
    if (!p.isWithin(resolvedAppDir, resolvedExec)) return null;
    final resolved = await File(raw).resolveSymbolicLinks();
    if (await FileSystemEntity.type(resolved, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    final dir = p.dirname(resolved);
    if (p.rootPrefix(dir) == dir) return null;
    return File(resolved);
  } catch (_) {
    return null;
  }
}

final inAppSelfUpdateProvider = FutureProvider<bool>((ref) async {
  if (kIsWeb || isGooglePlayBuild) return false;
  if (Platform.isAndroid) {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
  if (Platform.isWindows) {
    if (!kReleaseMode || !isSelfUpdateBuild) return false;
    final install = windowsInstallDir();
    if (p.rootPrefix(install.path) == install.path) return false;
    return _canWriteUpdateDir(install);
  }
  if (isLinuxX64) {
    if (!kReleaseMode || !isSelfUpdateBuild) return false;
    final target = await linuxAppImageFile();
    if (target == null) return false;
    return _canWriteExecutableInDir(target.parent);
  }
  return false;
});

Future<List<String>> fetchSupportedAbis() async {
  if (kIsWeb || !Platform.isAndroid) return const [];
  try {
    final abis = await _channel.invokeMethod<List>('supportedAbis');
    return abis?.whereType<String>().toList() ?? const [];
  } on MissingPluginException {
    return const [];
  } on PlatformException {
    return const [];
  }
}

const maxUpdateAssetBytes = 300 * 1024 * 1024;

final _digestPattern = RegExp(r'^sha256:[0-9a-fA-F]{64}$');

AppUpdateAsset? _assetFrom(Map<String, dynamic> json) {
  final url = json['browser_download_url'];
  final size = json['size'];
  if (url is! String || size is! int) return null;
  final digest = json['digest'];
  return AppUpdateAsset(
    downloadUrl: url,
    size: size,
    digest: digest is String && _digestPattern.hasMatch(digest) ? digest : null,
  );
}

bool _isUsableAsset(AppUpdateAsset? asset) =>
    asset != null &&
    asset.size > 0 &&
    asset.size <= maxUpdateAssetBytes &&
    asset.digest != null;

AppUpdateAsset? _firstUsable(List<Map<String, dynamic>> assets, String suffix) {
  for (final json in assets) {
    final name = json['name'];
    if (name is! String || !name.endsWith(suffix)) continue;
    final asset = _assetFrom(json);
    if (_isUsableAsset(asset)) return asset;
  }
  return null;
}

/// ABI match in order, else universal; skips assets with a bad size or digest.
AppUpdateAsset? pickApkAsset(dynamic assetsJson, List<String> abis) {
  if (assetsJson is! List) return null;
  final assets = assetsJson.whereType<Map<String, dynamic>>().toList();
  for (final abi in abis) {
    final asset = _firstUsable(assets, '-android-$abi.apk');
    if (asset != null) return asset;
  }
  return _firstUsable(assets, '-android-universal.apk');
}

AppUpdateAsset? pickWindowsAsset(dynamic assetsJson) {
  if (assetsJson is! List) return null;
  final assets = assetsJson.whereType<Map<String, dynamic>>().toList();
  return _firstUsable(assets, '-windows-x64.zip');
}

AppUpdateAsset? pickLinuxAppImageAsset(dynamic assetsJson) {
  if (assetsJson is! List) return null;
  final assets = assetsJson.whereType<Map<String, dynamic>>().toList();
  return _firstUsable(assets, '-linux-x86_64.AppImage');
}

String appUpdateFileName() {
  if (kIsWeb) return 'update.apk';
  if (Platform.isWindows) return 'update.zip';
  if (Platform.isLinux) return 'update.AppImage';
  return 'update.apk';
}

Future<Directory> appUpdateDir() async {
  Directory base;
  try {
    base = await getApplicationCacheDirectory();
  } catch (_) {
    base = await getTemporaryDirectory();
  }
  final dir = Directory(p.join(base.path, 'app_update'));
  if (!await dir.exists()) await dir.create(recursive: true);
  return dir;
}

Future<Directory?> appUpdateDirIfExists() async {
  Directory base;
  try {
    base = await getApplicationCacheDirectory();
  } catch (_) {
    base = await getTemporaryDirectory();
  }
  final dir = Directory(p.join(base.path, 'app_update'));
  if (!await dir.exists()) return null;
  return dir;
}

/// Reuse survives the restart from granting install permission.
Future<File?> verifiedPendingUpdate({
  required String version,
  required AppUpdateAsset asset,
  Directory? dir,
}) async {
  if (asset.digest == null) return null;
  try {
    final d = dir ?? await appUpdateDirIfExists();
    if (d == null) return null;
    final file = File(p.join(d.path, appUpdateFileName()));
    final sidecar = File(p.join(d.path, 'update.json'));
    if (!await file.exists() || !await sidecar.exists()) return null;
    final meta =
        json.decode(await sidecar.readAsString()) as Map<String, dynamic>;
    if (meta['digest'] == asset.digest && meta['version'] == version) {
      if (await file.length() != asset.size) return null;
      return file;
    }
  } catch (_) {}
  return null;
}

Future<void> deletePendingAppUpdate() async {
  try {
    final dir = await appUpdateDirIfExists();
    if (dir == null) return;
    final fileName = appUpdateFileName();
    for (final name in [fileName, '$fileName.part', 'update.json']) {
      try {
        final f = File(p.join(dir.path, name));
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  } catch (_) {}
}

/// Drops caught-up, partial, or orphaned update files.
Future<void> pruneStaleAppUpdate(String installedVersion) async {
  if (isGooglePlayBuild ||
      kIsWeb ||
      (!Platform.isAndroid && !Platform.isWindows && !Platform.isLinux)) {
    return;
  }
  try {
    final dir = await appUpdateDirIfExists();
    if (dir == null) return;
    final name = appUpdateFileName();
    final part = File(p.join(dir.path, '$name.part'));
    final sidecar = File(p.join(dir.path, 'update.json'));
    final assetFile = File(p.join(dir.path, name));
    try {
      if (await part.exists()) await part.delete();
    } catch (_) {}
    if (!await sidecar.exists()) {
      try {
        if (await assetFile.exists()) await assetFile.delete();
      } catch (_) {}
      return;
    }
    try {
      final meta =
          json.decode(await sidecar.readAsString()) as Map<String, dynamic>;
      final downloaded = meta['version'];
      if (downloaded is! String) {
        if (await assetFile.exists()) await assetFile.delete();
        return;
      }
      if (Version.parse(installedVersion)
              .compareTo(Version.parse(downloaded)) >=
          0) {
        await dir.delete(recursive: true);
      }
    } catch (_) {
      try {
        if (await assetFile.exists()) await assetFile.delete();
      } catch (_) {}
    }
  } catch (_) {}
}

const _maxUnpackedUpdateBytes = 1024 * 1024 * 1024;

String _digestHex(String digest) =>
    digest.substring('sha256:'.length).toLowerCase();

Future<String> _sha256File(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();

Future<String?> _extractWindowsUpdate(
  String zipPath,
  String updateRoot,
  String expectedDigest,
) async {
  final incomingDir = Directory(p.join(updateRoot, 'incoming'));
  final stageDir = Directory(p.join(updateRoot, 'new'));
  InputFileStream? input;
  var ok = false;
  try {
    final zipFile = File(zipPath);
    if (!await zipFile.exists()) return null;
    if (await _sha256File(zipFile) != _digestHex(expectedDigest)) return null;

    if (await incomingDir.exists()) {
      await incomingDir.delete(recursive: true);
    }
    await incomingDir.create(recursive: true);
    input = InputFileStream(zipPath);
    final archive = ZipDecoder().decodeStream(input, verify: true);
    var totalBytes = 0;
    for (final entry in archive) {
      if (entry.size < 0) return null;
      totalBytes += entry.size;
      if (totalBytes > _maxUnpackedUpdateBytes) return null;
    }
    final incomingRoot = p.normalize(incomingDir.path);
    final written = <String>[];
    final seen = <String>{};
    for (final entry in archive) {
      final raw = entry.name;
      if (entry.isSymbolicLink || raw.contains(':') || raw.contains('\x00')) {
        return null;
      }
      final target = p.normalize(
        p.join(incomingRoot, raw.replaceAll('\\', '/')),
      );
      if (target == incomingRoot && entry.isDirectory) continue;
      if (!p.isWithin(incomingRoot, target)) return null;
      if (entry.isDirectory) {
        await Directory(target).create(recursive: true);
      } else {
        final rel = p.relative(target, from: incomingRoot);
        final relWin = rel.replaceAll('/', '\\');
        final relLower = relWin.toLowerCase();
        if (relLower == 'manifest.txt' ||
            relLower == _windowsUpdateDirName ||
            relLower.startsWith('$_windowsUpdateDirName\\') ||
            !seen.add(relLower)) {
          return null;
        }
        await Directory(p.dirname(target)).create(recursive: true);
        final out = OutputFileStream(target);
        try {
          entry.writeContent(out);
        } finally {
          await out.close();
        }
        written.add(relWin);
      }
    }
    final manifest = StringBuffer();
    for (final relWin in written) {
      final file = File(
        p.join(incomingRoot, relWin.replaceAll('\\', p.separator)),
      );
      final raf = await file.open(mode: FileMode.append);
      try {
        await raf.flush();
      } finally {
        await raf.close();
      }
      final size = await file.length();
      final digest = await _sha256File(file);
      manifest.writeln('$digest $size $relWin');
    }
    manifest.writeln('end ${written.length}');
    await File(p.join(incomingRoot, 'manifest.txt')).writeAsString(
      manifest.toString(),
      encoding: utf8,
      flush: true,
    );
    if (await stageDir.exists()) {
      await stageDir.delete(recursive: true);
    }
    await incomingDir.rename(stageDir.path);
    ok = true;
    return stageDir.path;
  } catch (_) {
    return null;
  } finally {
    try {
      await input?.close();
    } catch (_) {}
    if (!ok) {
      try {
        if (await incomingDir.exists()) {
          await incomingDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }
}

Future<Directory?> stageWindowsUpdate(
  File zip,
  Directory install,
  String expectedDigest,
) async {
  final zipPath = zip.path;
  final updateRoot = p.join(install.path, _windowsUpdateDirName);
  final staged = await Isolate.run(
    () => _extractWindowsUpdate(zipPath, updateRoot, expectedDigest),
  );
  return staged == null ? null : Directory(staged);
}

const _elfMagic = [0x7F, 0x45, 0x4C, 0x46];

Future<bool> _hasElfHeader(File file) async {
  final raf = await file.open();
  try {
    final bytes = await raf.read(_elfMagic.length);
    if (bytes.length < _elfMagic.length) return false;
    for (var i = 0; i < _elfMagic.length; i++) {
      if (bytes[i] != _elfMagic[i]) return false;
    }
    return true;
  } finally {
    await raf.close();
  }
}

Future<bool> _replaceLinuxAppImage(
  String downloadedPath,
  String targetPath,
  String expectedDigest,
) async {
  Directory? stagingDir;
  try {
    final downloaded = File(downloadedPath);
    if (!await downloaded.exists()) return false;
    final wantHash = _digestHex(expectedDigest);
    if (await _sha256File(downloaded) != wantHash) return false;
    if (!await _hasElfHeader(downloaded)) return false;

    if (await FileSystemEntity.type(targetPath, followLinks: false) !=
        FileSystemEntityType.file) {
      return false;
    }
    final targetStat = await File(targetPath).stat();
    final modeBits = targetStat.mode == 0
        ? 0x1ED
        : ((targetStat.mode & 0x1FF) | 0x40);

    stagingDir = await Directory(
      p.dirname(targetPath),
    ).createTemp('.tsumiru-update-');
    final stagedPath = p.join(stagingDir.path, p.basename(targetPath));
    final staged = File(stagedPath);
    final out = staged.openWrite();
    try {
      await downloaded.openRead().pipe(out);
    } catch (_) {
      try {
        await out.close();
      } catch (_) {}
      rethrow;
    }
    final raf = await staged.open(mode: FileMode.append);
    try {
      await raf.flush();
    } finally {
      await raf.close();
    }
    if (await _sha256File(staged) != wantHash) return false;

    final chmod = await Process.run('chmod', [
      modeBits.toRadixString(8),
      stagedPath,
    ]);
    if (chmod.exitCode != 0) return false;

    await staged.rename(targetPath);
    return true;
  } catch (_) {
    return false;
  } finally {
    if (stagingDir != null) {
      try {
        if (await stagingDir.exists()) await stagingDir.delete(recursive: true);
      } catch (_) {}
    }
  }
}

Future<bool> installLinuxAppImageUpdate(
  File downloaded,
  File target,
  String expectedDigest,
) {
  final downloadedPath = downloaded.path;
  final targetPath = target.path;
  return Isolate.run(
    () => _replaceLinuxAppImage(downloadedPath, targetPath, expectedDigest),
  );
}

const _appImageStrippedEnvKeys = {
  'APPIMAGE',
  'APPDIR',
  'ARGV0',
  'OWD',
  'APPIMAGE_COMMAND',
  'APPIMAGE_SILENT_INSTALL',
};

const _colonPathEnvKeys = {
  'LD_LIBRARY_PATH',
  'LD_PRELOAD',
  'PATH',
  'XDG_DATA_DIRS',
  'GTK_PATH',
  'GSETTINGS_SCHEMA_DIR',
  'QT_PLUGIN_PATH',
  'GI_TYPELIB_PATH',
  'GST_PLUGIN_PATH',
  'PYTHONPATH',
  'PERLLIB',
};

Map<String, String> linuxAppImageRelaunchEnvironment(
  Map<String, String> source,
) {
  final rawAppDir = source['APPDIR'];
  final appDir = rawAppDir == null || rawAppDir.isEmpty
      ? null
      : p.normalize(rawAppDir);
  bool pointsIntoAppDir(String value) =>
      appDir != null && (value == appDir || value.startsWith('$appDir/'));

  final cleaned = <String, String>{};
  for (final entry in source.entries) {
    final key = entry.key;
    final value = entry.value;
    if (_appImageStrippedEnvKeys.contains(key)) continue;
    if (appDir != null && _colonPathEnvKeys.contains(key)) {
      final kept = value
          .split(':')
          .where((segment) => segment.isNotEmpty && !pointsIntoAppDir(segment))
          .toList();
      if (kept.isNotEmpty) cleaned[key] = kept.join(':');
      continue;
    }
    if (pointsIntoAppDir(value)) continue;
    cleaned[key] = value;
  }
  return cleaned;
}

Future<void> launchLinuxAppImageAfterExit(
  File target, {
  int? waitPid,
  Map<String, String>? environment,
}) async {
  final env = linuxAppImageRelaunchEnvironment(
    environment ?? Platform.environment,
  );
  // Wait for the old process to close its window and SQLite handles before exec.
  await Process.start(
    '/bin/sh',
    [
      '-c',
      r'i=0; while kill -0 "$1" 2>/dev/null && [ "$i" -lt 600 ]; do sleep 0.1 2>/dev/null || sleep 1; i=$((i+1)); done; exec "$2"',
      '_',
      '${waitPid ?? pid}',
      target.path,
    ],
    mode: ProcessStartMode.detached,
    environment: env,
    includeParentEnvironment: false,
  );
}

class AppUpdateCancelled implements Exception {
  const AppUpdateCancelled();
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value ??= data;
  @override
  void close() {}
}

class AppUpdateDownloadTask {
  final http.Client _client;
  bool _cancelled = false;

  AppUpdateDownloadTask({http.Client? client})
      : _client = client ?? http.Client();

  void cancel() {
    _cancelled = true;
    _client.close();
  }

  void _throwIfCancelled() {
    if (_cancelled) throw const AppUpdateCancelled();
  }

  static const _timeout = Duration(seconds: 30);

  Future<File> download({
    required Uri url,
    required String version,
    required int expectedSize,
    required String expectedDigest,
    required Directory dir,
    required void Function(int received, int total) onProgress,
  }) async {
    if (url.scheme != 'https') {
      throw StateError('Update URL must be https: $url');
    }
    if (expectedSize <= 0 || expectedSize > maxUpdateAssetBytes) {
      throw StateError('Refusing asset of $expectedSize bytes');
    }
    try {
      var current = url;
      http.StreamedResponse? response;
      for (var i = 0; i < 10; i++) {
        _throwIfCancelled();
        final request = http.Request('GET', current)..followRedirects = false;
        final streamed = await _client.send(request).timeout(_timeout);
        if (streamed.isRedirect) {
          await streamed.stream.drain<void>();
          final location = streamed.headers['location'];
          if (location == null) throw StateError('Redirect without location');
          final next = current.resolve(location);
          if (next.scheme != 'https') {
            throw StateError('Redirect left https: $next');
          }
          current = next;
          continue;
        }
        response = streamed;
        break;
      }
      final body = response;
      if (body == null) throw StateError('Too many redirects');
      if (body.statusCode != 200) {
        await body.stream.drain<void>();
        throw StateError('Download failed: HTTP ${body.statusCode}');
      }
      final fileName = appUpdateFileName();
      final part = File(p.join(dir.path, '$fileName.part'));
      var ok = false;
      try {
        final output = part.openWrite();
        final digests = _DigestSink();
        final hash = sha256.startChunkedConversion(digests);
        var received = 0;
        try {
          await for (final chunk in body.stream.timeout(_timeout)) {
            _throwIfCancelled();
            received += chunk.length;
            if (received > expectedSize) {
              throw StateError('Download grew past asset size');
            }
            hash.add(chunk);
            output.add(chunk);
            onProgress(received, expectedSize);
          }
          _throwIfCancelled();
          hash.close();
          await output.close();
        } catch (_) {
          hash.close();
          await output.close();
          rethrow;
        }
        if (received != expectedSize) {
          throw StateError('Size mismatch: got $received, want $expectedSize');
        }
        final actual = digests.value.toString();
        if (actual != _digestHex(expectedDigest)) {
          throw StateError('Digest mismatch');
        }
        final sidecar = File(p.join(dir.path, 'update.json'));
        if (await sidecar.exists()) await sidecar.delete();
        final file = await part.rename(p.join(dir.path, fileName));
        await sidecar.writeAsString(
          json.encode({'version': version, 'digest': expectedDigest}),
        );
        ok = true;
        return file;
      } finally {
        if (!ok) {
          try {
            if (await part.exists()) await part.delete();
          } catch (_) {}
        }
      }
    } catch (_) {
      if (_cancelled) throw const AppUpdateCancelled();
      rethrow;
    } finally {
      _client.close();
    }
  }
}

Future<void> requestAppInstall(String apkPath) =>
    _channel.invokeMethod<bool>('install', {'path': apkPath});
