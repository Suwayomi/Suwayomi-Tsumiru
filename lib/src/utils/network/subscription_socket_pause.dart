// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:graphql/client.dart';

/// Pauses the subscription socket while keeping its client and subscriptions.
///
/// The `graphql` package only pauses a connected socket: a socket waiting out
/// a reconnection delay reconnects anyway, and resuming it while that retry
/// is pending opens a second socket. So every connection attempt also waits
/// in [whenResumed] while paused, and [resume] reconnects only a socket that
/// [pause] closed; a held attempt goes on by itself.
class SubscriptionSocketPause {
  SubscriptionSocketPause({this.onHeld, this.onConnected});

  /// Called when a connection attempt starts waiting for [resume].
  final void Function()? onHeld;

  /// Called each time a socket finishes connecting.
  final void Function()? onConnected;

  // Synchronous, so a toggle meets the socket state it was decided on.
  final _toggles = StreamController<ToggleConnectionState>.broadcast(
    sync: true,
  );
  bool _paused = false;
  Completer<void>? _resumed;
  Object? _socket;
  StreamSubscription<SocketConnectionState>? _states;
  SocketConnectionState? _state;
  bool _closedByPause = false;

  /// For [SocketClientConfig.toggleConnection].
  Stream<ToggleConnectionState> get toggles => _toggles.stream;

  bool get paused => _paused;

  bool get connected => _state == SocketConnectionState.connected;

  /// Completes once the socket may connect; awaited by every attempt.
  Future<void> whenResumed() {
    if (!_paused) return Future.value();
    onHeld?.call();
    return (_resumed ??= Completer<void>()).future;
  }

  /// Follows [socket]'s connection state; a new socket replaces the last.
  void track(Object socket, Stream<SocketConnectionState> states) {
    if (identical(socket, _socket)) return;
    unawaited(_states?.cancel());
    _socket = socket;
    _state = null;
    _closedByPause = false;
    _states = states.listen((state) {
      final connected =
          state == SocketConnectionState.connected && _state != state;
      _state = state;
      if (connected) onConnected?.call();
      // An attempt already past [whenResumed] when the pause came.
      _closeIfConnected();
    });
  }

  /// Forgets the tracked socket once its client is released.
  void detach() {
    unawaited(_states?.cancel());
    _states = null;
    _socket = null;
    _state = null;
    _closedByPause = false;
  }

  void pause() {
    if (_paused) return;
    _paused = true;
    _closeIfConnected();
  }

  void resume() {
    if (!_paused) return;
    _paused = false;
    _resumed?.complete();
    _resumed = null;
    if (_closedByPause) {
      _closedByPause = false;
      _toggle(ToggleConnectionState.connect);
    }
  }

  void _closeIfConnected() {
    if (!_paused ||
        _closedByPause ||
        _state != SocketConnectionState.connected) {
      return;
    }
    _closedByPause = true;
    _toggle(ToggleConnectionState.disconnect);
  }

  void _toggle(ToggleConnectionState state) {
    if (!_toggles.isClosed) _toggles.add(state);
  }

  void dispose() {
    unawaited(_states?.cancel());
    unawaited(_toggles.close());
  }
}
