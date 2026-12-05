// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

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

/// Sweeps the /24 in two passes and confirms what answered; returns IP/port-sorted servers.
///
/// The first pass probes `ports.first` on every host. The other ports are
/// probed only on hosts that answered it in any way, refusal included: a
/// silent host is almost certainly absent. At most [maxInFlight] probes and
/// 8 confirmations run at once. Returns empty without a Wi-Fi IP.
Future<List<DiscoveredServer>> discoverServersOnLan({
  Future<String?> Function()? wifiIp,
  PortProber? probe,
  ServerConfirmer? confirm,
  List<int> ports = kSuwayomiScanPorts,
  int maxInFlight = 32,
}) async {
  if (ports.isEmpty) return const [];
  final ip = await (wifiIp ?? localLanIp)();
  if (ip == null || ip.isEmpty) return const [];

  final doProbe = probe ?? _probe;
  final hosts = subnetHosts(ip);
  final firstPort = ports.first;
  final first = await _mapConcurrent(
    hosts,
    maxInFlight,
    (host) => doProbe(host, firstPort),
  );

  final open = <String>[];
  final answered = <String>[];
  for (var i = 0; i < hosts.length; i++) {
    if (first[i] == PortProbe.silent) continue;
    answered.add(hosts[i]);
    if (first[i] == PortProbe.open) open.add('http://${hosts[i]}:$firstPort');
  }

  final rest = <(String, int)>[
    for (final host in answered)
      for (final port in ports.skip(1)) (host, port),
  ];
  final second = await _mapConcurrent(
    rest,
    maxInFlight,
    (target) => doProbe(target.$1, target.$2),
  );
  for (var i = 0; i < rest.length; i++) {
    if (second[i] == PortProbe.open) {
      open.add('http://${rest[i].$1}:${rest[i].$2}');
    }
  }
  if (open.isEmpty) return const [];

  final doConfirm = confirm ?? _confirmSuwayomi;
  final found = (await _mapConcurrent(
    open,
    8,
    doConfirm,
  )).whereType<DiscoveredServer>().toList();
  found.sort(_byHostThenPort);
  return found;
}

/// Runs at most [limit] calls concurrently and preserves input order.
Future<List<T>> _mapConcurrent<A, T>(
  List<A> items,
  int limit,
  Future<T> Function(A item) run,
) async {
  final results = List<T?>.filled(items.length, null);
  var next = 0;
  Future<void> worker() async {
    while (next < items.length) {
      final i = next++;
      results[i] = await run(items[i]);
    }
  }

  await Future.wait([
    for (var i = 0; i < limit && i < items.length; i++) worker(),
  ]);
  return results.cast<T>();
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

// ECONNREFUSED and ECONNRESET on Linux/Android, Darwin and Windows.
const _hostAnsweredErrors = {111, 104, 61, 54, 10061, 10054};

Future<PortProbe> _probe(String host, int port) async {
  try {
    final socket = await Socket.connect(
      host,
      port,
      timeout: const Duration(milliseconds: 1000),
    );
    socket.destroy();
    return PortProbe.open;
  } on SocketException catch (e) {
    return _hostAnsweredErrors.contains(e.osError?.errorCode)
        ? PortProbe.refused
        : PortProbe.silent;
  } catch (_) {
    return PortProbe.silent;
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
