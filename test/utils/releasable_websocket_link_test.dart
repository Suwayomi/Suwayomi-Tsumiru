// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:tsumiru/src/utils/network/releasable_websocket_link.dart';

void main() {
  const url = 'ws://127.0.0.1:1/api/graphql';
  // Connection attempts never complete, so no test opens a real socket.
  final config = SocketClientConfig(
    autoReconnect: false,
    connectFn: (uri, protocols) => Completer<Never>().future,
  );
  final request = Request(
    operation: Operation(document: gql('subscription S { s }')),
  );

  test('a disposed WebSocketLink opens a new socket for a request', () async {
    // The package behaviour ReleasableWebSocketLink guards against.
    final link = WebSocketLink(url, config: config);
    await link.dispose();
    final subscription = link.request(request).listen(null);
    await pumpEventQueue();
    expect(link.getSocketClient, isNotNull);
    await subscription.cancel();
    await link.dispose();
  });

  test('a released link refuses requests, even ones built before', () async {
    final refused = <Request>[];
    final link = ReleasableWebSocketLink(
      url,
      config: config,
      onRefused: refused.add,
    );
    final builtBefore = link.request(request);
    await link.release();

    expect(await builtBefore.toList(), isEmpty);
    expect(await link.request(request).toList(), isEmpty);
    expect(link.getSocketClient, isNull);
    expect(refused, hasLength(2));
  });

  test('a release just after a request starts leaves no socket', () async {
    final link = ReleasableWebSocketLink(url, config: config);
    final subscription = link.request(request).listen(null);
    // Runs after the request's own check, before a parent request's start.
    scheduleMicrotask(() => unawaited(link.release()));
    await pumpEventQueue();

    expect(link.getSocketClient, isNull);
    link.connectOrReconnect();
    expect(link.getSocketClient, isNull);
    await subscription.cancel();
  });
}
