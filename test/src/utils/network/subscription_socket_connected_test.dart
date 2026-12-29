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
  test('each connection is reported once, on any socket', () async {
    var connections = 0;
    final pause = SubscriptionSocketPause(onConnected: () => connections++);
    addTearDown(pause.dispose);
    final first = StreamController<SocketConnectionState>(sync: true);
    addTearDown(first.close);
    pause.track(first, first.stream);
    first
      ..add(SocketConnectionState.connecting)
      ..add(SocketConnectionState.handshake);
    expect(connections, 0);
    first
      ..add(SocketConnectionState.connected)
      ..add(SocketConnectionState.connected);
    expect(connections, 1);
    first
      ..add(SocketConnectionState.notConnected)
      ..add(SocketConnectionState.connected);
    expect(connections, 2);

    final second = StreamController<SocketConnectionState>(sync: true);
    addTearDown(second.close);
    pause.track(second, second.stream);
    second.add(SocketConnectionState.connected);
    expect(connections, 3);
  });
}
