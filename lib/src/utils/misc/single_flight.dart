// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

/// Runs one task at a time; callers arriving mid-run await that run instead
/// of returning early, so they observe its outcome.
class SingleFlight {
  Future<void>? _current;

  bool get isRunning => _current != null;

  /// Repeats [task] while it returns true, inside the same flight.
  Future<void> run(Future<bool> Function() task) {
    final current = _current;
    if (current != null) return current;
    final completer = Completer<void>();
    _current = completer.future;
    () async {
      try {
        while (await task()) {}
        completer.complete();
      } catch (error, stack) {
        completer.completeError(error, stack);
      } finally {
        _current = null;
      }
    }();
    return completer.future;
  }
}
