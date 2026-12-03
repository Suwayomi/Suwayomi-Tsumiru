import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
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

/// Closed unless the release channel confirms a sideload install.
final inAppSelfUpdateProvider = FutureProvider<bool>((ref) async {
  if (kIsWeb || !Platform.isAndroid || isGooglePlayBuild) return false;
  try {
    return await _channel.invokeMethod<bool>('isAvailable') ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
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

AppUpdateAsset? _assetFrom(Map<String, dynamic> json) {
  final url = json['browser_download_url'];
  final size = json['size'];
  if (url is! String || size is! int) return null;
  final digest = json['digest'];
  return AppUpdateAsset(
    downloadUrl: url,
    size: size,
    digest: digest is String ? digest : null,
  );
}

/// ABI match in order, else the universal APK.
AppUpdateAsset? pickApkAsset(dynamic assetsJson, List<String> abis) {
  if (assetsJson is! List) return null;
  final assets = assetsJson.whereType<Map<String, dynamic>>().toList();
  bool matches(Map<String, dynamic> json, String suffix) {
    final name = json['name'];
    return name is String && name.endsWith(suffix);
  }
  for (final abi in abis) {
    for (final json in assets) {
      if (matches(json, '-android-$abi.apk')) return _assetFrom(json);
    }
  }
  for (final json in assets) {
    if (matches(json, '-android-universal.apk')) return _assetFrom(json);
  }
  return null;
}

Future<Directory> appUpdateDir() async {
  Directory base;
  try {
    base = await getApplicationCacheDirectory();
  } catch (_) {
    base = await getTemporaryDirectory();
  }
  final dir = Directory('${base.path}/app_update');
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
  final dir = Directory('${base.path}/app_update');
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
    final apk = File('${d.path}/update.apk');
    final sidecar = File('${d.path}/update.json');
    if (!await apk.exists() || !await sidecar.exists()) return null;
    final meta =
        json.decode(await sidecar.readAsString()) as Map<String, dynamic>;
    if (meta['digest'] == asset.digest && meta['version'] == version) {
      if (await apk.length() != asset.size) return null;
      return apk;
    }
  } catch (_) {}
  return null;
}

/// Drops a downloaded APK once the installed build has caught up to it.
Future<void> pruneStaleAppUpdate(String installedVersion) async {
  if (kIsWeb || !Platform.isAndroid) return;
  try {
    final dir = await appUpdateDirIfExists();
    if (dir == null) return;
    final sidecar = File('${dir.path}/update.json');
    if (!await sidecar.exists()) return;
    final meta =
        json.decode(await sidecar.readAsString()) as Map<String, dynamic>;
    final downloaded = meta['version'];
    if (downloaded is! String) return;
    if (Version.parse(installedVersion).compareTo(Version.parse(downloaded)) >=
        0) {
      await dir.delete(recursive: true);
    }
  } catch (_) {}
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

class ApkDownloadTask {
  final http.Client _client;
  bool _cancelled = false;

  ApkDownloadTask({http.Client? client}) : _client = client ?? http.Client();

  void cancel() {
    _cancelled = true;
    _client.close();
  }

  void _throwIfCancelled() {
    if (_cancelled) throw const AppUpdateCancelled();
  }

  Future<File> download({
    required Uri url,
    required String version,
    required int expectedSize,
    required String expectedDigest,
    required Directory dir,
    required void Function(int received, int total) onProgress,
  }) async {
    var current = url;
    http.StreamedResponse? response;
    for (var i = 0; i < 10; i++) {
      _throwIfCancelled();
      final request = http.Request('GET', current)..followRedirects = false;
      final streamed = await _client.send(request);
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
    final part = File('${dir.path}/update.apk.part');
    final output = part.openWrite();
    final digests = _DigestSink();
    final hash = sha256.startChunkedConversion(digests);
    var received = 0;
    try {
      await for (final chunk in body.stream) {
        _throwIfCancelled();
        received += chunk.length;
        if (received > expectedSize) throw StateError('Download grew past asset size');
        hash.add(chunk);
        output.add(chunk);
        onProgress(received, expectedSize);
      }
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
    final want = expectedDigest.startsWith('sha256:')
        ? expectedDigest.substring('sha256:'.length)
        : expectedDigest;
    if (actual.toLowerCase() != want.toLowerCase()) {
      throw StateError('Digest mismatch');
    }
    final sidecar = File('${dir.path}/update.json');
    if (await sidecar.exists()) await sidecar.delete();
    final apk = await part.rename('${dir.path}/update.apk');
    await sidecar.writeAsString(
      json.encode({'version': version, 'digest': expectedDigest}),
    );
    return apk;
  }
}

Future<void> requestAppInstall(String apkPath) =>
    _channel.invokeMethod<bool>('install', {'path': apkPath});
