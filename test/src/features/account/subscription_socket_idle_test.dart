// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:tsumiru/src/features/account/data/subscription_socket_idle.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/downloads/downloads_model.dart';
import 'package:tsumiru/src/features/manga_book/presentation/downloads/controller/downloads_controller.dart';
import 'package:tsumiru/src/features/offline/data/offline_chapter_catchup.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/utils/network/subscription_socket_pause.dart';

final _running = NotifierProvider<_Running, AsyncValue<bool?>>(_Running.new);

class _Running extends Notifier<AsyncValue<bool?>> {
  @override
  AsyncValue<bool?> build() => const AsyncData(false);
  void set(bool value) => state = AsyncData(value);
}

class _RecordingPause extends SubscriptionSocketPause {
  final calls = <String>[];
  @override
  void pause() {
    calls.add('pause');
    super.pause();
  }

  @override
  void resume() {
    calls.add('resume');
    super.resume();
  }
}

class _CatchUp extends ChangeNotifier {
  bool _pending = false;
  int runs = 0;

  bool get pending => _pending;
  set pending(bool value) {
    _pending = value;
    notifyListeners();
  }

  void reset() {
    _pending = false;
    runs = 0;
  }
}

class _NoServerDownloads extends DownloadsMap {
  @override
  Map<int, Never> build() => const {};
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late ProviderContainer container;
  late _RecordingPause pause;
  const grace = Duration(milliseconds: 20);

  setUp(() {
    pause = _RecordingPause();
    container = ProviderContainer(
      overrides: [
        subscriptionSocketPauseProvider.overrideWithValue(pause),
        updateRunningSocketProvider.overrideWith((ref) => ref.watch(_running)),
        downloadsMapProvider.overrideWith(_NoServerDownloads.new),
        downloaderRunStateProvider.overrideWithValue(null),
        graphQlSubscriptionClientProvider.overrideWithValue(
          GraphQLClient(
            link: Link.function((request, [forward]) => const Stream.empty()),
            cache: GraphQLCache(),
          ),
        ),
      ],
    );
  });
  tearDown(() {
    container.dispose();
    pause.dispose();
  });

  Future<void> settle() => Future<void>.delayed(grace * 3);

  final catchUp = _CatchUp();
  setUp(catchUp.reset);

  SubscriptionSocketIdle started(AppLifecycleState state) {
    final idle = SubscriptionSocketIdle(
      container,
      grace: grace,
      initialState: state,
      catchUpActivity: catchUp,
      catchUpPending: () => catchUp.pending,
      runCatchUp: () async => catchUp.runs++,
    )..start();
    addTearDown(idle.dispose);
    return idle;
  }

  test('the foreground keeps the socket open', () async {
    started(AppLifecycleState.resumed);
    await settle();
    expect(pause.calls, isEmpty);
  });

  test('an idle background pauses it, and coming back resumes it', () async {
    started(AppLifecycleState.paused);
    await settle();
    expect(pause.calls, ['pause']);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await settle();
    expect(pause.calls, ['pause', 'resume']);
    expect(catchUp.runs, 1, reason: 'a catch-up picks up what it missed');
  });

  test('coming back without a pause runs no catch-up', () async {
    // The previous test left the app resumed.
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    started(AppLifecycleState.paused);
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    await settle();
    expect(pause.calls, isEmpty);
    expect(catchUp.runs, 0);
  });

  test('a waiting or running catch-up keeps it open until it ends', () async {
    catchUp.pending = true;
    started(AppLifecycleState.paused);
    await settle();
    expect(pause.calls, isEmpty);

    catchUp.pending = false;
    await settle();
    expect(pause.calls, ['pause']);
  });

  test('chapters awaiting server downloads keep it open', () async {
    seedAwaitingServerDownloadsForTest([7]);
    addTearDown(resetChapterCatchUpStateForTest);
    final idle = SubscriptionSocketIdle(
      container,
      grace: grace,
      initialState: AppLifecycleState.paused,
      runCatchUp: () async {},
    )..start();
    addTearDown(idle.dispose);
    await settle();
    expect(pause.calls, isEmpty);

    // Pulled: the obligation is gone.
    resetChapterCatchUpStateForTest();
    await settle();
    expect(pause.calls, ['pause']);
  });

  test('catch-up work starting in a paused background resumes it', () async {
    started(AppLifecycleState.paused);
    await settle();
    expect(pause.calls, ['pause']);

    catchUp.pending = true;
    await settle();
    expect(pause.calls, ['pause', 'resume']);
    expect(catchUp.runs, 0, reason: 'only a return to the app runs one');
  });

  test('a pause resumed in the background still catches up on the return '
      'to the app', () async {
    // Earlier tests left the app resumed.
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    started(AppLifecycleState.paused);
    await settle();
    expect(pause.calls, ['pause']);

    catchUp.pending = true;
    await settle();
    catchUp.pending = false;
    expect(pause.calls, ['pause', 'resume']);
    expect(catchUp.runs, 0);

    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    await settle();
    expect(
      catchUp.runs,
      1,
      reason: 'events the paused socket missed are still unseen',
    );

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    await settle();
    expect(catchUp.runs, 1, reason: 'a return without a pause owes nothing');
  });

  test('a running library update keeps it open until it ends', () async {
    container.read(_running.notifier).set(true);
    started(AppLifecycleState.paused);
    await settle();
    expect(pause.calls, isEmpty);

    container.read(_running.notifier).set(false);
    await settle();
    expect(pause.calls, ['pause']);
  });

  test('a session retained while paused resumes on the return to the '
      'app', () async {
    // Earlier tests left the app resumed.
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    final previous = SubscriptionSocketIdle(
      container,
      grace: grace,
      initialState: AppLifecycleState.paused,
      catchUpActivity: catchUp,
      catchUpPending: () => catchUp.pending,
      runCatchUp: () async {},
    )..start();
    await settle();
    expect(pause.calls, ['pause']);

    // retainSession replaces the startup, and its idle, on the same container.
    previous.dispose();
    started(AppLifecycleState.paused);
    await settle();
    expect(pause.calls, ['pause']);

    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      binding.handleAppLifecycleStateChanged(state);
    }
    await settle();
    expect(pause.calls, ['pause', 'resume']);
    expect(catchUp.runs, 1, reason: 'the previous pause still owes one');
  });

  test('only a queue the server is working through counts as pending', () {
    bool moving(List<DownloadState> states, [DownloaderState? downloader]) =>
        SubscriptionSocketIdle.serverDownloadsMoving(states, downloader);
    expect(moving([DownloadState.QUEUED]), isTrue);
    expect(moving([DownloadState.ERROR, DownloadState.DOWNLOADING]), isTrue);
    expect(moving([DownloadState.QUEUED], DownloaderState.STARTED), isTrue);
    expect(moving([DownloadState.ERROR]), isFalse, reason: 'failed, idle');
    expect(moving([]), isFalse);
    expect(
      moving([DownloadState.QUEUED], DownloaderState.STOPPED),
      isFalse,
      reason: 'a stopped downloader moves nothing',
    );
  });
}
