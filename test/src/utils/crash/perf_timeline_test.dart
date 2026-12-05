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
  late List<String> writes;

  /// Lines as they reached the crash log, one entry per line.
  List<String> logged() => [
    for (final write in writes)
      ...write.split('\n').where((line) => line.isNotEmpty),
  ];

  setUp(() {
    writes = [];
    PerfTimeline.resetForTest();
    setDiagnosticSink(writes.add);
    setDetailedDiagnostics(true);
  });

  tearDown(() {
    setDiagnosticSink(null);
    setDetailedDiagnostics(false);
    PerfTimeline.resetForTest();
  });

  test('writes nothing without the detailed debug log', () {
    setDetailedDiagnostics(false);
    PerfTimeline.start();
    PerfTimeline.record('library-data', {'count': 360});
    PerfTimeline.flush();
    expect(writes, isEmpty);
  });

  test('records nothing before the launch clock starts', () {
    PerfTimeline.record('early');
    PerfTimeline.flush();
    expect(writes, isEmpty);
    expect(PerfTimeline.inVerboseWindow, isFalse);
  });

  test('lines carry boot id, elapsed time, event and non-null fields', () {
    PerfTimeline.start(now: DateTime.fromMillisecondsSinceEpoch(1700000000000));
    PerfTimeline.record('library-data', {
      'source': 'server',
      'count': 360,
      'skipped': null,
    });
    PerfTimeline.flush();
    expect(
      logged().single,
      matches(
        RegExp(
          r'^\[[^\]]+\] perf: boot=1700000000 t=\d+ library-data '
          r'source=server count=360$',
        ),
      ),
    );
    expect(PerfTimeline.inVerboseWindow, isTrue);
  });

  test('startup lines wait in memory and reach the log in one write', () {
    PerfTimeline.start();
    PerfTimeline.record('first-frame');
    PerfTimeline.record('library-content-frame');
    expect(writes, isEmpty, reason: 'no file write per milestone');
    PerfTimeline.flush();
    expect(writes, hasLength(1));
    expect(logged(), hasLength(2));
  });

  test('requests are summed into one line unless verbose', () {
    PerfTimeline.start();
    PerfTimeline.recordRequest({'op': 'A', 'ms': 40}, ok: true);
    PerfTimeline.recordRequest({'op': 'B', 'ms': 900}, ok: false);
    PerfTimeline.recordResponse({'op': 'A', 'bytes': 1000, 'decodeMs': 3});
    PerfTimeline.recordResponse({'op': 'C', 'bytes': 24, 'decodeMs': 9});
    PerfTimeline.endWindow();

    final lines = logged();
    expect(lines.where((l) => l.contains(' gql ')), isEmpty);
    expect(
      lines.single,
      allOf(
        contains('gql-summary'),
        contains('requests=2'),
        contains('failed=1'),
        contains('failedMs=900'),
        contains('bytes=1024'),
        contains('maxDecodeMs=9'),
      ),
    );
    expect(PerfTimeline.inVerboseWindow, isFalse);

    // After the window, rare milestones go straight to the log.
    PerfTimeline.record('updates-open');
    expect(logged().last, contains('updates-open'));
  });

  test('recordOnce fires once per key until forgotten', () {
    PerfTimeline.start();
    PerfTimeline.recordOnce('k', 'first');
    PerfTimeline.recordOnce('k', 'second');
    PerfTimeline.flush();
    expect(logged(), hasLength(1));
    PerfTimeline.forget('k');
    PerfTimeline.recordOnce('k', 'third');
    PerfTimeline.flush();
    expect(logged(), hasLength(2));
    expect(logged().last, contains(' third'));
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
