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
import 'package:tsumiru/src/features/manga_book/presentation/downloads/controller/downloads_controller.dart';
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

  SubscriptionSocketIdle started(AppLifecycleState state) {
    final idle = SubscriptionSocketIdle(
      container,
      grace: grace,
      initialState: state,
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
}
