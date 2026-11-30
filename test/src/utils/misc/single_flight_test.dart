// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/utils/misc/single_flight.dart';

void main() {
  test('a caller arriving mid-run awaits the running task', () async {
    final flight = SingleFlight();
    final gate = Completer<void>();
    var runs = 0;
    var finished = false;
    Future<bool> task() async {
      runs++;
      await gate.future;
      finished = true;
      return false;
    }

    final first = flight.run(task);
    final second = flight.run(task);
    expect(flight.isRunning, isTrue);
    var secondDone = false;
    unawaited(second.then((_) => secondDone = true));
    await Future<void>.delayed(Duration.zero);
    expect(secondDone, isFalse, reason: 'must not return before the probe');

    gate.complete();
    await Future.wait([first, second]);
    expect(finished, isTrue);
    expect(runs, 1);
    expect(flight.isRunning, isFalse);
  });

  test('repeats inside one flight while the task asks to', () async {
    final flight = SingleFlight();
    var runs = 0;
    await flight.run(() async => ++runs < 3);
    expect(runs, 3);
  });

  test('a new run starts once the previous one has settled', () async {
    final flight = SingleFlight();
    var runs = 0;
    await flight.run(() async {
      runs++;
      return false;
    });
    await flight.run(() async {
      runs++;
      return false;
    });
    expect(runs, 2);
  });

  test('errors reach every caller and release the flight', () async {
    final flight = SingleFlight();
    final gate = Completer<void>();
    Future<bool> failing() async {
      await gate.future;
      throw StateError('boom');
    }

    final first = flight.run(failing);
    final second = flight.run(failing);
    gate.complete();
    await expectLater(first, throwsStateError);
    await expectLater(second, throwsStateError);
    expect(flight.isRunning, isFalse);
  });
}
