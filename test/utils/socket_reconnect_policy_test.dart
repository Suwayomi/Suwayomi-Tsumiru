// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/utils/network/socket_reconnect_policy.dart';

void main() {
  late DateTime now;
  late SocketReconnectPolicy policy;
  setUp(() {
    now = DateTime(2026, 12, 3, 9);
    policy = SocketReconnectPolicy(now: () => now);
  });

  Duration failAtOnce() {
    policy.attempted();
    now = now.add(const Duration(milliseconds: 20));
    final delay = policy.nextDelay();
    now = now.add(delay);
    return delay;
  }

  test('immediate failures back off up to the cap', () {
    expect(
      [for (var i = 0; i < 7; i++) failAtOnce().inSeconds],
      [5, 10, 20, 40, 80, 120, 120],
    );
  });

  test('a connection that lasted resets the backoff', () {
    failAtOnce();
    failAtOnce();
    policy.attempted();
    now = now.add(const Duration(minutes: 3));
    expect(policy.nextDelay(), const Duration(seconds: 5));
    expect(failAtOnce(), const Duration(seconds: 5));
  });

  test('only a backoff longer than the base waits for the network', () {
    expect(policy.waitingOutBackoff, isFalse);
    failAtOnce();
    expect(policy.waitingOutBackoff, isFalse);
    failAtOnce();
    expect(policy.waitingOutBackoff, isTrue);
    policy.attempted();
    expect(policy.waitingOutBackoff, isFalse);
  });

  test('the keep-alive leaves a round-trip margin inside the idle timeout', () {
    expect(
      kServerSocketIdleTimeout - kSocketKeepAlive,
      const Duration(seconds: 5),
    );
  });
}
