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
import '../../../utils/network/first_screen_load.dart';
import '../../manga_book/data/updates/updates_repository.dart';
import '../../manga_book/domain/downloads/downloads_model.dart';
import '../../manga_book/presentation/downloads/controller/downloads_controller.dart';
import '../../offline/data/offline_awaiting_server_downloads.dart';
import '../../offline/data/offline_chapter_catchup.dart';

/// Pauses the subscription socket once nothing needs it.
///
/// In the foreground the screens show its updates, so it stays open. In the
/// background only two of its events are used: the end of a library update,
/// which starts the keep-rule catch-up, and the server download queue
/// emptying, which pulls the chapters the server fetched. The socket stays
/// open while a library update or server downloads run, while a catch-up
/// waits or runs, and while chapters wait for the server to download them;
/// it pauses, after [grace], once all are done. When the app comes back
/// after a pause, it resumes and runs a catch-up, which picks up what the
/// paused socket missed and waits for running downloads instead of
/// interrupting them.
class SubscriptionSocketIdle {
  SubscriptionSocketIdle(
    this.container, {
    this.grace = const Duration(seconds: 30),
    @visibleForTesting AppLifecycleState? initialState,
    @visibleForTesting Listenable? catchUpActivity,
    @visibleForTesting bool Function()? catchUpPending,
    required Future<void> Function() runCatchUp,
  }) : _foreground = _isForeground(
         initialState ?? WidgetsBinding.instance.lifecycleState,
       ),
       _catchUpActivity = catchUpActivity ?? offlineCatchUpActivity,
       _catchUpPending = catchUpPending ?? (() => catchUpNeedsSocket),
       _runCatchUp = runCatchUp;

  final ProviderContainer container;
  final Duration grace;
  final Listenable _catchUpActivity;
  final bool Function() _catchUpPending;
  final Future<void> Function() _runCatchUp;
  final _subscriptions = <ProviderSubscription<Object?>>[];
  AppLifecycleListener? _lifecycle;
  Timer? _timer;
  bool _foreground;
  bool _paused = false;
  bool _disposed = false;

  /// Set by a pause and kept until the app comes back, even if pending work
  /// resumes the socket in the background first: the events it missed while
  /// paused, such as a library update that ended meanwhile, would have
  /// started a catch-up.
  bool _catchUpOwed = false;

  static bool _isForeground(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  void start() {
    // A retained session replaces this object on the same container: take
    // over a pause the previous one left, so a return to the app resumes it.
    _paused = container.read(subscriptionSocketPauseProvider).paused;
    _catchUpOwed |= _paused;
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        _foreground = _isForeground(state);
        _evaluate();
      },
    );
    _subscriptions.add(
      container.listen(updateRunningSocketProvider, (_, _) => _evaluate()),
    );
    // Watching the server queue asks for it, and only a backgrounded app needs
    // it here: the screen on display goes first. [_pending] reads it anyway.
    unawaited(
      container.read(firstScreenLoadProvider).wait().then((_) {
        if (_disposed) return;
        _subscriptions
          ..add(container.listen(downloadsMapProvider, (_, _) => _evaluate()))
          ..add(
            container.listen(downloaderRunStateProvider, (_, _) => _evaluate()),
          );
        _evaluate();
      }),
    );
    _catchUpActivity.addListener(_evaluate);
    _evaluate();
  }

  /// Work that needs the socket's events: a library update the catch-up
  /// waits for, server downloads to pull, or a catch-up waiting, running or
  /// with chapters left to pull.
  bool get _pending =>
      (container.read(updateRunningSocketProvider).value ?? false) ||
      serverDownloadsMoving(
        container.read(downloadsMapProvider).values.map((d) => d.state),
        container.read(downloaderRunStateProvider),
      ) ||
      _catchUpPending();

  void _evaluate() {
    if (_foreground || _pending) {
      _timer?.cancel();
      _timer = null;
      if (_paused) {
        _paused = false;
        _log('resumed reason=${_foreground ? 'foreground' : 'pending'}');
        container.read(subscriptionSocketPauseProvider).resume();
      }
      if (_foreground && _catchUpOwed) {
        _catchUpOwed = false;
        unawaited(Future(_runCatchUp).catchError((Object _) {}));
      }
      return;
    }
    if (_paused || _timer != null) return;
    _timer = Timer(grace, () {
      _timer = null;
      if (_foreground || _pending || _paused) return;
      _paused = true;
      _catchUpOwed = true;
      _log('paused reason=background-idle');
      // Held across client rebuilds, such as a LAN/external switch.
      container.read(subscriptionSocketPauseProvider).pause();
    });
  }

  /// Whether the server queue will still change by itself: a chapter queued
  /// or downloading, and a downloader not stopped (unknown counts as
  /// running). Failed chapters stay in the queue until someone retries or
  /// removes them, and a stopped downloader moves nothing.
  @visibleForTesting
  static bool serverDownloadsMoving(
    Iterable<DownloadState> states,
    DownloaderState? downloader,
  ) =>
      downloader != DownloaderState.STOPPED &&
      states.any(
        (s) => s == DownloadState.QUEUED || s == DownloadState.DOWNLOADING,
      );

  void _log(String event) =>
      recordDiagnostic('[${DateTime.now().toIso8601String()}] ws: $event\n');

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _lifecycle?.dispose();
    _catchUpActivity.removeListener(_evaluate);
    for (final subscription in _subscriptions) {
      subscription.close();
    }
    _subscriptions.clear();
  }
}
