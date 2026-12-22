// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../domain/local_server_state.dart';

const kRequiredJavaMajor = 25;

String suwayomiReleaseRepo(LocalServerChannel channel) => switch (channel) {
  LocalServerChannel.stable => 'Suwayomi/Suwayomi-Server',
  LocalServerChannel.preview => 'Suwayomi/Suwayomi-Server-preview',
};

@immutable
class DesktopTarget {
  const DesktopTarget({
    required this.adoptiumOs,
    required this.adoptiumArch,
    required this.isTarGz,
  });

  final String adoptiumOs;
  final String adoptiumArch;
  final bool isTarGz;

  String get key => '$adoptiumOs-$adoptiumArch';
}

@immutable
class JreReleaseAsset {
  const JreReleaseAsset({
    required this.version,
    required this.url,
    required this.size,
    required this.sha256,
  });

  final String version;
  final Uri url;
  final int size;
  final String sha256;
}

@immutable
class SuwayomiReleaseAsset {
  const SuwayomiReleaseAsset({
    required this.tag,
    required this.jarUrl,
    required this.size,
    required this.sha256,
  });

  final String tag;
  final Uri jarUrl;
  final int size;
  final String sha256;
}

DesktopTarget? resolveDesktopTarget({
  required String operatingSystem,
  required String platformVersion,
}) {
  final ver = platformVersion.toLowerCase();
  final isArm64 = ver.contains('arm64') || ver.contains('aarch64');
  return switch (operatingSystem) {
    'linux' => DesktopTarget(
      adoptiumOs: 'linux',
      adoptiumArch: isArm64 ? 'aarch64' : 'x64',
      isTarGz: true,
    ),
    'macos' => DesktopTarget(
      adoptiumOs: 'mac',
      adoptiumArch: isArm64 ? 'aarch64' : 'x64',
      isTarGz: true,
    ),
    'windows' => const DesktopTarget(
      adoptiumOs: 'windows',
      adoptiumArch: 'x64',
      isTarGz: false,
    ),
    _ => null,
  };
}

Map<String, String> parseChecksumsSha256(String content) {
  final result = <String, String>{};
  for (final rawLine in LineSplitter.split(content)) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final match = RegExp(r'^([0-9a-fA-F]{64})\s+\*?(.+)$').firstMatch(line);
    if (match == null) continue;
    result[match.group(2)!.trim()] = match.group(1)!.toLowerCase();
  }
  return result;
}

JreReleaseAsset? parseAdoptiumAsset(dynamic decoded) {
  if (decoded is! List || decoded.isEmpty) return null;
  final first = decoded.first;
  if (first is! Map<String, dynamic>) return null;
  final binary = first['binary'];
  final versionMap = first['version'];
  if (binary is! Map<String, dynamic>) return null;
  final pkg = binary['package'];
  if (pkg is! Map<String, dynamic>) return null;
  final link = pkg['link'];
  final size = pkg['size'];
  final checksum = pkg['checksum'];
  if (link is! String || size is! int || checksum is! String) return null;
  final uri = Uri.tryParse(link);
  if (uri == null || uri.scheme != 'https') return null;
  final version = versionMap is Map<String, dynamic>
      ? (versionMap['semver'] as String? ??
            versionMap['openjdk_version'] as String? ??
            '$kRequiredJavaMajor')
      : '$kRequiredJavaMajor';
  return JreReleaseAsset(
    version: version,
    url: uri,
    size: size,
    sha256: checksum.toLowerCase(),
  );
}

SuwayomiReleaseAsset? selectSuwayomiReleaseAsset(
  Map<String, dynamic> releaseJson, [
  String? checksumsBody,
]) {
  final tag = releaseJson['tag_name'];
  final assetsJson = releaseJson['assets'];
  if (tag is! String || tag.isEmpty || assetsJson is! List) return null;
  final checksums = checksumsBody != null
      ? parseChecksumsSha256(checksumsBody)
      : const <String, String>{};
  for (final raw in assetsJson) {
    if (raw is! Map<String, dynamic>) continue;
    final name = raw['name'];
    final urlStr = raw['browser_download_url'];
    final size = raw['size'];
    if (name is! String || urlStr is! String || size is! int) continue;
    if (!name.startsWith('Suwayomi-Server-') || !name.endsWith('.jar')) {
      continue;
    }
    var sha = checksums[name];
    if (sha == null) {
      final digest = raw['digest'];
      if (digest is String && digest.toLowerCase().startsWith('sha256:')) {
        final hex = digest.substring(7).trim().toLowerCase();
        if (RegExp(r'^[0-9a-f]{64}$').hasMatch(hex)) {
          sha = hex;
        }
      }
    }
    if (sha == null) continue;
    final uri = Uri.tryParse(urlStr);
    if (uri == null || uri.scheme != 'https') continue;
    return SuwayomiReleaseAsset(
      tag: tag,
      jarUrl: uri,
      size: size,
      sha256: sha,
    );
  }
  return null;
}

Uri? findChecksumsAssetUrl(Map<String, dynamic> releaseJson) {
  final assetsJson = releaseJson['assets'];
  if (assetsJson is! List) return null;
  for (final raw in assetsJson) {
    if (raw is! Map<String, dynamic>) continue;
    if (raw['name'] != 'Checksums.sha256') continue;
    final urlStr = raw['browser_download_url'];
    if (urlStr is! String) continue;
    final uri = Uri.tryParse(urlStr);
    if (uri != null && uri.scheme == 'https') return uri;
  }
  return null;
}
