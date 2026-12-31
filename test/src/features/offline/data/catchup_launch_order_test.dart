// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// At launch, one catch-up pass waits for the screen on display. It holds the
// download service meanwhile, and every other trigger joins it.

import 'dart:async';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/manga_book/data/manga_book/manga_book_repository.dart';
import 'package:tsumiru/src/features/manga_book/data/updates/updates_repository.dart';
import 'package:tsumiru/src/features/manga_book/domain/chapter/chapter_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/downloads/downloads_model.dart';
import 'package:tsumiru/src/features/manga_book/domain/updates/updates_filter.dart';
import 'package:tsumiru/src/features/manga_book/presentation/downloads/controller/downloads_controller.dart';
import 'package:tsumiru/src/features/offline/data/background/background_download_controller_shim.dart';
import 'package:tsumiru/src/features/offline/data/offline_chapter_catchup.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/offline_download_providers.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/utils/network/first_screen_load.dart';
import '../../../../helpers/offline_test_db.dart';

/// Requests of the passes, in the order they were sent.
final _asked = <String>[];

class _Session extends AuthCredentialsStore {
  @override
  Future<AuthCredentialsState> build() async => const AuthCredentialsState();
}

class _Updates extends Fake implements UpdatesRepository {
  /// Keeps a pass running until completed.
  Completer<void>? gate;

  @override
  Future<UpdatesPage?> getRecentChaptersPage({
    int pageNo = 0,
    UpdatesFilter filter = kNoUpdatesFilter,
  }) async {
    _asked.add('scan');
    await gate?.future;
    return (nodes: const <ChapterWithMangaDto>[], hasNextPage: false);
  }
}

class _Series extends Fake implements MangaBookRepository {
  @override
  Future<List<ChapterDto>?> getStoredChapterList(int mangaId) async {
    _asked.add('chapters $mangaId');
    return null;
  }
}

class _Service extends Fake implements BackgroundDownloadController {
  int holds = 0;

  @override
  Future<void Function()> holdWhenServiceIdle({
    required String reason,
    bool Function()? keepWaiting,
  }) async {
    holds++;
    return () => holds--;
  }
}

class _Download extends Fake implements DownloadDto {}

class _Queue extends DownloadsMap {
  @override
  Map<int, DownloadDto> build() => {1: _Download()};
  void drain() => state = {};
}

final _updating = NotifierProvider<_Updating, bool>(_Updating.new);

class _Updating extends Notifier<bool> {
  @override
  bool build() => true;
  void end() => state = false;
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 100));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const series = 7;
  late ProviderContainer container;
  late _Service service;
  late _Updates updates;

  void answerScreen() =>
      container.read(firstScreenLoadProvider).answered(StartScreen.library);
  void drainQueue() =>
      (container.read(downloadsMapProvider.notifier) as _Queue).drain();

  setUp(() async {
    _asked.clear();
    resetChapterCatchUpStateForTest();
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = testOfflineDatabase();
    addTearDown(db.close);
    await db
        .into(db.offlineMangas)
        .insert(
          OfflineMangasCompanion.insert(
            id: const Value(series),
            title: 'Kept series',
            updatedAt: DateTime(2026),
            keepRule: const Value(OfflineKeepRule.all),
          ),
        );
    service = _Service();
    updates = _Updates();
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        authCredentialsStoreProvider.overrideWith(_Session.new),
        authTypeKeyProvider.overrideWithValue(AuthType.none),
        settledAccountAccessProvider.overrideWithValue(
          AccountAccess(capability: AccountCapability.unsupported),
        ),
        offlineActiveProvider.overrideWithValue(true),
        offlineServerAccessProvider.overrideWithValue(true),
        offlineDatabaseProvider.overrideWithValue(db),
        offlineSyncProvider.overrideWithValue(null),
        backgroundDownloadControllerProvider.overrideWithValue(service),
        updatesRepositoryProvider.overrideWithValue(updates),
        mangaBookRepositoryProvider.overrideWithValue(_Series()),
        downloadStarterProvider.overrideWithValue(
          ({bool userInitiated = false}) async {},
        ),
        updateRunningSocketProvider.overrideWith(
          (ref) => AsyncData(ref.watch(_updating)),
        ),
        downloadsMapProvider.overrideWith(_Queue.new),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(detachChapterCatchUp);
    await container.read(authCredentialsStoreProvider.future);
    container.read(firstScreenLoadProvider).shown(StartScreen.library);
  });

  test('holds the download service from the start of the launch', () async {
    initChapterCatchUp(container);
    expect(service.holds, 1);
    await _settle();
    expect(service.holds, 1);
    expect(_asked, isEmpty);

    answerScreen();
    await _settle();
    expect(_asked, contains('scan'));
    expect(service.holds, 0);
  });

  test('the resume steps and an ending update join the launch pass', () async {
    initChapterCatchUp(container);
    // They follow the launch steps, except on Android, and must not wait.
    await runKeepRuleCatchUp(container);
    container.read(_updating.notifier).end();
    await _settle();
    expect(_asked, isEmpty);

    answerScreen();
    await _settle();
    expect(_asked, ['scan']);
  });

  test('a queue that empties during the launch pass is pulled', () async {
    initChapterCatchUp(container);
    seedAwaitingServerDownloadsForTest([series]);
    updates.gate = Completer();
    answerScreen();
    await _settle();
    expect(_asked, ['scan']);

    drainQueue();
    await _settle();
    updates.gate!.complete();
    await _settle();
    expect(_asked, ['scan', 'chapters $series', 'chapters $series']);
  });

  test('a detach ends the wait and lets the service go', () async {
    initChapterCatchUp(container);
    await _settle();
    expect(catchUpNeedsSocket, isTrue);

    detachChapterCatchUp();
    await _settle();
    expect(catchUpNeedsSocket, isFalse);
    expect(service.holds, 0);

    answerScreen();
    await _settle();
    expect(_asked, isEmpty);
  });

  test('a new launch does not join the pass a detach cancelled', () async {
    initChapterCatchUp(container);
    initChapterCatchUp(container);
    answerScreen();
    await _settle();
    expect(_asked, ['scan']);
    expect(service.holds, 0);
  });

  test('later passes start at once', () async {
    initChapterCatchUp(container);
    answerScreen();
    await _settle();
    _asked.clear();

    container.read(_updating.notifier).end();
    await _settle();
    expect(_asked, contains('scan'));
  });
}
