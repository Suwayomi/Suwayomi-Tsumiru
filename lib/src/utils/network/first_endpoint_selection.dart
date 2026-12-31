// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';

/// The first endpoint selection of a session, which requests wait for
/// (bounded) so they are not sent to a saved LAN address this network cannot
/// reach.
///
/// The app announces it before anything can send a request, since the
/// resolver that settles it starts only once the account session is
/// restored: a proactive token refresh due at launch fires before that.
/// Tests and background isolates never announce it, so their requests never
/// wait.
class FirstEndpointSelection {
  Completer<void>? _selection;

  /// Requests from now on wait until [settle], or their budget runs out.
  void announce() => _selection ??= Completer<void>();

  /// The first selection is over, whatever it chose.
  void settle() {
    final selection = _selection ??= Completer<void>();
    if (!selection.isCompleted) selection.complete();
  }

  /// Null when nothing announced a selection: a request does not wait.
  Future<void>? get pending => _selection?.future;

  /// True once the first selection is over, or when nothing announced one.
  bool get settled => _selection?.isCompleted ?? true;
}

final firstEndpointSelectionProvider = Provider<FirstEndpointSelection>(
  (ref) => FirstEndpointSelection(),
);
