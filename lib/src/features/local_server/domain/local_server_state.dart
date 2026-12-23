// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';

const kLocalServerDefaultPort = 45681;
const kLocalServerMinPort = 1024;
const kLocalServerMaxPort = 65535;

enum LocalServerChannel {
  stable,
  preview;

  static LocalServerChannel fromName(String? raw) =>
      raw == 'preview' ? LocalServerChannel.preview : LocalServerChannel.stable;
}

enum LocalServerPhase {
  disabled,
  downloadingRuntime,
  downloadingServer,
  extracting,
  starting,
  running,
  stopping,
  error,
}

enum LocalServerErrorKind {
  none,
  downloadFailed,
  verificationFailed,
  dataDirUnavailable,
  portUnavailable,
  startFailed,
  crashed,
}

@immutable
class LocalServerState {
  const LocalServerState({
    this.phase = LocalServerPhase.disabled,
    this.activePort,
    this.serverVersion,
    this.jreVersion,
    this.downloadReceived = 0,
    this.downloadTotal = 0,
    this.stagedUpdateVersion,
    this.errorKind = LocalServerErrorKind.none,
    this.errorDetail,
    this.reusedExistingInstance = false,
    this.lanUrls = const [],
  });

  final LocalServerPhase phase;
  final int? activePort;
  final String? serverVersion;
  final String? jreVersion;
  final int downloadReceived;
  final int downloadTotal;
  final String? stagedUpdateVersion;
  final LocalServerErrorKind errorKind;
  final String? errorDetail;
  final bool reusedExistingInstance;
  final List<String> lanUrls;

  String? get activeUrl =>
      activePort == null ? null : 'http://127.0.0.1:$activePort';

  bool get isRunning => phase == LocalServerPhase.running && activePort != null;

  bool get isBusy =>
      phase == LocalServerPhase.downloadingRuntime ||
      phase == LocalServerPhase.downloadingServer ||
      phase == LocalServerPhase.extracting ||
      phase == LocalServerPhase.starting ||
      phase == LocalServerPhase.stopping;

  bool get isDownloading =>
      phase == LocalServerPhase.downloadingRuntime ||
      phase == LocalServerPhase.downloadingServer ||
      phase == LocalServerPhase.extracting;

  double? get downloadProgress =>
      downloadTotal > 0 ? (downloadReceived / downloadTotal).clamp(0.0, 1.0) : null;

  LocalServerState copyWith({
    LocalServerPhase? phase,
    int? Function()? activePort,
    String? Function()? serverVersion,
    String? Function()? jreVersion,
    int? downloadReceived,
    int? downloadTotal,
    String? Function()? stagedUpdateVersion,
    LocalServerErrorKind? errorKind,
    String? Function()? errorDetail,
    bool? reusedExistingInstance,
    List<String>? lanUrls,
  }) => LocalServerState(
    phase: phase ?? this.phase,
    activePort: activePort != null ? activePort() : this.activePort,
    serverVersion: serverVersion != null ? serverVersion() : this.serverVersion,
    jreVersion: jreVersion != null ? jreVersion() : this.jreVersion,
    downloadReceived: downloadReceived ?? this.downloadReceived,
    downloadTotal: downloadTotal ?? this.downloadTotal,
    stagedUpdateVersion: stagedUpdateVersion != null
        ? stagedUpdateVersion()
        : this.stagedUpdateVersion,
    errorKind: errorKind ?? this.errorKind,
    errorDetail: errorDetail != null ? errorDetail() : this.errorDetail,
    reusedExistingInstance:
        reusedExistingInstance ?? this.reusedExistingInstance,
    lanUrls: lanUrls ?? this.lanUrls,
  );
}
