// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/offline/data/background/background_endpoint.dart';
import 'package:tsumiru/src/utils/crash/diagnostics.dart';

const _lan = 'http://192.168.5.5:4567';
const _external = 'https://suwayomi.example.net';

void main() {
  final lines = <String>[];
  setUp(() {
    lines.clear();
    setDiagnosticSink(lines.add);
  });
  tearDown(() => setDiagnosticSink(null));

  group('pickBackgroundServerBase', () {
    final probed = <String>[];
    setUp(probed.clear);

    Future<String> pick({
      required String fallback,
      required bool lanUp,
      List<ConnectivityResult> networks = const [ConnectivityResult.wifi],
    }) => pickBackgroundServerBase(
      fallback: fallback,
      lanUrl: _lan,
      externalUrl: _external,
      source: 'test',
      networks: () async => networks,
      isReachable: (url) async {
        probed.add(url);
        return url == _lan ? lanUp : true;
      },
    );

    test(
      'left home after the app last ran on the LAN: the external address',
      () async {
        expect(await pick(fallback: _lan, lanUp: false), _external);
        expect(lines.single, contains('lan=unreachable'));
        expect(
          lines.single,
          allOf(contains('selected=external'), isNot(contains('differs'))),
        );
      },
    );

    test('back home after the app last ran outside: the LAN address', () async {
      expect(await pick(fallback: _external, lanUp: true), _lan);
      expect(probed, unorderedEquals([_lan, _external]));
      expect(
        lines.single,
        allOf(contains('selected=lan'), isNot(contains('differs'))),
      );
    });

    test('mobile data alone: the external address without probing', () async {
      expect(
        await pick(
          fallback: _lan,
          lanUp: true,
          networks: const [ConnectivityResult.mobile],
        ),
        _external,
      );
      expect(probed, isEmpty);
    });

    test('without both addresses: the fallback, without probing', () async {
      expect(
        await pickBackgroundServerBase(
          fallback: _lan,
          lanUrl: _lan,
          externalUrl: null,
          source: 'test',
          isReachable: (_) => throw StateError('should not probe'),
        ),
        _lan,
      );
      expect(lines, isEmpty);
    });
  });
}
