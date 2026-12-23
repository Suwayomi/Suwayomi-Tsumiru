// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../../utils/platform/is_flatpak.dart';
import '../../about/data/app_update.dart';
import '../../onboarding/data/server_resolver.dart';
import '../domain/local_server_state.dart';
import 'local_server_paths.dart';

const _nativeChannel = MethodChannel('tsumiru/local_server');
const _maxLogBytes = 1024 * 1024;
const _stopTimeout = Duration(seconds: 6);

class LocalServerPortUnavailableException implements Exception {
  const LocalServerPortUnavailableException(this.port, [this.detail]);

  final int port;
  final String? detail;

  @override
  String toString() =>
      detail == null ? 'Port $port is unavailable' : 'Port $port: $detail';
}

class RunningLocalServer {
  RunningLocalServer({
    required this.pid,
    required this.port,
    required this.dataDir,
    required this.reusedExisting,
    this.allowLan = false,
    this.channel = LocalServerChannel.stable,
    this.adoptedOrphan = false,
    this.managedNative = false,
    this.dartProcess,
    this.logSink,
    this.exitWatchTimer,
  });

  final int pid;
  final int port;
  final String dataDir;
  final bool reusedExisting;
  final bool allowLan;
  final LocalServerChannel channel;
  final bool adoptedOrphan;
  final bool managedNative;
  final Process? dartProcess;
  final IOSink? logSink;
  Timer? exitWatchTimer;
  bool stopping = false;
  bool exited = false;
}

Future<bool> isPortAvailable(int port, {bool allowLan = false}) async {
  if (port < kLocalServerMinPort || port > kLocalServerMaxPort) return false;
  final bindAddr = allowLan
      ? InternetAddress.anyIPv4
      : InternetAddress.loopbackIPv4;
  try {
    final socket = await ServerSocket.bind(bindAddr, port, shared: false);
    await socket.close();
    return true;
  } catch (_) {
    return false;
  }
}

Future<int> pickLoopbackPort({
  int preferred = kLocalServerDefaultPort,
  bool allowLan = false,
}) async {
  final bindAddr = allowLan
      ? InternetAddress.anyIPv4
      : InternetAddress.loopbackIPv4;
  try {
    final socket = await ServerSocket.bind(bindAddr, preferred, shared: false);
    await socket.close();
    return preferred;
  } catch (_) {}

  final fallback = await ServerSocket.bind(bindAddr, 0, shared: false);
  final port = fallback.port;
  await fallback.close();
  return port;
}

bool _isRfc1918(String ip) {
  if (ip.startsWith('192.168.') || ip.startsWith('10.')) return true;
  if (!ip.startsWith('172.')) return false;
  final parts = ip.split('.');
  if (parts.length < 2) return false;
  final second = int.tryParse(parts[1]) ?? -1;
  return second >= 16 && second <= 31;
}

bool _isVirtualOrBridgeInterface(String name) {
  final lower = name.toLowerCase();
  if (lower == 'lo' || RegExp(r'^lo\d+$').hasMatch(lower)) return true;
  const prefixes = [
    'docker',
    'br-',
    'veth',
    'virbr',
    'podman',
    'cni',
    'flannel',
    'lxc',
    'lxd',
    'wg',
    'tun',
    'tap',
    'utun',
    'awdl',
    'llw',
    'vethernet',
    'wsl',
    'vboxnet',
    'vmnet',
  ];
  return prefixes.any(lower.startsWith);
}

Future<String?> _linuxDefaultRouteInterface() async {
  if (!Platform.isLinux) return null;
  try {
    final lines = await File('/proc/net/route').readAsLines();
    String? bestIface;
    int? bestMetric;
    for (final line in lines.skip(1)) {
      final cols = line.trim().split(RegExp(r'\s+'));
      if (cols.length < 8) continue;
      if (cols[1] != '00000000' || cols[7] != '00000000') continue;
      final flags = int.tryParse(cols[3], radix: 16) ?? 0;
      if ((flags & 0x1) == 0) continue;
      final metric = int.tryParse(cols[6]) ?? 999999;
      if (bestMetric == null || metric < bestMetric) {
        bestMetric = metric;
        bestIface = cols[0];
      }
    }
    return bestIface;
  } catch (_) {}
  return null;
}

Future<List<String>> detectLocalLanIpv4Addresses() async {
  try {
    final defaultIface = await _linuxDefaultRouteInterface();
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    final entries = <({String ip, int rank})>[];
    final seen = <String>{};
    for (final iface in interfaces) {
      if (_isVirtualOrBridgeInterface(iface.name)) continue;
      for (final addr in iface.addresses) {
        final ip = addr.address;
        if (ip.startsWith('169.254.') || ip.startsWith('0.')) continue;
        if (!seen.add(ip)) continue;
        final isDefault = defaultIface != null && iface.name == defaultIface;
        final rank = isDefault
            ? 0
            : _isRfc1918(ip)
            ? 1
            : 2;
        entries.add((ip: ip, rank: rank));
      }
    }
    entries.sort((a, b) {
      if (a.rank != b.rank) return a.rank.compareTo(b.rank);
      return a.ip.compareTo(b.ip);
    });
    return [for (final e in entries) e.ip];
  } catch (_) {
    return const [];
  }
}

List<String> buildSuwayomiJvmArgs({
  required String jarPath,
  required String dataDir,
  required int port,
  required bool isMacOS,
  required bool isFlatpak,
  bool allowLan = false,
}) => [
  '-Dsuwayomi.tachidesk.config.server.rootDir=$dataDir',
  '-Dsuwayomi.tachidesk.config.server.ip=${allowLan ? '0.0.0.0' : '127.0.0.1'}',
  '-Dsuwayomi.tachidesk.config.server.port=$port',
  '-Dsuwayomi.tachidesk.config.server.initialOpenInBrowserEnabled=false',
  '-Dsuwayomi.tachidesk.config.server.systemTrayEnabled=false',
  '-Dsuwayomi.tachidesk.config.server.webUIEnabled=false',
  if (isFlatpak) '-Dsuwayomi.tachidesk.config.server.kcefEnabled=false',
  if (isMacOS) '-Dapple.awt.UIElement=true',
  '-jar',
  jarPath,
];

Future<({String name, String? version})?> probeAboutServer(
  int port, {
  http.Client? client,
}) async {
  final httpClient = client ?? http.Client();
  try {
    final probe = await probeServer(
      'http://127.0.0.1:$port',
      client: httpClient,
      timeout: const Duration(seconds: 2),
      redirectBudget: 0,
    );
    if (probe.confirmed) {
      return (
        name: probe.serverName ?? 'Suwayomi-Server',
        version: probe.serverVersion,
      );
    }
    if (probe.basicGated) {
      return (name: 'Suwayomi-Server', version: null);
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    if (client == null) httpClient.close();
  }
}

Future<bool> _isPidAlive(int targetPid, {bool managedNative = false}) async {
  if (targetPid <= 0) return false;
  if (managedNative || Platform.isWindows) {
    try {
      final alive = await _nativeChannel.invokeMethod<bool>('isAlive', {
        'pid': targetPid,
      });
      if (alive != null) return alive;
    } on MissingPluginException catch (_) {
    } on PlatformException catch (_) {}
  }
  if (Platform.isLinux) {
    try {
      final stat = await File('/proc/$targetPid/stat').readAsString();
      final rparen = stat.lastIndexOf(')');
      if (rparen != -1 && rparen + 2 < stat.length) {
        return stat[rparen + 2] != 'Z';
      }
      return true;
    } catch (_) {
      return false;
    }
  }
  if (Platform.isMacOS) {
    final res = await Process.run('kill', ['-0', '$targetPid']);
    return res.exitCode == 0;
  }
  return false;
}

Future<bool> _isSuwayomiProcess(int targetPid, LocalServerPaths paths) async {
  if (targetPid <= 0) return false;
  if (Platform.isLinux) {
    try {
      final raw = await File('/proc/$targetPid/cmdline').readAsString();
      return raw.contains(paths.serverJarPath) ||
          raw.contains(paths.javaExecutablePath);
    } catch (_) {
      return false;
    }
  }
  if (Platform.isMacOS) {
    try {
      final res = await Process.run('ps', ['-p', '$targetPid', '-o', 'args=']);
      if (res.exitCode != 0) return false;
      final cmd = res.stdout as String;
      return cmd.contains(paths.serverJarPath) ||
          cmd.contains(paths.javaExecutablePath);
    } catch (_) {
      return false;
    }
  }
  if (Platform.isWindows) {
    // Windows native stop verifies QueryFullProcessImageNameW against javaExecutablePath.
    return _isPidAlive(targetPid);
  }
  return false;
}

Future<bool> _isTsumiruOwnerProcess(int ownerPid) async {
  if (ownerPid <= 0 || ownerPid == pid) return false;
  if (!await _isPidAlive(ownerPid)) return false;
  if (Platform.isLinux) {
    try {
      final cmd = (await File('/proc/$ownerPid/cmdline').readAsString())
          .toLowerCase();
      return cmd.contains('tsumiru');
    } catch (_) {
      return false;
    }
  }
  if (Platform.isMacOS) {
    try {
      final res = await Process.run('ps', ['-p', '$ownerPid', '-o', 'comm=']);
      return res.exitCode == 0 &&
          (res.stdout as String).toLowerCase().contains('tsumiru');
    } catch (_) {
      return false;
    }
  }
  return true;
}

void _attachExitWatch(
  RunningLocalServer active,
  LocalServerPaths paths,
  void Function(int exitCode)? onUnexpectedExit,
) {
  if (onUnexpectedExit == null) return;
  active.exitWatchTimer = Timer.periodic(
    const Duration(seconds: 3),
    (timer) async {
      if (active.stopping || active.exited) {
        timer.cancel();
        return;
      }
      if (!await _isPidAlive(active.pid, managedNative: active.managedNative)) {
        timer.cancel();
        active.exited = true;
        if (Platform.isMacOS) {
          try {
            await _nativeChannel.invokeMethod<void>('clearPid', {
              'pid': active.pid,
            });
          } catch (_) {}
        }
        await _clearPidFile(paths, active.pid);
        onUnexpectedExit(-1);
      }
    },
  );
}

Future<void> _terminateExternalPid(int targetPid, LocalServerPaths paths) async {
  if (!await _isSuwayomiProcess(targetPid, paths)) {
    await _clearPidFile(paths, targetPid);
    return;
  }
  if (Platform.isWindows) {
    try {
      await _nativeChannel
          .invokeMethod<void>('stop', {
            'pid': targetPid,
            'timeoutMs': _stopTimeout.inMilliseconds,
            'expectedExecutable': paths.javaExecutablePath,
          })
          .timeout(_stopTimeout + const Duration(seconds: 2));
    } catch (_) {}
  } else {
    Process.killPid(targetPid, ProcessSignal.sigterm);
    final deadline = DateTime.now().add(_stopTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if (!await _isPidAlive(targetPid)) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (await _isPidAlive(targetPid) &&
        await _isSuwayomiProcess(targetPid, paths)) {
      Process.killPid(targetPid, ProcessSignal.sigkill);
    }
  }
  if (Platform.isMacOS) {
    try {
      await _nativeChannel.invokeMethod<void>('clearPid', {
        'pid': targetPid,
      });
    } catch (_) {}
  }
  await _clearPidFile(paths, targetPid);
}

Future<RunningLocalServer?> detectReusableLocalServer(
  LocalServerPaths paths, {
  required String expectedDataDir,
  bool expectedAllowLan = false,
  LocalServerChannel expectedChannel = LocalServerChannel.stable,
  int? expectedPort,
  void Function(int exitCode)? onUnexpectedExit,
}) async {
  final pidFile = File(paths.pidPath);
  if (!await pidFile.exists()) return null;
  try {
    final raw = json.decode(await pidFile.readAsString());
    if (raw is! Map<String, dynamic>) {
      await pidFile.delete();
      return null;
    }
    final existingPid = raw['pid'];
    final existingPort = raw['port'];
    final existingDataDir = raw['dataDir'];
    final existingAllowLan = raw['allowLan'] as bool? ?? false;
    final existingChannel = LocalServerChannel.fromName(
      raw['channel'] as String?,
    );
    final ownerPid = raw['ownerPid'];
    if (existingPid is! int || existingPort is! int || existingDataDir is! String) {
      await pidFile.delete();
      return null;
    }
    if (!await _isSuwayomiProcess(existingPid, paths)) {
      await pidFile.delete();
      return null;
    }
    final ownerAlive =
        ownerPid is int && await _isTsumiruOwnerProcess(ownerPid);
    final configMatches =
        p.normalize(existingDataDir) == p.normalize(expectedDataDir) &&
        existingAllowLan == expectedAllowLan &&
        existingChannel == expectedChannel &&
        (expectedPort == null || existingPort == expectedPort);
    if (!configMatches) {
      if (!ownerAlive) {
        await _terminateExternalPid(existingPid, paths);
      }
      return null;
    }
    final about = await probeAboutServer(existingPort);
    if (about == null) {
      if (!ownerAlive) {
        await _terminateExternalPid(existingPid, paths);
      }
      return null;
    }
    final server = RunningLocalServer(
      pid: existingPid,
      port: existingPort,
      dataDir: existingDataDir,
      reusedExisting: ownerAlive,
      allowLan: existingAllowLan,
      channel: existingChannel,
      adoptedOrphan: !ownerAlive,
    );
    if (!ownerAlive) {
      await _writePidFile(paths, server);
      if (Platform.isMacOS) {
        try {
          await _nativeChannel.invokeMethod<void>('registerPid', {
            'pid': existingPid,
          });
        } catch (_) {}
      }
    }
    _attachExitWatch(server, paths, onUnexpectedExit);
    return server;
  } catch (_) {
    try {
      await pidFile.delete();
    } catch (_) {}
    return null;
  }
}

Future<void> _rotateLogIfNeeded(String logPath) async {
  final file = File(logPath);
  await file.parent.create(recursive: true);
  if (!await file.exists()) return;
  try {
    if (await file.length() > _maxLogBytes) {
      final rotated = File('$logPath.1');
      if (await rotated.exists()) await rotated.delete();
      await file.rename(rotated.path);
    }
  } catch (_) {}
}

Map<String, String> _spawnEnvironment() {
  if (Platform.isLinux && !isFlatpak && Platform.environment.containsKey('APPDIR')) {
    return linuxAppImageRelaunchEnvironment(Platform.environment);
  }
  return Map<String, String>.from(Platform.environment);
}

Future<({RunningLocalServer server, String? version})> spawnAndAwaitLocalServer({
  required LocalServerPaths paths,
  required String dataDir,
  required bool Function() isCancelled,
  int? fixedPort,
  bool allowLan = false,
  LocalServerChannel channel = LocalServerChannel.stable,
  void Function(int exitCode)? onUnexpectedExit,
}) async {
  await _rotateLogIfNeeded(paths.logPath);
  final int port;
  if (fixedPort != null) {
    if (!await isPortAvailable(fixedPort, allowLan: allowLan)) {
      throw LocalServerPortUnavailableException(fixedPort);
    }
    port = fixedPort;
  } else {
    port = await pickLoopbackPort(allowLan: allowLan);
  }
  final args = buildSuwayomiJvmArgs(
    jarPath: paths.serverJarPath,
    dataDir: dataDir,
    port: port,
    isMacOS: Platform.isMacOS,
    isFlatpak: isFlatpak,
    allowLan: allowLan,
  );
  final env = _spawnEnvironment();

  RunningLocalServer? running;
  if (Platform.isLinux || Platform.isWindows) {
    try {
      final nativePid = await _nativeChannel.invokeMethod<int>('start', {
        'executable': paths.javaExecutablePath,
        'arguments': args,
        'workingDirectory': dataDir,
        'environment': env,
        'logPath': paths.logPath,
      });
      if (nativePid != null && nativePid > 0) {
        running = RunningLocalServer(
          pid: nativePid,
          port: port,
          dataDir: dataDir,
          reusedExisting: false,
          allowLan: allowLan,
          channel: channel,
          managedNative: true,
        );
      }
    } on MissingPluginException catch (_) {
    } on PlatformException catch (_) {}
  }

  if (running == null) {
    final logSink = File(paths.logPath).openWrite(mode: FileMode.append);
    final process = await Process.start(
      paths.javaExecutablePath,
      args,
      workingDirectory: dataDir,
      environment: env,
      includeParentEnvironment: false,
    );
    running = RunningLocalServer(
      pid: process.pid,
      port: port,
      dataDir: dataDir,
      reusedExisting: false,
      allowLan: allowLan,
      channel: channel,
      dartProcess: process,
      logSink: logSink,
    );
    process.stdout.listen(logSink.add, onError: (_) {});
    process.stderr.listen(logSink.add, onError: (_) {});
    if (Platform.isMacOS) {
      try {
        await _nativeChannel.invokeMethod<void>('registerPid', {
          'pid': process.pid,
        });
      } on MissingPluginException catch (_) {
      } on PlatformException catch (_) {}
    }
    final active = running;
    unawaited(
      process.exitCode.then((code) async {
        active.exited = true;
        if (Platform.isMacOS) {
          try {
            await _nativeChannel.invokeMethod<void>('clearPid', {
              'pid': process.pid,
            });
          } catch (_) {}
        }
        try {
          await logSink.flush();
          await logSink.close();
        } catch (_) {}
        if (!active.stopping) {
          onUnexpectedExit?.call(code);
        }
      }),
    );
  }

  await _writePidFile(paths, running);

  final active = running;
  final client = http.Client();
  try {
    while (true) {
      if (isCancelled()) {
        await stopRunningLocalServer(active, paths);
        throw StateError('Cancelled');
      }
      if (active.exited ||
          (active.managedNative && !await _isPidAlive(active.pid, managedNative: true))) {
        active.exited = true;
        await _clearPidFile(paths, active.pid);
        throw StateError('Suwayomi-Server exited before becoming ready');
      }
      final about = await probeAboutServer(port, client: client);
      if (about != null) {
        if (active.managedNative) {
          _attachExitWatch(active, paths, onUnexpectedExit);
        }
        return (server: active, version: about.version);
      }
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  } finally {
    client.close();
  }
}

Future<void> stopRunningLocalServer(
  RunningLocalServer server,
  LocalServerPaths paths, {
  bool forceStopReused = false,
}) async {
  server.stopping = true;
  server.exitWatchTimer?.cancel();
  server.exitWatchTimer = null;

  if (server.reusedExisting || server.adoptedOrphan) {
    if (server.reusedExisting && !forceStopReused) return;
    final shouldKill =
        await _pidFileMatches(paths, server.pid) &&
        (server.adoptedOrphan || await probeAboutServer(server.port) != null);
    if (shouldKill) {
      await _terminateExternalPid(server.pid, paths);
    }
    server.exited = true;
    return;
  }

  if (!server.exited) {
    if (server.managedNative) {
      try {
        await _nativeChannel
            .invokeMethod<void>('stop', {
              'pid': server.pid,
              'timeoutMs': _stopTimeout.inMilliseconds,
            })
            .timeout(_stopTimeout + const Duration(seconds: 2));
      } catch (_) {}
    } else if (server.dartProcess != null) {
      final proc = server.dartProcess!;
      proc.kill(ProcessSignal.sigterm);
      try {
        await proc.exitCode.timeout(_stopTimeout);
      } catch (_) {
        proc.kill(ProcessSignal.sigkill);
        try {
          await proc.exitCode.timeout(const Duration(seconds: 2));
        } catch (_) {}
      }
      if (Platform.isMacOS) {
        try {
          await _nativeChannel.invokeMethod<void>('clearPid', {
            'pid': server.pid,
          });
        } catch (_) {}
      }
    }
    server.exited = true;
  }

  try {
    await server.logSink?.flush();
    await server.logSink?.close();
  } catch (_) {}
  await _clearPidFile(paths, server.pid);
}

Future<void> _writePidFile(
  LocalServerPaths paths,
  RunningLocalServer server,
) async {
  try {
    final file = File(paths.pidPath);
    await file.parent.create(recursive: true);
    await file.writeAsString(
      json.encode({
        'pid': server.pid,
        'ownerPid': pid,
        'port': server.port,
        'dataDir': server.dataDir,
        'allowLan': server.allowLan,
        'channel': server.channel.name,
        'startedAt': DateTime.now().toUtc().toIso8601String(),
      }),
      flush: true,
    );
  } catch (_) {}
}

Future<bool> _pidFileMatches(LocalServerPaths paths, int expectedPid) async {
  try {
    final file = File(paths.pidPath);
    if (!await file.exists()) return false;
    final raw = json.decode(await file.readAsString());
    return raw is Map<String, dynamic> && raw['pid'] == expectedPid;
  } catch (_) {
    return false;
  }
}

Future<void> _clearPidFile(LocalServerPaths paths, int ownedPid) async {
  try {
    final file = File(paths.pidPath);
    if (!await file.exists()) return;
    final raw = json.decode(await file.readAsString());
    if (raw is Map<String, dynamic> && raw['pid'] == ownedPid) {
      await file.delete();
    }
  } catch (_) {}
}
