// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'library_first_load.g.dart';

/// Settles once the server first answers the library list.
///
/// The library is the first screen and, on a server whose cache went cold,
/// the slowest query of a launch. Server logs showed it taking 4-7 s instead
/// of 1-1.3 s when the rest of the launch queried at the same time, so launch
/// work that can wait does, until this settles.
///
/// A failed list or one served from the offline catalog does not settle it:
/// the app is offline then, and that work would fail too. The next list the
/// server answers settles it, such as the reload when the server becomes
/// reachable again. A launch that does not open the library, such as a
/// notification opening the reader, starts that work once the library loads.
class LibraryFirstLoad {
  final _settled = Completer<void>();

  bool get isSettled => _settled.isCompleted;

  void settle() {
    if (!_settled.isCompleted) _settled.complete();
  }

  Future<void> wait() => _settled.future;
}

/// For a launch request that nothing on screen needs before the library, such
/// as a badge count: waits for [LibraryFirstLoad] to settle, then returns at
/// once on every later call.
Future<void> afterLibraryFirstLoad(Ref ref) =>
    ref.read(libraryFirstLoadProvider).wait();

@Riverpod(keepAlive: true)
LibraryFirstLoad libraryFirstLoad(Ref ref) => LibraryFirstLoad();
