// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:graphql/client.dart';

/// A [WebSocketLink] that stays closed once released.
///
/// A disposed [WebSocketLink] opens a new socket for the next request that
/// reaches it. A subscription started on a client just before the client is
/// replaced, as on a LAN/external switch, reaches the link after its release;
/// the socket it opened kept reconnecting to the old address, unauthenticated,
/// with nothing left to close it.
class ReleasableWebSocketLink extends WebSocketLink {
  ReleasableWebSocketLink(
    super.url, {
    super.config,
    super.subProtocol,
    this.onRefused,
  });

  /// Called for each request refused after [release].
  final void Function(Request request)? onRefused;

  bool _released = false;
  bool get released => _released;

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    // Checked when listened to: the request can predate the release. The
    // socket opens in the same step: the parent's request would open it a
    // microtask later, after a release in between.
    if (_released) {
      onRefused?.call(request);
      return;
    }
    if (getSocketClient == null) connectOrReconnect();
    final client = getSocketClient;
    if (client == null) {
      onRefused?.call(request);
      return;
    }
    yield* client.subscribe(request, true);
  }

  /// Opens no socket once released, whoever asks.
  @override
  void connectOrReconnect() {
    if (_released) return;
    super.connectOrReconnect();
  }

  /// Closes the socket and refuses every later request.
  Future<void> release() {
    _released = true;
    return dispose();
  }
}
