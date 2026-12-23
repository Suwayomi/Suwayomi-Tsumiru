// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:http/http.dart' as http;

import '../domain/local_server_state.dart';
import 'local_server_paths.dart';
import 'local_server_release.dart';

DesktopTarget? detectDesktopTarget() => null;

class LocalServerCancelToken {
  bool get isCancelled => false;
  void cancel() {}
}

class LocalServerDownloader {
  LocalServerDownloader({http.Client Function()? clientFactory});

  void cancelUpdateCheck() {}

  Future<void> cancelAndWaitUpdateCheck() async {}

  Future<({dynamic stagedFile, String tag, String sha256})>
  downloadChannelJarToStaging({
    required LocalServerPaths paths,
    required LocalServerChannel channel,
    required LocalServerCancelToken cancelToken,
    required void Function(int received, int total) onProgress,
  }) async => throw UnsupportedError('Local server is desktop-only');

  Future<void> installStagedChannelJar({
    required LocalServerPaths paths,
    required dynamic stagedFile,
    required LocalServerChannel channel,
    required String tag,
    required String sha256,
    required String dataDir,
    bool alreadyVerified = false,
  }) async => throw UnsupportedError('Local server is desktop-only');

  Future<String?> readInstalledJreVersion(LocalServerPaths paths) async => null;
  Future<String?> readInstalledServerVersion(
    LocalServerPaths paths, {
    LocalServerChannel channel = LocalServerChannel.stable,
  }) async => null;
  Future<String?> readStagedUpdateVersion(
    LocalServerPaths paths, {
    LocalServerChannel channel = LocalServerChannel.stable,
  }) async => null;

  Future<String> ensureRuntime({
    required LocalServerPaths paths,
    required LocalServerCancelToken cancelToken,
    required void Function(int received, int total) onProgress,
    required void Function() onExtracting,
  }) async => throw UnsupportedError('Local server is desktop-only');

  Future<String> ensureServerJar({
    required LocalServerPaths paths,
    required LocalServerChannel channel,
    required String dataDir,
    required LocalServerCancelToken cancelToken,
    required void Function(int received, int total) onProgress,
  }) async => throw UnsupportedError('Local server is desktop-only');

  Future<String?> checkAndStageUpdate({
    required LocalServerPaths paths,
    required LocalServerChannel channel,
    bool force = false,
  }) async => null;

  Future<String?> applyStagedUpdateIfPresent(
    LocalServerPaths paths, {
    required LocalServerChannel channel,
    required String dataDir,
  }) async => null;
}
