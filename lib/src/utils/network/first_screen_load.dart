// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../constants/enum.dart';

/// Settles once the server first answers the screen the app opened on.
///
/// On a server whose cache went cold, a launch's queries slow each other
/// down: server logs showed the library list taking 4-7 s instead of 1-1.3 s
/// when the rest of the launch queried at the same time. So a launch goes in
/// three steps:
/// 1. the server is chosen: every request waits for FirstEndpointSelection;
/// 2. the screen on display sends its own queries, which never wait here;
/// 3. the work no screen shows, such as badge counts and the catch-up, waits
///    until this settles.
///
/// The start screen is a setting, so each one reports its answer. An answer
/// only counts for a screen that was displayed: the source list, for
/// instance, is also loaded for other screens.
///
/// A failure or a list served from the offline catalog is not an answer: the
/// app is offline then, and the held work would fail too. The next answer
/// settles it, from that screen or from another one the user opened.
class FirstScreenLoad {
  final _settled = Completer<void>();
  final _shown = <StartScreen>{};
  final _answered = <StartScreen>{};

  bool get isSettled => _settled.isCompleted;

  /// [screen] is on display.
  void shown(StartScreen screen) {
    _shown.add(screen);
    _settleIfAnswered();
  }

  /// The server answered the content of [screen].
  void answered(StartScreen screen) {
    _answered.add(screen);
    _settleIfAnswered();
  }

  void _settleIfAnswered() {
    if (!isSettled && _shown.any(_answered.contains)) _settled.complete();
  }

  /// Returns at once when already settled. Only for work that no screen on
  /// display is waiting for.
  Future<void> wait() => _settled.future;
}

final firstScreenLoadProvider = Provider<FirstScreenLoad>(
  (ref) => FirstScreenLoad(),
);
