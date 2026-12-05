// Copyright (c) 2026 Contributors to the Suwayomi project
//
// Unit tests for LAN server discovery (the "Search my network" sweep).

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/onboarding/data/server_discovery.dart';

/// A [ServerConfirmer] that confirms exactly the URLs in [known], tagging each
/// with a name/version so the caller can tell them apart.
ServerConfirmer _confirmer(Map<String, DiscoveredServer> known) =>
    (url) async => known[url];

DiscoveredServer _server(String url) =>
    DiscoveredServer(url: url, name: 'Suwayomi-Server', version: '2.3.2162');

/// Answers from [answers] (`host:port`), silent elsewhere; records every probe.
PortProber _prober(Map<String, PortProbe> answers, List<String> probed) =>
    (host, port) async {
      probed.add('$host:$port');
      return answers['$host:$port'] ?? PortProbe.silent;
    };

void main() {
  test('lists the subnet hosts, own address first', () {
    final hosts = subnetHosts('192.168.1.50');
    expect(hosts, contains('192.168.1.1'));
    expect(hosts, contains('192.168.1.254'));
    expect(hosts.first, '192.168.1.50');
    expect(hosts.where((h) => h == '192.168.1.50').length, 1);
    expect(hosts.length, 254);
  });

  test(
    'finds 4568 on a host that refused 4567 and rejects non-Suwayomi',
    () async {
      final probed = <String>[];
      final found = await discoverServersOnLan(
        wifiIp: () async => '192.168.1.50',
        probe: _prober({
          '192.168.1.7:4567': PortProbe.refused,
          '192.168.1.7:4568': PortProbe.open,
        }, probed),
        confirm: _confirmer({
          'http://192.168.1.7:4568': _server('http://192.168.1.7:4568'),
        }),
      );
      expect(found, hasLength(1));
      expect(found.single.url, 'http://192.168.1.7:4568');
      expect(found.single.name, 'Suwayomi-Server');
      expect(found.single.version, '2.3.2162');
      expect(found.single.address, '192.168.1.7:4568');

      // An open port that is not Suwayomi is not reported.
      final notSuwayomi = await discoverServersOnLan(
        wifiIp: () async => '192.168.1.50',
        probe: _prober({'192.168.1.9:4567': PortProbe.open}, []),
        confirm: _confirmer(const {}),
      );
      expect(notSuwayomi, isEmpty);
    },
  );

  test('probes the other ports only on hosts that answered 4567', () async {
    final probed = <String>[];
    await discoverServersOnLan(
      wifiIp: () async => '192.168.1.50',
      probe: _prober({
        '192.168.1.7:4567': PortProbe.refused,
        '192.168.1.8:4567': PortProbe.open,
      }, probed),
      confirm: _confirmer(const {}),
    );
    expect(probed.where((p) => p.endsWith(':4567')), hasLength(254));
    expect(probed.where((p) => !p.endsWith(':4567')).toSet(), {
      for (final host in ['192.168.1.7', '192.168.1.8'])
        for (final port in [4568, 4569, 4570]) '$host:$port',
    });
    expect(probed, hasLength(254 + 6));
  });

  test('lists a second server on the next port of the same machine', () async {
    final found = await discoverServersOnLan(
      wifiIp: () async => '192.168.1.50',
      probe: _prober({
        '192.168.1.8:4567': PortProbe.open,
        '192.168.1.8:4568': PortProbe.open,
      }, []),
      confirm: _confirmer({
        'http://192.168.1.8:4567': _server('http://192.168.1.8:4567'),
        'http://192.168.1.8:4568': _server('http://192.168.1.8:4568'),
      }),
    );
    expect(found.map((s) => s.address), [
      '192.168.1.8:4567',
      '192.168.1.8:4568',
    ]);
  });

  test('keeps at most maxInFlight probes running', () async {
    var running = 0;
    var peak = 0;
    await discoverServersOnLan(
      wifiIp: () async => '192.168.1.50',
      probe: (host, port) async {
        running++;
        if (running > peak) peak = running;
        await Future<void>.delayed(Duration.zero);
        running--;
        return PortProbe.refused;
      },
      confirm: _confirmer(const {}),
    );
    expect(peak, 32);
  });

  test('a single port makes a single pass', () async {
    final probed = <String>[];
    await discoverServersOnLan(
      wifiIp: () async => '192.168.1.50',
      ports: const [4580],
      probe: _prober({'192.168.1.7:4580': PortProbe.refused}, probed),
      confirm: _confirmer(const {}),
    );
    expect(probed, hasLength(254));
    expect(probed.every((p) => p.endsWith(':4580')), isTrue);
  });
}
