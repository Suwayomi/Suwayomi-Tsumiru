// Copyright (c) 2026 Contributors to the Suwayomi project
//
// Unit tests for LAN server discovery (the "Search my network" sweep).

import 'dart:async';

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







  group('first server on one port', () {
    test("the sweep returns this device's own server before a lower address", () async {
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


    test('a slower lower-address server is awaited before another is returned', () async {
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


  });
}
