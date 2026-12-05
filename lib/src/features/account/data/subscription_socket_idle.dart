// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../global_providers/global_providers.dart';
import '../../../utils/crash/diagnostics.dart';
import '../../manga_book/data/updates/updates_repository.dart';
import '../../manga_book/presentation/downloads/controller/downloads_controller.dart';

/// Pauses the subscription socket once nothing needs it.
///
/// In the foreground the screens show its updates, so it stays open. In the
/// background only two of its events are used: the end of a library update,
/// which starts the keep-rule catch-up, and the server download queue
/// emptying, which pulls the chapters the server fetched. The socket stays
/// open while either is pending and pauses, after [grace], once both are
/// done; it resumes when the app comes back. An update that runs while it
/// is paused is left to the background worker's next catch-up.
class SubscriptionSocketIdle {
  SubscriptionSocketIdle(
    this.container, {
    this.grace = const Duration(seconds: 30),
    @visibleForTesting AppLifecycleState? initialState,
  }) : _foreground = _isForeground(
         initialState ?? WidgetsBinding.instance.lifecycleState,
       );

  final ProviderContainer container;
  final Duration grace;
  final _subscriptions = <ProviderSubscription<Object?>>[];
  AppLifecycleListener? _lifecycle;
  Timer? _timer;
  bool _foreground;
  bool _paused = false;

  static bool _isForeground(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  void start() {
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = _isForeground(state);
        _evaluate();
      },
    );
    _subscriptions
      ..add(
        container.listen(updateRunningSocketProvider, (_, _) => _evaluate()),
      )
      ..add(container.listen(downloadsMapProvider, (_, _) => _evaluate()));
    _evaluate();
  }

  /// A library update the catch-up waits for, or server downloads to pull.
  bool get _pending =>
      (container.read(updateRunningSocketProvider).value ?? false) ||
      container.read(downloadsMapProvider).isNotEmpty;

  void _evaluate() {
    if (_foreground || _pending) {
      _timer?.cancel();
      _timer = null;
      if (_paused) {
        _paused = false;
        _log('resumed reason=${_foreground ? 'foreground' : 'pending'}');
        container.read(subscriptionSocketPauseProvider).resume();
      }
      return;
    }
    if (_paused || _timer != null) return;
    _timer = Timer(grace, () {
      _timer = null;
      if (_foreground || _pending || _paused) return;
      _paused = true;
      _log('paused reason=background-idle');
      // Held across client rebuilds, such as a LAN/external switch.
      container.read(subscriptionSocketPauseProvider).pause();
    });
  }

  void _log(String event) =>
      recordDiagnostic('[${DateTime.now().toIso8601String()}] ws: $event\n');

  void dispose() {
    _timer?.cancel();
    _lifecycle?.dispose();
    for (final subscription in _subscriptions) {
      subscription.close();
    }
    _subscriptions.clear();
  }
}
