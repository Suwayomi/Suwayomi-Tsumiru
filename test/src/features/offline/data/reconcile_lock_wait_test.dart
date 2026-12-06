// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

// The reconcile plans before waiting for the download lock. Whatever changes
// while it waits (here, a chapter opened in the reader) must still protect
// that chapter once the lock is held.

import 'dart:async';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/offline/data/background/background_download_controller.dart';
import 'package:tsumiru/src/features/offline/data/chapter_download_engine.dart';
import 'package:tsumiru/src/features/offline/data/offline_background_downloads.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/offline_download_coordinator.dart';
import 'package:tsumiru/src/features/offline/data/offline_download_manager.dart';
import 'package:tsumiru/src/features/offline/data/offline_download_providers.dart';
import 'package:tsumiru/src/features/offline/data/offline_paths.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/settings/presentation/downloads/data/delete_chapters_settings_repository.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';

import '../../../../helpers/fake_page_store.dart';
import '../../../../helpers/offline_test_db.dart';

/// Holds every caller at the lock until [release].
class _GatedOwnership extends BackgroundDownloadController {
  _GatedOwnership(super.ref);

  final waiting = Completer<void>();
  final _gate = Completer<void>();

  void release() => _gate.complete();

  @override
  Future<T> withOwnership<T>(Future<T> Function() action) async {
    if (!waiting.isCompleted) waiting.complete();
    await _gate.future;
    return action();
  }

  @override
  Future<void> onRemoved(int chapterId) async {}

  @override
  Future<void> recordChapterDeleted(int chapterId, int generation) async {}
}

void main() {
  late OfflineDatabase db;
  final store = FakePageStore();

  setUp(() async {
    OfflineDownloadCoordinator.resetSharedStateForTest();
    db = testOfflineDatabase();
    await db.upsertMangaMetadata(
      id: 1,
      title: 'Manga',
      updatedAt: DateTime(2026),
    );
    await db
        .into(db.offlineChapters)
        .insert(
          OfflineChaptersCompanion.insert(
            id: const Value(10),
            mangaId: 1,
            name: 'c10',
            chapterIndex: 10,
            updatedAt: DateTime(2026),
            isRead: const Value(true),
            deviceState: const Value(OfflineDeviceState.downloaded),
          ),
        );
    // The GraphQL client listens for network changes; tests have no plugin.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockStreamHandler(
          const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
          MockStreamHandler.inline(onListen: (_, _) {}),
        );
  });
  tearDown(() => db.close());

  Future<WidgetRef> harness(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    late WidgetRef captured;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          offlineEnabledProvider.overrideWithValue(true),
          offlineActiveProvider.overrideWithValue(true),
          offlineServerAccessProvider.overrideWithValue(true),
          offlineDatabaseProvider.overrideWithValue(db),
          offlinePathsProvider.overrideWithValue(const OfflinePaths('/tmp/x')),
          offlinePageStoreProvider.overrideWithValue(store),
          offlineDownloadCoordinatorProvider.overrideWithValue(
            OfflineDownloadCoordinator(
              db: db,
              engine: ChapterDownloadEngine(
                fetchPage: (_) async => throw UnimplementedError(),
                writePage: store,
                refreshAuth: () async => false,
              ),
              store: store,
              resolvePages: (_) async => const [],
            ),
          ),
          offlineDownloadManagerProvider.overrideWithValue(
            OfflineDownloadManager(
              db: db,
              store: store,
              fetchPageUrls: (_) async => const [],
              fetchBytes: (_) async => throw UnimplementedError(),
            ),
          ),
          downloadStarterProvider.overrideWithValue(
            ({bool userInitiated = false}) async {},
          ),
          localDeleteSettingsProvider.overrideWithValue(
            const DeleteChaptersSettings(deleteWhileReading: 1),
          ),
          backgroundDownloadControllerProvider.overrideWith(
            _GatedOwnership.new,
          ),
        ],
        child: Consumer(
          builder: (_, ref, _) {
            captured = ref;
            return const SizedBox();
          },
        ),
      ),
    );
    return captured;
  }

  Future<OfflineDeviceState> reconcileWhileWaiting(
    WidgetTester tester, {
    required bool openInReader,
    bool atLaunch = false,
  }) async {
    final ref = await harness(tester);
    return (await tester.runAsync(() async {
      // Built here so its completers belong to the real async zone.
      final lock =
          ref.read(backgroundDownloadControllerProvider) as _GatedOwnership;
      final Future<void> running;
      if (atLaunch) {
        // Keeping only unread chapters plans to evict the read chapter 10.
        await db.setKeepRule(1, OfflineKeepRule.allUnread, 0);
        running = reconcileAllAtLaunch(
          ProviderScope.containerOf(ref.context, listen: false),
        );
      } else {
        // Read on the server: delete-while-reading plans to evict chapter 10.
        running = reconcileMangaWidget(ref, 1, newlyReadChapterIds: {10});
      }
      await Future.any([
        lock.waiting.future,
        running,
      ]).timeout(const Duration(seconds: 10));
      expect(
        lock.waiting.isCompleted,
        isTrue,
        reason: 'the plan must find work and wait for the lock',
      );
      if (openInReader) {
        ref.read(sessionReadChaptersProvider.notifier).record(10);
      }
      lock.release();
      await running;
      return (await db.chapterById(10))!.deviceState;
    }))!;
  }

  testWidgets('a chapter read elsewhere is evicted once the lock is held', (
    tester,
  ) async {
    expect(
      await reconcileWhileWaiting(tester, openInReader: false),
      OfflineDeviceState.none,
    );
  });

  testWidgets(
    'a chapter opened while the reconcile waits for the lock is kept',
    (tester) async {
      expect(
        await reconcileWhileWaiting(tester, openInReader: true),
        OfflineDeviceState.downloaded,
        reason: 'the locked reconcile must read the session protection again',
      );
    },
  );

  testWidgets('the launch reconcile evicts by rule once the lock is held', (
    tester,
  ) async {
    expect(
      await reconcileWhileWaiting(tester, openInReader: false, atLaunch: true),
      OfflineDeviceState.none,
    );
  });

  testWidgets(
    'a chapter opened while the launch reconcile waits for the lock is kept',
    (tester) async {
      expect(
        await reconcileWhileWaiting(tester, openInReader: true, atLaunch: true),
        OfflineDeviceState.downloaded,
      );
    },
  );
}
