// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/domain/account_binding.dart';
import 'package:tsumiru/src/features/account/domain/server_account_origin.dart';
import 'package:tsumiru/src/features/notifications/data/background/notification_background_client.dart';
import 'package:tsumiru/src/features/notifications/data/notification_state_store.dart';
import 'package:tsumiru/src/features/notifications/domain/new_chapter_detection.dart';

const _endpoint = NotificationEndpoint(baseUrl: 'https://server', addPort: false);

NotificationWorkerConfig _config({
  required String fingerprint,
  String? detectionKey,
}) => NotificationWorkerConfig(
  serverId: 'https://server|-',
  endpoint: _endpoint,
  newChaptersEnabled: true,
  includedCategoryIds: const {},
  excludedCategoryIds: const {},
  hideContent: false,
  sessionFingerprint: fingerprint,
  detectionKey: detectionKey,
);

String? _key(String account, {String? catalog = 'catalog'}) =>
    notificationDetectionKey(
      origin: serverAccountOrigin(
        mode: AuthType.uiLogin,
        configuredServer: 'https://manga.example.com',
        username: account,
        binding: AccountBinding(
          address: 'https://manga.example.com',
          username: account,
          userId: account.codeUnits.first,
          catalogId: 'catalog',
        ),
      ),
      catalogServerId: catalog,
    );

void main() {
  late NotificationStateStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = NotificationStateStore(await SharedPreferences.getInstance());
  });

  group('new-chapter cursor', () {
    test('a new session of the same account keeps it', () async {
      // Launches and LAN/external switches change the session fingerprint.
      final before = _config(fingerprint: 'session-1', detectionKey: _key('ann'));
      await store.writeWatermark(before, const NewChapterWatermark(fetchedAt: 42));

      final after = _config(fingerprint: 'session-2', detectionKey: _key('ann'));
      expect(store.readWatermark(after).fetchedAt, 42);
    });

    test('another account or server starts from scratch', () async {
      final ann = _config(fingerprint: 'session-1', detectionKey: _key('ann'));
      await store.writeWatermark(ann, const NewChapterWatermark(fetchedAt: 42));

      final bob = _config(fingerprint: 'session-2', detectionKey: _key('bob'));
      expect(store.readWatermark(bob).fetchedAt, 0);

      final reinstalled = _config(
        fingerprint: 'session-3',
        detectionKey: _key('ann', catalog: 'catalog-after-reinstall'),
      );
      expect(store.readWatermark(reinstalled).fetchedAt, 0);
    });

    test('cursors written before detection keys keep the old rule', () async {
      final legacy = _config(fingerprint: 'session-1');
      await store.writeWatermark(legacy, const NewChapterWatermark(fetchedAt: 7));

      expect(store.readWatermark(legacy).fetchedAt, 7);
      final next = _config(fingerprint: 'session-2', detectionKey: _key('ann'));
      expect(store.readWatermark(next).fetchedAt, 0);
    });
  });

  test('a pending batch follows its account across sessions', () {
    final outbox = NotificationOutbox(
      pending: const [],
      nextWatermark: const NewChapterWatermark(fetchedAt: 9),
      sessionFingerprint: 'session-1',
      detectionKey: _key('ann'),
    );
    final roundTrip = NotificationOutbox.fromJson(outbox.toJson());
    expect(
      roundTrip.matchesConfig(
        _config(fingerprint: 'session-2', detectionKey: _key('ann')),
      ),
      isTrue,
    );
    expect(
      roundTrip.matchesConfig(
        _config(fingerprint: 'session-2', detectionKey: _key('bob')),
      ),
      isFalse,
    );
  });

  test('a handover clears the session but keeps detection state', () async {
    final config = _config(fingerprint: 'session-1', detectionKey: _key('ann'));
    await store.writeConfig(config);
    await store.writeWatermark(config, const NewChapterWatermark(fetchedAt: 5));
    await store.writeOutbox(
      NotificationOutbox(
        pending: const [],
        nextWatermark: const NewChapterWatermark(fetchedAt: 6),
        sessionFingerprint: 'session-1',
        detectionKey: _key('ann'),
      ),
    );

    await store.clearSessionKeepingDetection();
    expect(store.readConfig(), isNull);
    expect(store.readWatermark(config).fetchedAt, 5);
    expect(store.readOutbox(), isNotNull);

    await store.clearSession();
    expect(store.readWatermark(config).fetchedAt, 0);
    expect(store.readOutbox(), isNull);
  });

  test('a handover asks the next sync for a catch-up check', () async {
    final config = _config(fingerprint: 'session-1', detectionKey: _key('ann'));
    await store.writeWatermark(config, const NewChapterWatermark(fetchedAt: 5));
    expect(store.cursorFingerprint, 'session-1');
    expect(store.catchUpPending, isFalse);

    await store.clearSessionKeepingDetection();
    expect(store.catchUpPending, isTrue);
    await store.clearCatchUp();
    expect(store.catchUpPending, isFalse);

    // A real identity change starts over and owes no catch-up.
    await store.clearSessionKeepingDetection();
    await store.clearSession();
    expect(store.catchUpPending, isFalse);
  });

  test('the config persists its detection key', () {
    final config = _config(fingerprint: 'session-1', detectionKey: _key('ann'));
    expect(
      NotificationWorkerConfig.fromJson(config.toJson()).detectionKey,
      _key('ann'),
    );
  });

  group('detection key', () {
    test('is null without a reliable identity', () {
      expect(
        notificationDetectionKey(origin: null, catalogServerId: 'catalog'),
        isNull,
      );
      expect(
        serverAccountOrigin(
          mode: AuthType.basic,
          configuredServer: 'https://manga.example.com',
          username: '',
        ),
        isNull,
      );
    });
  });
}
