// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:tsumiru/src/utils/network/subscription_socket_pause.dart';

void main() {
  late SubscriptionSocketPause pause;
  late List<ToggleConnectionState> toggles;
  late StreamController<SocketConnectionState> states;
  var held = 0;

  setUp(() {
    held = 0;
    pause = SubscriptionSocketPause(onHeld: () => held++);
    toggles = [];
    pause.toggles.listen(toggles.add);
    states = StreamController<SocketConnectionState>(sync: true);
    pause.track(Object(), states.stream);
  });
  tearDown(() {
    pause.dispose();
    unawaited(states.close());
  });

  Future<bool> completesNow(Future<void> future) async {
    var done = false;
    unawaited(future.then((_) => done = true));
    await pumpEventQueue();
    return done;
  }

  test('pausing a connected socket closes it; resuming reopens it', () async {
    states.add(SocketConnectionState.connected);
    pause.pause();
    expect(toggles, [ToggleConnectionState.disconnect]);

    pause.resume();
    expect(toggles, [
      ToggleConnectionState.disconnect,
      ToggleConnectionState.connect,
    ]);
  });

  test('a retry pending at the pause waits for the resume', () async {
    states.add(SocketConnectionState.notConnected);
    pause.pause();
    final retry = pause.whenResumed();
    expect(await completesNow(retry), isFalse);
    expect(held, 1);

    pause.resume();
    expect(await completesNow(retry), isTrue);
    // The held retry connects by itself; a connect toggle would open a
    // second socket next to it.
    expect(toggles, isEmpty);
  });

  test('a socket connecting at the pause closes once connected', () async {
    states.add(SocketConnectionState.connecting);
    pause.pause();
    expect(toggles, isEmpty);

    states.add(SocketConnectionState.connected);
    expect(toggles, [ToggleConnectionState.disconnect]);
  });

  test('the socket of a rebuilt client is not toggled on resume', () async {
    states.add(SocketConnectionState.connected);
    pause.pause();
    pause.detach();
    // The rebuilt client's first attempt waits; resuming releases it.
    final attempt = pause.whenResumed();
    pause.resume();

    expect(await completesNow(attempt), isTrue);
    expect(toggles, [ToggleConnectionState.disconnect]);
  });

  test('an attempt goes straight through when not paused', () async {
    expect(await completesNow(pause.whenResumed()), isTrue);
    expect(held, 0);
  });
}
