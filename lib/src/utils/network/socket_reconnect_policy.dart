// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

/// Suwayomi-Server keeps Jetty's websocket idle timeout: a socket with no
/// frame for this long is closed by the server.
const kServerSocketIdleTimeout = Duration(seconds: 30);

/// The subscription socket pings this long after the last pong. The server
/// sees the ping one round trip later, so the margin must cover the round
/// trip and timer delays; any shorter only wakes the radio more often.
final kSocketKeepAlive = kServerSocketIdleTimeout - const Duration(seconds: 5);

/// Paces the subscription socket's reconnects. A socket that lived a while
/// reconnects after [base]; each one that fails at once, such as without a
/// network or while Android holds a backgrounded app off the network,
/// doubles the wait up to [cap], so the app stops retrying every 5 seconds.
class SocketReconnectPolicy {
  SocketReconnectPolicy({
    this.base = const Duration(seconds: 5),
    this.cap = const Duration(minutes: 2),
    this.stableAfter = const Duration(seconds: 10),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Duration base;
  final Duration cap;

  /// A connection that lasted this long resets the backoff when it closes.
  final Duration stableAfter;
  final DateTime Function() _now;

  DateTime? _attemptedAt;
  int _quickFailures = 0;
  Duration? _waiting;

  /// Call when a connection attempt starts.
  void attempted() {
    _attemptedAt = _now();
    _waiting = null;
  }

  /// The wait before the next attempt, once the current one has closed.
  Duration nextDelay() {
    final attempted = _attemptedAt;
    _attemptedAt = null;
    final lived = attempted == null
        ? Duration.zero
        : _now().difference(attempted);
    if (lived >= stableAfter) {
      _quickFailures = 0;
      return _waiting = base;
    }
    _quickFailures++;
    final delay = base * (1 << (_quickFailures - 1).clamp(0, 10));
    return _waiting = delay > cap ? cap : delay;
  }

  /// Whether a returning network should cut a backoff short: the socket is
  /// waiting longer than [base], so it would otherwise stay down for up to
  /// [cap] after the network is back.
  bool get waitingOutBackoff {
    final waiting = _waiting;
    return waiting != null && waiting > base;
  }
}
