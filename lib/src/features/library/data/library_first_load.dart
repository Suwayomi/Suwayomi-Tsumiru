// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'library_first_load.g.dart';

/// How long launch work waits for the library before starting anyway.
const libraryFirstLoadTimeout = Duration(seconds: 15);

/// Settles once the library list first arrives, from the server, the offline
/// catalog or with an error.
///
/// The library is the first screen and, on a server whose cache went cold,
/// the slowest query of a launch. Server logs showed it taking 5-6 s instead
/// of 2-2.5 s when the offline catch-up and the server update check queried
/// at the same time, so launch work that can wait does, until this settles or
/// for at most [libraryFirstLoadTimeout]: a launch that never shows the
/// library, such as a notification opening the reader, still starts it.
class LibraryFirstLoad {
  final _settled = Completer<void>();
  Timer? _timeout;

  bool get isSettled => _settled.isCompleted;

  void settle() {
    _timeout?.cancel();
    if (!_settled.isCompleted) _settled.complete();
  }

  /// The timeout runs from the first wait, so from launch.
  Future<void> wait() {
    if (!_settled.isCompleted) {
      _timeout ??= Timer(libraryFirstLoadTimeout, settle);
    }
    return _settled.future;
  }

  void dispose() => _timeout?.cancel();
}

@Riverpod(keepAlive: true)
LibraryFirstLoad libraryFirstLoad(Ref ref) {
  final firstLoad = LibraryFirstLoad();
  ref.onDispose(firstLoad.dispose);
  return firstLoad;
}
