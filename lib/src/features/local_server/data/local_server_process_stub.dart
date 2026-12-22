// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import '../domain/local_server_state.dart';
import 'local_server_paths.dart';

class LocalServerPortUnavailableException implements Exception {
  const LocalServerPortUnavailableException(this.port, [this.detail]);

  final int port;
  final String? detail;
}

class RunningLocalServer {
  const RunningLocalServer({
    required this.pid,
    required this.port,
    required this.dataDir,
    required this.reusedExisting,
    this.allowLan = false,
    this.channel = LocalServerChannel.stable,
  });

  final int pid;
  final int port;
  final String dataDir;
  final bool reusedExisting;
  final bool allowLan;
  final LocalServerChannel channel;
}

Future<bool> isPortAvailable(int port, {bool allowLan = false}) async => true;

Future<int> pickLoopbackPort({
  int preferred = kLocalServerDefaultPort,
  bool allowLan = false,
}) async => preferred;

Future<List<String>> detectLocalLanIpv4Addresses() async => const [];

List<String> buildSuwayomiJvmArgs({
  required String jarPath,
  required String dataDir,
  required int port,
  required bool isMacOS,
  required bool isFlatpak,
  bool allowLan = false,
}) => const [];

Future<RunningLocalServer?> detectReusableLocalServer(
  LocalServerPaths paths, {
  required String expectedDataDir,
  bool expectedAllowLan = false,
  LocalServerChannel expectedChannel = LocalServerChannel.stable,
  int? expectedPort,
  void Function(int exitCode)? onUnexpectedExit,
}) async => null;

Future<({RunningLocalServer server, String? version})> spawnAndAwaitLocalServer({
  required LocalServerPaths paths,
  required String dataDir,
  required bool Function() isCancelled,
  int? fixedPort,
  bool allowLan = false,
  LocalServerChannel channel = LocalServerChannel.stable,
  void Function(int exitCode)? onUnexpectedExit,
}) async => throw UnsupportedError('Local server is desktop-only');

Future<void> stopRunningLocalServer(
  RunningLocalServer server,
  LocalServerPaths paths, {
  bool forceStopReused = false,
}) async {}
