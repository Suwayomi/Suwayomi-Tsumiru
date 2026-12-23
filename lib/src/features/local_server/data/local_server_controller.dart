// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../constants/db_keys.dart';
import '../../../global_providers/global_providers.dart';
import '../../../utils/platform/platform_runtime.dart';
import '../../auth/data/credential_snapshot.dart';
import '../../auth/data/secure_credentials_provider.dart';
import '../domain/local_server_state.dart';
import 'local_server_downloader.dart';
import 'local_server_paths.dart';
import 'local_server_process.dart';

typedef SessionBoundaryRunner =
    Future<void> Function(Future<void> Function() action);

enum LocalServerUpdateStatus { upToDate, staged, failed }

enum LocalServerPortError { outOfRange, unavailable }

enum LocalServerChannelSwitchResult { switched, cancelled, failed }

typedef LocalServerUpdateCheckResult = ({
  LocalServerUpdateStatus status,
  String? version,
});

const _progressThrottle = Duration(milliseconds: 100);

class LocalServerController extends ChangeNotifier {
  LocalServerController({
    required SharedPreferences prefs,
    FlutterSecureStorage? secureStorage,
    LocalServerDownloader? downloader,
    Future<LocalServerPaths> Function()? pathsResolver,
  }) : _prefs = prefs,
       _secureStorage = secureStorage ?? kSecureStorage,
       _downloader = downloader ?? LocalServerDownloader(),
       _pathsResolver = pathsResolver ?? resolveLocalServerPaths {
    enabledNotifier = ValueNotifier<bool>(enabled);
  }

  final SharedPreferences _prefs;
  final FlutterSecureStorage _secureStorage;
  final LocalServerDownloader _downloader;
  final Future<LocalServerPaths> Function() _pathsResolver;

  late final ValueNotifier<bool> enabledNotifier;
  SessionBoundaryRunner? _sessionBoundary;

  LocalServerState _state = const LocalServerState();
  LocalServerState get state => _state;

  RunningLocalServer? _running;
  LocalServerPaths? _paths;
  Future<bool>? _inFlightStart;
  Future<void>? _inFlightStop;
  bool _inFlightStopForceReused = false;
  Future<void>? _inFlightChannelSwitch;
  LocalServerCancelToken? _activeCancelToken;
  DateTime _lastProgressEmit = DateTime.fromMillisecondsSinceEpoch(0);
  int _generation = 0;
  bool _disposed = false;

  void setSessionBoundary(SessionBoundaryRunner? runner) {
    _sessionBoundary = runner;
  }

  Future<void> _runInSessionBoundary(Future<void> Function() action) async {
    final runner = _sessionBoundary;
    if (runner == null) {
      await action();
      return;
    }
    var ran = false;
    Future<void> runOnce() async {
      if (ran) return;
      ran = true;
      await action();
    }
    try {
      await runner(runOnce);
    } catch (_) {
      if (!ran) await runOnce();
    }
  }

  bool get enabled =>
      isDesktopPlatform &&
      (_prefs.getBool(DBKeys.localServerEnabled.name) ?? false);

  String? get customDataDir {
    final raw = _prefs.getString(DBKeys.localServerDataDir.name);
    return (raw == null || raw.trim().isEmpty) ? null : raw.trim();
  }

  String? get customDataDirDisplay =>
      _prefs.getString(DBKeys.localServerDataDirDisplay.name);

  int? get customPort {
    final raw = _prefs.getInt(DBKeys.localServerPort.name);
    if (raw == null || raw < kLocalServerMinPort || raw > kLocalServerMaxPort) {
      return null;
    }
    return raw;
  }

  bool get allowLan => _prefs.getBool(DBKeys.localServerAllowLan.name) ?? false;

  LocalServerChannel get channel =>
      LocalServerChannel.fromName(_prefs.getString(DBKeys.localServerChannel.name));

  Future<LocalServerPaths> paths() async => _paths ??= await _pathsResolver();

  Future<String> resolvedDataDir() async {
    final custom = customDataDir;
    if (custom != null) return custom;
    return (await paths()).defaultDataDir;
  }

  void _emit(LocalServerState next) {
    if (_disposed) return;
    _state = next;
    notifyListeners();
  }

  void _emitProgress(LocalServerPhase phase, int received, int total) {
    final now = DateTime.now();
    final done = total > 0 && received >= total;
    if (!done &&
        _state.phase == phase &&
        now.difference(_lastProgressEmit) < _progressThrottle) {
      return;
    }
    _lastProgressEmit = now;
    _emit(
      _state.copyWith(
        phase: phase,
        downloadReceived: received,
        downloadTotal: total,
      ),
    );
  }

  Future<void> setEnabled(bool value, {bool startNow = true}) async {
    if (!isDesktopPlatform) return;
    if (!value) {
      await _prefs.setBool(DBKeys.localServerEnabled.name, false);
      await stop(forceStopReused: true);
      final pendingSwitch = _inFlightChannelSwitch;
      if (pendingSwitch != null) {
        try {
          await pendingSwitch;
        } catch (_) {}
      }
      await _runInSessionBoundary(() async {
        enabledNotifier.value = false;
        _emit(const LocalServerState(phase: LocalServerPhase.disabled));
      });
      return;
    }
    final pendingSwitch = _inFlightChannelSwitch;
    if (pendingSwitch != null) {
      try {
        await pendingSwitch;
      } catch (_) {}
    }
    await _runInSessionBoundary(() async {
      await _prefs.setBool(DBKeys.localServerEnabled.name, true);
      enabledNotifier.value = true;
      notifyListeners();
    });
    if (startNow) {
      await start();
    }
  }

  Future<void> _resetLocalAuthState() async {
    try {
      await clearLocalServerAuthState(_prefs, _secureStorage);
    } catch (_) {
      await _prefs.setBool(
        DBKeys.localServerAuthCredentialsInvalidated.name,
        true,
      );
    }
  }

  Future<void> setCustomDataDir(
    String? path, {
    String? displayName,
    bool restartIfEnabled = true,
  }) async {
    if (!isDesktopPlatform) return;
    final trimmed = path?.trim();
    final nextDir = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    final changed = nextDir != customDataDir;
    if (enabled && restartIfEnabled) {
      await stop(forceStopReused: true);
    }
    await _runInSessionBoundary(() async {
      if (nextDir == null) {
        await _prefs.remove(DBKeys.localServerDataDir.name);
        await _prefs.remove(DBKeys.localServerDataDirDisplay.name);
      } else {
        await _prefs.setString(DBKeys.localServerDataDir.name, nextDir);
        if (displayName != null && displayName.trim().isNotEmpty) {
          await _prefs.setString(
            DBKeys.localServerDataDirDisplay.name,
            displayName.trim(),
          );
        } else {
          await _prefs.remove(DBKeys.localServerDataDirDisplay.name);
        }
      }
      if (changed) {
        await _resetLocalAuthState();
      }
      notifyListeners();
    });
    if (enabled && restartIfEnabled) {
      await start();
    }
  }

  /// Validates and probes [port] before persisting so an invalid or busy port
  /// never interrupts a running local server. Pass null to restore default port.
  Future<LocalServerPortError?> setCustomPort(
    int? port, {
    VoidCallback? onBeforeRestart,
  }) async {
    if (!isDesktopPlatform) return null;
    if (port != null) {
      if (port < kLocalServerMinPort || port > kLocalServerMaxPort) {
        return LocalServerPortError.outOfRange;
      }
      final alreadyHeldByUs = _running != null && _running!.port == port;
      if (!alreadyHeldByUs && !await isPortAvailable(port, allowLan: allowLan)) {
        return LocalServerPortError.unavailable;
      }
    }
    final prevPort = customPort;
    final hadRunning = _running != null;
    if (port == prevPort && hadRunning) return null;
    final targetPort = port ?? kLocalServerDefaultPort;
    final needsRestart =
        enabled && (_running == null || _running!.port != targetPort);
    if (port == null) {
      await _prefs.remove(DBKeys.localServerPort.name);
    } else {
      await _prefs.setInt(DBKeys.localServerPort.name, port);
    }
    notifyListeners();
    if (needsRestart) {
      onBeforeRestart?.call();
      unawaited(() async {
        final ok = await restart();
        if (!ok &&
            _state.errorKind == LocalServerErrorKind.portUnavailable &&
            hadRunning &&
            enabled &&
            customPort == port &&
            port != prevPort &&
            !_disposed) {
          if (prevPort == null) {
            await _prefs.remove(DBKeys.localServerPort.name);
          } else {
            await _prefs.setInt(DBKeys.localServerPort.name, prevPort);
          }
          notifyListeners();
          await start();
        }
      }());
    }
    return null;
  }

  Future<void> setAllowLan(bool value) async {
    if (!isDesktopPlatform || value == allowLan) return;
    final prev = allowLan;
    final hadRunning = _running != null;
    await _prefs.setBool(DBKeys.localServerAllowLan.name, value);
    notifyListeners();
    if (enabled) {
      final ok = await restart();
      if (!ok &&
          _state.errorKind == LocalServerErrorKind.portUnavailable &&
          hadRunning &&
          !_disposed) {
        await _prefs.setBool(DBKeys.localServerAllowLan.name, prev);
        notifyListeners();
        await start();
      }
    }
  }

  /// Downloads and verifies the target channel while the current server keeps
  /// running, then stops, backs up, swaps, and persists the new channel.
  Future<LocalServerChannelSwitchResult> setChannel(
    LocalServerChannel next, {
    VoidCallback? onBeforeRestart,
  }) async {
    if (!isDesktopPlatform || next == channel) {
      return LocalServerChannelSwitchResult.switched;
    }
    if (!enabled || _running == null) {
      await _prefs.setString(DBKeys.localServerChannel.name, next.name);
      notifyListeners();
      if (enabled) {
        return (await start())
            ? LocalServerChannelSwitchResult.switched
            : LocalServerChannelSwitchResult.failed;
      }
      return LocalServerChannelSwitchResult.switched;
    }

    final completer = Completer<void>();
    _inFlightChannelSwitch = completer.future;
    void finishSwitch() {
      if (!completer.isCompleted) completer.complete();
      if (identical(_inFlightChannelSwitch, completer.future)) {
        _inFlightChannelSwitch = null;
      }
    }
    final previousState = _state;
    final previousRunning = _running;
    final cancelToken = LocalServerCancelToken();
    _activeCancelToken = cancelToken;
    try {
      await _downloader.cancelAndWaitUpdateCheck();
      if (cancelToken.isCancelled || _disposed || !enabled) {
        return LocalServerChannelSwitchResult.cancelled;
      }
      final serverPaths = await paths();
      final dataDir = await resolvedDataDir();
      _emit(
        _state.copyWith(
          phase: LocalServerPhase.downloadingServer,
          downloadReceived: 0,
          downloadTotal: 0,
          stagedUpdateVersion: () => null,
          errorKind: LocalServerErrorKind.none,
          errorDetail: () => null,
        ),
      );
      final downloaded = await _downloader.downloadChannelJarToStaging(
        paths: serverPaths,
        channel: next,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          if (cancelToken.isCancelled || _disposed) return;
          _emitProgress(LocalServerPhase.downloadingServer, received, total);
        },
      );
      if (cancelToken.isCancelled || _disposed || !enabled) {
        try {
          if (await downloaded.stagedFile.exists()) {
            await downloaded.stagedFile.delete();
          }
        } catch (_) {}
        if (!_disposed && enabled && identical(_running, previousRunning)) {
          _emit(previousState);
        }
        return LocalServerChannelSwitchResult.cancelled;
      }

      onBeforeRestart?.call();
      if (identical(_activeCancelToken, cancelToken)) {
        _activeCancelToken = null;
      }
      await stop(forceStopReused: true, forRestart: true);
      if (cancelToken.isCancelled || _disposed || !enabled) {
        try {
          if (await downloaded.stagedFile.exists()) {
            await downloaded.stagedFile.delete();
          }
        } catch (_) {}
        return LocalServerChannelSwitchResult.cancelled;
      }
      try {
        await _downloader.installStagedChannelJar(
          paths: serverPaths,
          stagedFile: downloaded.stagedFile,
          channel: next,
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
        finishSwitch();
        if (enabled && !_disposed) await start();
        return LocalServerChannelSwitchResult.failed;
      }
      await _prefs.setString(DBKeys.localServerChannel.name, next.name);
      notifyListeners();
      finishSwitch();
      final ok = await start();
      return ok
          ? LocalServerChannelSwitchResult.switched
          : LocalServerChannelSwitchResult.failed;
    } catch (_) {
      final wasCancelled = cancelToken.isCancelled || !enabled || _disposed;
      if (!_disposed && enabled && identical(_running, previousRunning)) {
        _emit(previousState);
      }
      return wasCancelled
          ? LocalServerChannelSwitchResult.cancelled
          : LocalServerChannelSwitchResult.failed;
    } finally {
      if (identical(_activeCancelToken, cancelToken)) {
        _activeCancelToken = null;
      }
      finishSwitch();
    }
  }

  Future<bool> start({Future<void> Function()? beforeSessionReady}) async {
    if (!isDesktopPlatform || !enabled) {
      _emit(const LocalServerState(phase: LocalServerPhase.disabled));
      return false;
    }
    final pendingSwitch = _inFlightChannelSwitch;
    if (pendingSwitch != null) {
      try {
        await pendingSwitch;
      } catch (_) {}
    }
    final pendingStop = _inFlightStop;
    if (pendingStop != null) {
      try {
        await pendingStop;
      } catch (_) {}
    }
    if (!enabled || _disposed) return false;
    if (_state.isRunning && _running != null) {
      if (beforeSessionReady != null) await beforeSessionReady();
      return true;
    }
    final active = _inFlightStart;
    if (active != null) {
      if (_state.isBusy) {
        final ok = await active;
        if (ok && beforeSessionReady != null) await beforeSessionReady();
        return ok;
      }
      // Wait for a cancelled start (e.g. archive extraction) to finish before writing staging dirs.
      try {
        await active;
      } catch (_) {}
      if (!enabled || _disposed) return false;
      if (_state.isRunning && _running != null) {
        if (beforeSessionReady != null) await beforeSessionReady();
        return true;
      }
    }
    final run = _startInternal(beforeSessionReady: beforeSessionReady);
    _inFlightStart = run;
    return run.whenComplete(() {
      if (identical(_inFlightStart, run)) _inFlightStart = null;
    });
  }

  Future<bool> _startInternal({
    Future<void> Function()? beforeSessionReady,
  }) async {
    final gen = ++_generation;
    final cancelToken = LocalServerCancelToken();
    _activeCancelToken = cancelToken;
    bool cancelled() =>
        _disposed || cancelToken.isCancelled || gen != _generation || !enabled;

    void handleUnexpectedExit(int code) {
      if (_disposed || gen != _generation || !enabled) return;
      _running = null;
      _emit(
        _state.copyWith(
          phase: LocalServerPhase.error,
          activePort: () => null,
          errorKind: LocalServerErrorKind.crashed,
          errorDetail: () => 'exit $code',
        ),
      );
    }

    try {
      final serverPaths = await paths();
      final custom = customDataDir;
      final dataDir = custom ?? serverPaths.defaultDataDir;
      final activeChannel = channel;
      final lanEnabled = allowLan;
      final configuredPort = customPort;

      if (custom != null) {
        if (!await isDataDirAccessible(custom)) {
          _emit(
            _state.copyWith(
              phase: LocalServerPhase.error,
              errorKind: LocalServerErrorKind.dataDirUnavailable,
              errorDetail: () => custom,
            ),
          );
          return false;
        }
      } else {
        await ensureDirectoryExists(dataDir);
      }

      final reusable = await detectReusableLocalServer(
        serverPaths,
        expectedDataDir: dataDir,
        expectedAllowLan: lanEnabled,
        expectedChannel: activeChannel,
        expectedPort: configuredPort,
        onUnexpectedExit: handleUnexpectedExit,
      );
      if (cancelled()) return false;
      if (reusable != null) {
        _running = reusable;
        final jreVer = await _downloader.readInstalledJreVersion(serverPaths);
        final srvVer = await _downloader.readInstalledServerVersion(
          serverPaths,
          channel: activeChannel,
        );
        final staged = await _downloader.readStagedUpdateVersion(
          serverPaths,
          channel: activeChannel,
        );
        final lanUrls = lanEnabled
            ? [
                for (final ip in await detectLocalLanIpv4Addresses())
                  'http://$ip:${reusable.port}',
              ]
            : const <String>[];
        await _runInSessionBoundary(() async {
          if (beforeSessionReady != null) await beforeSessionReady();
          _emit(
            LocalServerState(
              phase: LocalServerPhase.running,
              activePort: reusable.port,
              serverVersion: srvVer,
              jreVersion: jreVer,
              stagedUpdateVersion: staged,
              reusedExistingInstance: reusable.reusedExisting,
              lanUrls: lanUrls,
            ),
          );
        });
        return true;
      }

      var jreVersion = await _downloader.readInstalledJreVersion(serverPaths);
      if (jreVersion == null) {
        _emit(
          _state.copyWith(
            phase: LocalServerPhase.downloadingRuntime,
            downloadReceived: 0,
            downloadTotal: 0,
            errorKind: LocalServerErrorKind.none,
            errorDetail: () => null,
          ),
        );
        jreVersion = await _downloader.ensureRuntime(
          paths: serverPaths,
          cancelToken: cancelToken,
          onProgress: (received, total) {
            if (cancelled()) return;
            _emitProgress(LocalServerPhase.downloadingRuntime, received, total);
          },
          onExtracting: () {
            if (cancelled()) return;
            _emit(
              _state.copyWith(
                phase: LocalServerPhase.extracting,
                downloadReceived: 0,
                downloadTotal: 0,
              ),
            );
          },
        );
      }
      if (cancelled()) return false;

      var serverVersion = await _downloader.readInstalledServerVersion(
        serverPaths,
        channel: activeChannel,
      );
      if (serverVersion == null) {
        _emit(
          _state.copyWith(
            phase: LocalServerPhase.downloadingServer,
            jreVersion: () => jreVersion,
            downloadReceived: 0,
            downloadTotal: 0,
            errorKind: LocalServerErrorKind.none,
            errorDetail: () => null,
          ),
        );
        serverVersion = await _downloader.ensureServerJar(
          paths: serverPaths,
          channel: activeChannel,
          dataDir: dataDir,
          cancelToken: cancelToken,
          onProgress: (received, total) {
            if (cancelled()) return;
            _emitProgress(LocalServerPhase.downloadingServer, received, total);
          },
        );
      }
      if (cancelled()) return false;

      String? remainingStaged;
      try {
        final appliedTag = await _downloader.applyStagedUpdateIfPresent(
          serverPaths,
          channel: activeChannel,
          dataDir: dataDir,
        );
        if (appliedTag != null) {
          serverVersion = appliedTag;
        }
      } catch (error) {
        debugPrint('Skipping staged local server update: $error');
        remainingStaged = await _downloader.readStagedUpdateVersion(
          serverPaths,
          channel: activeChannel,
        );
      }

      _emit(
        _state.copyWith(
          phase: LocalServerPhase.starting,
          jreVersion: () => jreVersion,
          serverVersion: () => serverVersion,
          stagedUpdateVersion: () => remainingStaged,
          downloadReceived: 0,
          downloadTotal: 0,
          errorKind: LocalServerErrorKind.none,
          errorDetail: () => null,
        ),
      );

      final spawned = await spawnAndAwaitLocalServer(
        paths: serverPaths,
        dataDir: dataDir,
        isCancelled: cancelled,
        fixedPort: configuredPort,
        allowLan: lanEnabled,
        channel: activeChannel,
        onUnexpectedExit: handleUnexpectedExit,
      );
      if (cancelled()) {
        await stopRunningLocalServer(spawned.server, serverPaths);
        return false;
      }

      final lanUrls = lanEnabled
          ? [
              for (final ip in await detectLocalLanIpv4Addresses())
                'http://$ip:${spawned.server.port}',
            ]
          : const <String>[];

      _running = spawned.server;
      await _runInSessionBoundary(() async {
        if (beforeSessionReady != null) await beforeSessionReady();
        _emit(
          LocalServerState(
            phase: LocalServerPhase.running,
            activePort: spawned.server.port,
            serverVersion: spawned.version ?? serverVersion,
            jreVersion: jreVersion,
            stagedUpdateVersion: remainingStaged,
            reusedExistingInstance: false,
            lanUrls: lanUrls,
          ),
        );
      });
      unawaited(checkForServerUpdate());
      return true;
    } catch (error) {
      if (cancelled()) return false;
      final kind = _classifyError(error);
      _emit(
        _state.copyWith(
          phase: LocalServerPhase.error,
          activePort: () => null,
          errorKind: kind,
          errorDetail: () => error.toString(),
        ),
      );
      return false;
    } finally {
      if (identical(_activeCancelToken, cancelToken)) {
        _activeCancelToken = null;
      }
    }
  }

  Future<void> stop({
    bool forceStopReused = false,
    bool forRestart = false,
  }) async {
    final existing = _inFlightStop;
    if (existing != null) {
      await existing;
      if (!forceStopReused || _inFlightStopForceReused || _running == null) {
        return;
      }
    }
    _inFlightStopForceReused = forceStopReused;
    final run = _stopInternal(
      forceStopReused: forceStopReused,
      forRestart: forRestart,
    );
    _inFlightStop = run;
    try {
      await run;
    } finally {
      if (identical(_inFlightStop, run)) {
        _inFlightStop = null;
        _inFlightStopForceReused = false;
      }
    }
  }

  Future<void> _stopInternal({
    required bool forceStopReused,
    required bool forRestart,
  }) async {
    _generation++;
    _activeCancelToken?.cancel();
    await _downloader.cancelAndWaitUpdateCheck();
    final pendingStart = _inFlightStart;
    if (pendingStart != null) {
      try {
        await pendingStart.timeout(const Duration(seconds: 6));
      } catch (_) {}
    }
    final running = _running;
    _running = null;
    if (running == null) {
      if (!forRestart && _state.phase != LocalServerPhase.disabled) {
        _emit(
          LocalServerState(
            phase: LocalServerPhase.disabled,
            serverVersion: _state.serverVersion,
            jreVersion: _state.jreVersion,
            stagedUpdateVersion: _state.stagedUpdateVersion,
          ),
        );
      }
      return;
    }
    _emit(_state.copyWith(phase: LocalServerPhase.stopping));
    try {
      await stopRunningLocalServer(
        running,
        await paths(),
        forceStopReused: forceStopReused,
      );
    } catch (_) {}
    if (!forRestart) {
      _emit(
        LocalServerState(
          phase: LocalServerPhase.disabled,
          serverVersion: _state.serverVersion,
          jreVersion: _state.jreVersion,
          stagedUpdateVersion: _state.stagedUpdateVersion,
        ),
      );
    }
  }

  Future<bool> restart() async {
    await stop(forceStopReused: true, forRestart: true);
    return start();
  }

  Future<LocalServerUpdateCheckResult> checkForServerUpdate({
    bool force = false,
  }) async {
    if (!isDesktopPlatform || !enabled) {
      return (status: LocalServerUpdateStatus.failed, version: null);
    }
    try {
      final staged = await _downloader.checkAndStageUpdate(
        paths: await paths(),
        channel: channel,
        force: force,
      );
      if (staged != null && !_disposed) {
        _emit(_state.copyWith(stagedUpdateVersion: () => staged));
      }
      return staged != null
          ? (status: LocalServerUpdateStatus.staged, version: staged)
          : (status: LocalServerUpdateStatus.upToDate, version: null);
    } catch (_) {
      return (status: LocalServerUpdateStatus.failed, version: null);
    }
  }

  Future<void> removeFiles({required bool includeDefaultData}) async {
    await setEnabled(false);
    final serverPaths = await paths();
    await deleteLocalServerFiles(
      serverPaths,
      includeDefaultData: includeDefaultData,
    );
    if (includeDefaultData && customDataDir == null) {
      await _resetLocalAuthState();
    }
    _emit(const LocalServerState(phase: LocalServerPhase.disabled));
  }

  LocalServerErrorKind _classifyError(Object error) {
    if (error is LocalServerPortUnavailableException) {
      return LocalServerErrorKind.portUnavailable;
    }
    final msg = error.toString().toLowerCase();
    if (msg.contains('digest') ||
        msg.contains('checksum') ||
        msg.contains('size mismatch')) {
      return LocalServerErrorKind.verificationFailed;
    }
    if (_state.phase == LocalServerPhase.downloadingRuntime ||
        _state.phase == LocalServerPhase.downloadingServer ||
        _state.phase == LocalServerPhase.extracting) {
      return LocalServerErrorKind.downloadFailed;
    }
    return LocalServerErrorKind.startFailed;
  }

  @override
  void dispose() {
    _disposed = true;
    enabledNotifier.dispose();
    super.dispose();
  }
}

final localServerControllerProvider = Provider<LocalServerController>((ref) {
  final controller = LocalServerController(
    prefs: ref.watch(sharedPreferencesProvider),
    secureStorage: ref.read(secureStorageProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

final localServerStateProvider = Provider<LocalServerState>((ref) {
  final controller = ref.watch(localServerControllerProvider);
  void listener() => ref.invalidateSelf();
  controller.addListener(listener);
  ref.onDispose(() => controller.removeListener(listener));
  return controller.state;
});

final localServerEnabledProvider = Provider<bool>((ref) {
  final controller = ref.watch(localServerControllerProvider);
  void listener() => ref.invalidateSelf();
  controller.enabledNotifier.addListener(listener);
  ref.onDispose(() => controller.enabledNotifier.removeListener(listener));
  return controller.enabledNotifier.value;
});

final localServerActiveUrlProvider = Provider<String?>((ref) {
  if (!ref.watch(localServerEnabledProvider)) return null;
  final controller = ref.watch(localServerControllerProvider);
  final state = ref.watch(localServerStateProvider);
  return state.activeUrl ??
      'http://127.0.0.1:${controller.customPort ?? kLocalServerDefaultPort}';
});
