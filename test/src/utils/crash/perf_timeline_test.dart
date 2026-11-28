// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/utils/crash/diagnostics.dart';
import 'package:tsumiru/src/utils/crash/perf_timeline.dart';

void main() {
  late List<String> lines;

  setUp(() {
    lines = [];
    PerfTimeline.resetForTest();
    setDiagnosticSink(lines.add);
  });

  tearDown(() {
    setDiagnosticSink(null);
    PerfTimeline.resetForTest();
  });

  test('records nothing before the launch clock starts', () {
    PerfTimeline.record('early');
    expect(lines, isEmpty);
    expect(PerfTimeline.inVerboseWindow, isFalse);
  });

  test('lines carry boot id, elapsed time, event and non-null fields', () {
    PerfTimeline.start(now: DateTime.fromMillisecondsSinceEpoch(1700000000000));
    PerfTimeline.record('library-data', {
      'source': 'server',
      'count': 360,
      'skipped': null,
    });
    expect(lines, hasLength(1));
    expect(
      lines.single,
      matches(
        RegExp(
          r'^\[[^\]]+\] perf: boot=1700000000 t=\d+ library-data '
          r'source=server count=360\n$',
        ),
      ),
    );
    expect(PerfTimeline.inVerboseWindow, isTrue);
  });

  test('recordOnce fires once per key until forgotten', () {
    PerfTimeline.start();
    PerfTimeline.recordOnce('k', 'first');
    PerfTimeline.recordOnce('k', 'second');
    expect(lines, hasLength(1));
    PerfTimeline.forget('k');
    PerfTimeline.recordOnce('k', 'third');
    expect(lines, hasLength(2));
    expect(lines.last, contains(' third'));
  });

  test('reads operation names from named and inline documents', () {
    expect(
      graphQlOperationName(
        '{"operationName":"GetCategoryMangas","variables":{}}',
      ),
      'GetCategoryMangas',
    );
    expect(
      graphQlOperationName('{"query":"query AboutServer { aboutServer }"}'),
      'AboutServer',
    );
    expect(graphQlOperationName('{"query":"{ aboutServer }"}'), isNull);
  });

  test('labels the LAN endpoint only when it is the active one', () {
    expect(perfEndpointLabel('http://lan', 'http://lan'), 'lan');
    expect(perfEndpointLabel('https://ext', 'http://lan'), 'external');
    expect(perfEndpointLabel('https://ext', null), 'external');
  });
}
