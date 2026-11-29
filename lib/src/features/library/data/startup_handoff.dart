// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

/// Hands a server fetch started at cold start, behind a snapshot, to the
/// rebuild that publishes it, so that rebuild does not request again.
class StartupHandoff<T> {
  StartupHandoff({DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// Older fetches are dropped rather than published over newer state.
  static const maxAge = Duration(seconds: 60);

  final DateTime Function() _now;
  bool _claimed = false;
  ({Object source, Future<T> future, int tag, DateTime startedAt})? _offered;

  /// True once per session: only the first build may show a snapshot.
  bool claimColdStart() {
    if (_claimed) return false;
    _claimed = true;
    return true;
  }

  /// [tag] travels with the fetch, such as the sync generation captured before it.
  void offer(Object source, Future<T> future, {int tag = 0}) =>
      _offered = (source: source, future: future, tag: tag, startedAt: _now());

  bool isOffered(Future<T> future) => identical(_offered?.future, future);

  /// The offered fetch when it came from an equal [source] and is recent;
  /// each fetch is handed out once.
  ({Future<T> future, int tag})? take(Object source) {
    final offered = _offered;
    _offered = null;
    if (offered == null ||
        offered.source != source ||
        _now().difference(offered.startedAt) > maxAge) {
      return null;
    }
    return (future: offered.future, tag: offered.tag);
  }

  void discard() => _offered = null;
}
