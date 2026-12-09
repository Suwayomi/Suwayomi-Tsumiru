// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:network_info_plus/network_info_plus.dart';

import 'server_resolver.dart';


// 4567 is Suwayomi's default; 4568-4570 cover alternate local ports.
const List<int> kSuwayomiScanPorts = [4567, 4568, 4569, 4570];

class DiscoveredServer {
  const DiscoveredServer({required this.url, this.name, this.version});

  /// Discovered URLs use `http://<ip>:<port>`.
  final String url;

  final String? name;

  final String? version;

  String get host => Uri.parse(url).host;

  int get port => Uri.parse(url).port;

  String get address => '$host:$port';
}

/// Confirms Suwayomi via aboutServer; returns null for other services.
typedef ServerConfirmer = Future<DiscoveredServer?> Function(String url);

/// Returns /24 hosts .1 through .254 plus [ip], in order without duplicates.
List<String> subnetHosts(String ip) {
  final dot = ip.lastIndexOf('.');
  if (dot < 0) return [ip];
  final subnet = ip.substring(0, dot);
  return <String>{ip, for (var i = 1; i < 255; i++) '$subnet.$i'}.toList();
}

/// How a host answered one TCP connection attempt.
enum PortProbe {
  /// The port accepted the connection.
  open,

  /// The host answered but nothing accepted the connection on that port.
  refused,

  /// No answer before the timeout, or no route: most likely no host there.
  silent,
}

typedef PortProber = Future<PortProbe> Function(String host, int port);

/// Sweeps the /24 and confirms what answered; returns IP/port-sorted servers.
///
/// `ports.first` is probed on every host in one lot, spread evenly over
/// [spread] so the ARP requests for absent hosts do not all leave at once.
/// The other ports are probed on a host as soon as it answers the first one
/// in any way, refusal included: a silent host is almost certainly absent.
/// At most [maxOpen] probes and 8 confirmations run at once. Returns empty
/// without a Wi-Fi IP.
///
/// Telling a refusal from silence takes a timeout that covers how each system
/// reports a refusal: at once on Android, iOS, Linux and macOS, but only after
/// about 2 s on Windows, which retries the connection after a reset.
Future<List<DiscoveredServer>> discoverServersOnLan({
  Future<String?> Function()? wifiIp,
  PortProber? probe,
  ServerConfirmer? confirm,
  List<int> ports = kSuwayomiScanPorts,
  Duration spread = kSweepSpread,
  int? maxOpen,
}) async {
  if (ports.isEmpty) return const [];
  final ip = await (wifiIp ?? localLanIp)();
  if (ip == null || ip.isEmpty) return const [];

  final firstTimeout = ports.length > 1 && Platform.isWindows
      ? _windowsRefusalTimeout
      : _probeTimeout;
  final firstProbe =
      probe ?? (String host, int port) => _probe(host, port, firstTimeout);
  final restProbe =
      probe ?? (String host, int port) => _probe(host, port, _probeTimeout);
  final sockets = _Gate(maxOpen ?? _defaultMaxOpen);
  final confirmations = _Gate(8);
  final doConfirm = confirm ?? _confirmSuwayomi;
  Future<DiscoveredServer?> confirmed(String host, int port) =>
      confirmations.run(() => doConfirm('http://$host:$port'));

  final firstPort = ports.first;
  final perHost = await Future.wait(
    _spreadOut(subnetHosts(ip), spread, (host) async {
      final first = await sockets.run(() => firstProbe(host, firstPort));
      if (first == PortProbe.silent) return const <DiscoveredServer?>[];
      return Future.wait([
        if (first == PortProbe.open) confirmed(host, firstPort),
        for (final port in ports.skip(1))
          sockets
              .run(() => restProbe(host, port))
              .then((r) => r == PortProbe.open ? confirmed(host, port) : null),
      ]);
    }),
  );
  final found = perHost.expand((s) => s).whereType<DiscoveredServer>().toList()
    ..sort(_byHostThenPort);
  return found;
}

/// The first server on [port] in sweep order: [ip] itself, then .1 to .254.
///
/// Probes every host in one lot like [discoverServersOnLan], with the same cap
/// of 8 confirmations at once, and returns as soon as every host before that
/// server is ruled out, instead of waiting out the timeouts of the rest of the
/// /24.
Future<DiscoveredServer?> findFirstServerOnLan({
  required String ip,
  required int port,
  PortProber? probe,
  ServerConfirmer? confirm,
  Duration spread = kSweepSpread,
  int? maxOpen,
}) async {
  final doProbe =
      probe ?? (String host, int port) => _probe(host, port, _probeTimeout);
  final doConfirm = confirm ?? _confirmSuwayomi;
  final sockets = _Gate(maxOpen ?? _defaultMaxOpen);
  final confirmations = _Gate(8);
  var done = false;
  final results = _spreadOut(subnetHosts(ip), spread, (host) async {
    final result = await sockets.run(
      () => done ? Future.value(PortProbe.silent) : doProbe(host, port),
    );
    if (done || result != PortProbe.open) return null;
    return confirmations.run(
      () => done ? Future.value() : doConfirm('http://$host:$port'),
    );
  }, stopped: () => done);
  try {
    for (final result in results) {
      final server = await result;
      if (server != null) return server;
    }
    return null;
  } finally {
    done = true;
  }
}

/// How long a sweep takes to start probing every host of the /24.
const kSweepSpread = Duration(milliseconds: 500);

/// iOS and macOS allow a process 256 open files by default, sockets included,
/// and the app keeps some open: a sweep there runs in two waves.
final int _defaultMaxOpen = Platform.isIOS || Platform.isMacOS ? 128 : 256;

/// Starts [run] for each item in order, evenly over [spread], until [stopped];
/// returns one future per item, which never completes for one not started.
List<Future<T>> _spreadOut<A, T>(
  List<A> items,
  Duration spread,
  Future<T> Function(A item) run, {
  bool Function()? stopped,
}) {
  final results = [for (final _ in items) Completer<T>()];
  unawaited(() async {
    final clock = Stopwatch()..start();
    for (var i = 0; i < items.length; i++) {
      final wait = spread * (i / items.length) - clock.elapsed;
      if (wait > Duration.zero) await Future<void>.delayed(wait);
      if (stopped?.call() ?? false) return;
      results[i].complete(run(items[i]));
    }
  }());
  return [for (final result in results) result.future];
}

/// Lets at most [limit] tasks run at once; the others wait their turn.
class _Gate {
  _Gate(this.limit);

  final int limit;
  int _running = 0;
  final _waiting = <Completer<void>>[];

  Future<T> run<T>(Future<T> Function() task) async {
    if (_running < limit) {
      _running++;
    } else {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    }
    try {
      return await task();
    } finally {
      // Hand the slot straight to the next task, or free it.
      if (_waiting.isNotEmpty) {
        _waiting.removeAt(0).complete();
      } else {
        _running--;
      }
    }
  }
}

Future<DiscoveredServer?> _confirmSuwayomi(String url) async {
  final client = http.Client();
  try {
    final result = await probeServer(url, client: client);
    if (!result.confirmed) return null;
    return DiscoveredServer(
      url: url,
      name: result.serverName,
      version: result.serverVersion,
    );
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

/// Accepts confirmed Suwayomi or Basic-gated hosts; closes [client].
Future<DiscoveredServer?> confirmLanServer(
  String url, {
  required http.Client client,
  Map<String, String>? extraHeaders,
}) async {
  try {
    final result = await probeServer(
      url,
      client: client,
      extraHeaders: extraHeaders,
    );
    if (!result.confirmed && !result.basicGated) return null;
    return DiscoveredServer(
      url: url,
      name: result.serverName,
      version: result.serverVersion,
    );
  } catch (_) {
    return null;
  } finally {
    client.close();
  }
}

// Sort IPv4 hosts numerically so .2 precedes .10; use string order otherwise.
int _byHostThenPort(DiscoveredServer a, DiscoveredServer b) {
  final ao = a.host.split('.');
  final bo = b.host.split('.');
  if (ao.length == 4 && bo.length == 4) {
    for (var i = 0; i < 4; i++) {
      final c = (int.tryParse(ao[i]) ?? 0).compareTo(int.tryParse(bo[i]) ?? 0);
      if (c != 0) return c;
    }
  } else {
    final c = a.host.compareTo(b.host);
    if (c != 0) return c;
  }
  return a.port.compareTo(b.port);
}

// ECONNREFUSED and ECONNRESET on Linux/Android, Darwin and Windows; Windows
// reports a refused connect as ERROR_CONNECTION_REFUSED (1225).
const _hostAnsweredErrors = {111, 104, 61, 54, 10061, 10054, 1225};

const _probeTimeout = Duration(milliseconds: 1000);

/// Windows reports a refusal after about 2 s, and a Wi-Fi host in power save
/// can add half a second to that.
const _windowsRefusalTimeout = Duration(milliseconds: 3000);

/// How a failed connection attempt classifies the host.
@visibleForTesting
PortProbe probeOutcomeOf(Object error) =>
    error is SocketException &&
        _hostAnsweredErrors.contains(error.osError?.errorCode)
    ? PortProbe.refused
    : PortProbe.silent;

Future<PortProbe> _probe(String host, int port, Duration timeout) async {
  try {
    final socket = await Socket.connect(host, port, timeout: timeout);
    socket.destroy();
    return PortProbe.open;
  } catch (e) {
    return probeOutcomeOf(e);
  }
}

// Interface lookup needs no runtime permission; Wi-Fi plugin fallback may require location access.
Future<String?> localLanIp() async {
  try {
    final ifaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    for (final iface in ifaces) {
      for (final addr in iface.addresses) {
        if (_isPrivateV4(addr.address)) return addr.address;
      }
    }
  } catch (_) {
  }
  try {
    return await NetworkInfo().getWifiIP();
  } catch (_) {
    return null;
  }
}

// RFC 1918 ranges: 10/8, 172.16/12, 192.168/16.
bool _isPrivateV4(String ip) {
  final parts = ip.split('.');
  if (parts.length != 4) return false;
  final a = int.tryParse(parts[0]);
  final b = int.tryParse(parts[1]);
  if (a == null || b == null) return false;
  return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
}
