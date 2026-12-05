// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/utils/crash/crash_log_io.dart';
import 'package:tsumiru/src/utils/crash/diagnostics.dart';
import 'package:tsumiru/src/utils/logger/logger.dart';

void main() {
  late List<String> lines;
  setUp(() {
    lines = [];
    setDiagnosticSink(lines.add);
    setDetailedDiagnostics(false);
  });
  tearDown(() {
    setDiagnosticSink(null);
    setDetailedDiagnostics(false);
  });

  test('detail lines are kept only while detailed diagnostics are on', () {
    recordDiagnostic('always\n');
    recordDetail('timing\n');
    expect(lines, ['always\n']);

    setDetailedDiagnostics(true);
    recordDetail('timing\n');
    expect(lines, ['always\n', 'timing\n']);
  });

  test('detailed diagnostics add info messages to the log', () {
    logger.i('info message');
    expect(lines, isEmpty);

    setDetailedDiagnostics(true);
    logger.i('info message');
    expect(lines.join(), contains('info message'));
  });

  test('the choice is a marker beside the log and survives a clear', () {
    final dir = Directory.systemTemp.createTempSync('crashlog-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/crash.log';

    expect(detailedCrashLogEnabled(path), isFalse);
    setDetailedCrashLog(path, true);
    expect(detailedCrashLogEnabled(path), isTrue);

    writeCrashLog(path, 'line\n');
    clearCrashLog(path);
    expect(detailedCrashLogEnabled(path), isTrue);

    setDetailedCrashLog(path, false);
    expect(detailedCrashLogEnabled(path), isFalse);
    expect(detailedCrashLogEnabled(null), isFalse);
  });
}
