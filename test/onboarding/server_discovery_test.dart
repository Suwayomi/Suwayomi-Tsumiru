// Copyright (c) 2026 Contributors to the Suwayomi project
//
// Unit tests for LAN server discovery (the "Search my network" sweep).

import 'dart:async';
import 'dart:io';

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
        spread: Duration.zero,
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
        spread: Duration.zero,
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
      spread: Duration.zero,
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
      spread: Duration.zero,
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

  test('keeps at most maxOpen probes running, other ports included', () async {
    var running = 0;
    var peak = 0;
    final probed = <String>[];
    await discoverServersOnLan(
      wifiIp: () async => '192.168.1.50',
      spread: Duration.zero,
      maxOpen: 32,
      probe: (host, port) async {
        probed.add('$host:$port');
        running++;
        if (running > peak) peak = running;
        await Future<void>.delayed(Duration.zero);
        running--;
        return PortProbe.refused;
      },
      confirm: _confirmer(const {}),
    );
    expect(peak, 32);
    expect(probed, hasLength(254 * 4));
  });

  test('probes every host in one lot by default', () async {
    var running = 0;
    var peak = 0;
    final release = Completer<void>();
    final sweep = discoverServersOnLan(
      wifiIp: () async => '192.168.1.50',
      ports: const [4567],
      spread: Duration.zero,
      probe: (host, port) async {
        running++;
        if (running > peak) peak = running;
        await release.future;
        running--;
        return PortProbe.silent;
      },
      confirm: _confirmer(const {}),
    );
    await pumpEventQueue();
    // 256 sockets at most elsewhere; 128 on iOS and macOS.
    expect(peak, Platform.isIOS || Platform.isMacOS ? 128 : 254);
    release.complete();
    await sweep;
  });

  test('spreads the first probes over the given time', () async {
    final clock = Stopwatch()..start();
    final launched = <int>[];
    await discoverServersOnLan(
      wifiIp: () async => '192.168.1.50',
      ports: const [4567],
      spread: const Duration(milliseconds: 200),
      probe: (host, port) async {
        launched.add(clock.elapsedMilliseconds);
        return PortProbe.silent;
      },
      confirm: _confirmer(const {}),
    );
    expect(launched, hasLength(254));
    expect(launched.first, lessThan(100));
    expect(launched.last, greaterThanOrEqualTo(150));
  });

  test(
    'probes the other ports of a host as soon as it answers the first',
    () async {
      final probed = <String>[];
      final release = Completer<void>();
      final sweep = discoverServersOnLan(
        wifiIp: () async => '192.168.1.50',
        spread: Duration.zero,
        // Room for every host at once: under the iOS and macOS cap of 128,
        // .7's other ports would wait for the hosts still holding a slot.
        maxOpen: 256,
        probe: (host, port) async {
          probed.add('$host:$port');
          if (host == '192.168.1.7') return PortProbe.refused;
          await release.future;
          return PortProbe.silent;
        },
        confirm: _confirmer(const {}),
      );
      await pumpEventQueue();
      // The other hosts have not answered yet, but .7 already gets its ports.
      expect(probed, containsAll(['192.168.1.7:4568', '192.168.1.7:4570']));
      release.complete();
      await sweep;
    },
  );

  test('a refused connection means the host answered, on every platform', () {
    PortProbe outcome(int code) =>
        probeOutcomeOf(SocketException('x', osError: OSError('x', code)));
    // Linux/Android, Darwin, Winsock, and Windows' ERROR_CONNECTION_REFUSED.
    for (final code in [111, 61, 10061, 1225]) {
      expect(outcome(code), PortProbe.refused, reason: '$code');
    }
    // Timeouts and unreachable hosts.
    for (final code in [110, 60, 10060, 113, 10065]) {
      expect(outcome(code), PortProbe.silent, reason: '$code');
    }
    expect(probeOutcomeOf(TimeoutException('x')), PortProbe.silent);
  });

  test('a single port makes a single pass', () async {
    final probed = <String>[];
    await discoverServersOnLan(
      wifiIp: () async => '192.168.1.50',
      spread: Duration.zero,
      ports: const [4580],
      probe: _prober({'192.168.1.7:4580': PortProbe.refused}, probed),
      confirm: _confirmer(const {}),
    );
    expect(probed, hasLength(254));
    expect(probed.every((p) => p.endsWith(':4580')), isTrue);
  });

  group('first server on one port', () {
    test("returns this device's own server before a lower address", () async {
      final found = await findFirstServerOnLan(
        ip: '192.168.1.50',
        spread: Duration.zero,
        port: 4567,
        probe: _prober({
          '192.168.1.7:4567': PortProbe.open,
          '192.168.1.50:4567': PortProbe.open,
        }, []),
        confirm: _confirmer({
          'http://192.168.1.7:4567': _server('http://192.168.1.7:4567'),
          'http://192.168.1.50:4567': _server('http://192.168.1.50:4567'),
        }),
      );
      expect(found?.address, '192.168.1.50:4567');
    });

    test('skips an open port that is not Suwayomi', () async {
      final found = await findFirstServerOnLan(
        ip: '192.168.1.50',
        spread: Duration.zero,
        port: 4567,
        probe: _prober({
          '192.168.1.3:4567': PortProbe.open,
          '192.168.1.9:4567': PortProbe.open,
        }, []),
        confirm: _confirmer({
          'http://192.168.1.9:4567': _server('http://192.168.1.9:4567'),
        }),
      );
      expect(found?.address, '192.168.1.9:4567');
    });

    test('does not wait for the hosts after the server it returns', () async {
      final hung = Completer<PortProbe>();
      final found = await findFirstServerOnLan(
        ip: '192.168.1.50',
        spread: Duration.zero,
        port: 4567,
        probe: (host, port) {
          final last = int.parse(host.split('.').last);
          if (host == '192.168.1.5') return Future.value(PortProbe.open);
          return last < 5 || last == 50
              ? Future.value(PortProbe.silent)
              : hung.future;
        },
        confirm: _confirmer({
          'http://192.168.1.5:4567': _server('http://192.168.1.5:4567'),
        }),
      ).timeout(const Duration(seconds: 5));
      expect(found?.address, '192.168.1.5:4567');
    });

    test('waits for a lower host still being probed', () async {
      final slow = Completer<PortProbe>();
      var settled = false;
      final search = findFirstServerOnLan(
        ip: '192.168.1.50',
        spread: Duration.zero,
        port: 4567,
        probe: (host, port) async {
          if (host == '192.168.1.2') return slow.future;
          return host == '192.168.1.5' ? PortProbe.open : PortProbe.silent;
        },
        confirm: _confirmer({
          'http://192.168.1.2:4567': _server('http://192.168.1.2:4567'),
          'http://192.168.1.5:4567': _server('http://192.168.1.5:4567'),
        }),
      ).whenComplete(() => settled = true);
      await pumpEventQueue();
      expect(settled, isFalse);
      slow.complete(PortProbe.open);
      expect((await search)?.address, '192.168.1.2:4567');
    });

    test('returns null when no host confirms', () async {
      final probed = <String>[];
      final found = await findFirstServerOnLan(
        ip: '192.168.1.50',
        spread: Duration.zero,
        port: 4567,
        probe: _prober({'192.168.1.3:4567': PortProbe.open}, probed),
        confirm: _confirmer(const {}),
      );
      expect(found, isNull);
      expect(probed, hasLength(254));
    });

    test('confirms at most 8 open hosts at once', () async {
      var running = 0;
      var peak = 0;
      final found = await findFirstServerOnLan(
        ip: '192.168.1.50',
        spread: Duration.zero,
        port: 80,
        probe: (host, port) async => PortProbe.open,
        confirm: (url) async {
          peak = ++running > peak ? running : peak;
          await pumpEventQueue();
          running--;
          return null;
        },
      );
      expect(found, isNull);
      expect(peak, 8);
    });
  });
}
