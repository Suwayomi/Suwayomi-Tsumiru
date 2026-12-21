// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.


import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:logger/logger.dart' as l;
import 'package:tsumiru/src/utils/crash/diagnostics.dart';
import 'package:tsumiru/src/utils/logger/logger.dart';

void main() {
  group('crash log', () {


    test(
      'release logs keep warnings and errors and hide tokens and debug noise',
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
