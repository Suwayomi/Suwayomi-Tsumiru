// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart' as l;
import 'package:tsumiru/src/utils/crash/crash_log_io.dart';
import 'package:tsumiru/src/utils/crash/diagnostics.dart';
import 'package:tsumiru/src/utils/logger/logger.dart';

void main() {
  group('crash log', () {
    test('append caps the file and keeps the most recent entries', () {
      final dir = Directory.systemTemp.createTempSync('crashlog-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/crash.log';

      // ~100 KB lines: 50 of them go well past the 4 MB cap. Each write
      // flushes to disk, so fewer, larger lines keep the test fast.
      final padding = 'x' * 100000;
      for (var i = 0; i < 50; i++) {
        writeCrashLog(path, 'line $i $padding\n');
      }

      expect(
        File(path).lengthSync(),
        lessThanOrEqualTo(4 * 1024 * 1024),
        reason: 'the log must stay bounded',
      );
      expect(
        File(path).lengthSync(),
        greaterThan(2 * 1024 * 1024),
        reason: 'a trim keeps megabytes of history',
      );
      final content = File(path).readAsStringSync();
      expect(
        content,
        contains('line 49 '),
        reason: 'the newest entry must survive the trim',
      );
      expect(
        content,
        isNot(contains('line 0 ')),
        reason: 'the oldest entries must be dropped',
      );
      // Trim starts on a line boundary — no half entry at the top.
      expect(content.startsWith('line '), isTrue);
    });

    test('a bounded read returns the newest whole lines', () {
      final dir = Directory.systemTemp.createTempSync('crashlog-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/crash.log';
      // One write: each one flushes to disk.
      writeCrashLog(
        path,
        [for (var i = 0; i < 1000; i++) 'line $i padding\n'].join(),
      );

      final tail = readCrashLog(path, maxBytes: 100)!;

      expect(tail.length, lessThanOrEqualTo(100));
      expect(tail, endsWith('line 999 padding\n'));
      expect(tail.startsWith('line '), isTrue);
      expect(
        readCrashLog(path, maxBytes: 1 << 20),
        File(path).readAsStringSync(),
        reason: 'a log under the bound is read whole',
      );
    });

    test(
      'release logger filter writes plain redacted warnings and errors in one entry each',
      () {
        final recorded = <String>[];
        final printed = <String>[];
        final originalDebugPrint = debugPrint;
        setDiagnosticSink(recorded.add);
        debugPrint = (String? message, {int? wrapWidth}) {
          if (message != null) printed.add(message);
        };
        addTearDown(() {
          setDiagnosticSink(null);
          debugPrint = originalDebugPrint;
        });

        final releaseLogger = l.Logger(
          filter: ReleaseLogFilter(isDebug: false),
          printer: l.PrettyPrinter(errorMethodCount: 30, printEmojis: false),
          output: MyConsoleOutput(),
        );

        releaseLogger.d('debug noise');
        releaseLogger.i('info noise');
        expect(recorded, isEmpty);
        expect(printed, isEmpty);

        releaseLogger.w('sync warning https://host/api?token=secret123');
        releaseLogger.e(
          'sync failure',
          error: StateError('bad state'),
          stackTrace: StackTrace.fromString('#0 foo (package:tsumiru/a.dart:1)'),
        );

        expect(recorded, hasLength(2));
        expect(recorded[0], contains('[warning] sync warning https://host/api?token=<redacted>'));
        expect(recorded[0], isNot(contains('secret123')));
        expect(recorded[0], isNot(contains('\x1B')));
        expect(recorded[0], isNot(contains('┌')));
        expect(recorded[1], contains('[error] sync failure'));
        expect(recorded[1], contains('Bad state: bad state'));
        expect(recorded[1], contains('#0 foo'));
        expect(printed.join('\n'), isNot(contains('secret123')));
      },
    );
  });
}
