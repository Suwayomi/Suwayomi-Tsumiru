// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

class LocalServerPaths {
  const LocalServerPaths(this.rootDir);

  final String rootDir;

  String get runtimeRoot => '$rootDir/runtime';
  String get jreDir => '$rootDir/runtime/jre';
  String get jreMetaPath => '$rootDir/runtime/jre-meta.json';
  String get serverDir => '$rootDir/server';
  String get serverJarPath => '$rootDir/server/Suwayomi-Server.jar';
  String get serverMetaPath => '$rootDir/server/server-meta.json';
  String get stagingDir => '$rootDir/server/staging';
  String get stagedJarPath => '$rootDir/server/staging/Suwayomi-Server.jar';
  String get stagedMetaPath => '$rootDir/server/staging/staged-meta.json';
  String get defaultDataDir => '$rootDir/data';
  String get pidPath => '$rootDir/server.pid';
  String get logPath => '$rootDir/logs/local-server.log';
  String get javaExecutablePath => '$jreDir/bin/java';
}

Future<LocalServerPaths> resolveLocalServerPaths() async =>
    throw UnsupportedError('Local server is desktop-only');

Future<bool> isLikelyNetworkPath(String path) async => false;

bool isFlatpakPortalPath(String path) => false;

Future<bool> isDataDirAccessible(String path) async => false;

Future<bool> directoryExists(String path) async => false;

Future<void> ensureDirectoryExists(String path) async {}

String friendlyDataDirLabel(String path, {String? savedDisplayName}) =>
    savedDisplayName ?? path;

Future<bool> openDirectoryInFileManager(String path) async => false;

Future<String> readLocalServerLogTail(String logPath, {int maxBytes = 65536}) async =>
    '';

Future<void> deleteLocalServerFiles(
  LocalServerPaths paths, {
  required bool includeDefaultData,
}) async {}
