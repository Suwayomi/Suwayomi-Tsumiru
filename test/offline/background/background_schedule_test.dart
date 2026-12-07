import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/app_distribution.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/notifications/controller/notifications_controller.dart';
import 'package:tsumiru/src/features/notifications/data/background/notification_background_client.dart';
import 'package:tsumiru/src/features/notifications/data/background/notification_background_entry.dart';
import 'package:tsumiru/src/features/notifications/data/local_notification_service.dart';
import 'package:tsumiru/src/features/notifications/data/notification_state_store.dart';
import 'package:tsumiru/src/features/offline/data/background/background_schedule.dart';
import 'package:tsumiru/src/features/offline/data/background/catchup_spec_writer.dart';
import 'package:tsumiru/src/features/offline/data/background/catchup_work_spec.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/offline_paths.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:workmanager/workmanager.dart';

import '../../helpers/offline_test_db.dart';

class _SupportDirectory extends PathProviderPlatform {
  _SupportDirectory(this.path);
  final String path;

  @override
  Future<String?> getApplicationSupportPath() async => path;
}

class _Schedule extends WorkmanagerPlatform {
  final registrations = <Constraints>[];
  final cancellations = <String>[];
  bool refuseRegistration = false;

  @override
  Future<void> registerPeriodicTask(
    String uniqueName,
    String taskName, {
    Duration? frequency,
    Duration? flexInterval,
    Map<String, dynamic>? inputData,
    Duration? initialDelay,
    Constraints? constraints,
    ExistingPeriodicWorkPolicy? existingWorkPolicy,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    String? tag,
    ForegroundServiceConfig? foregroundServiceConfig,
  }) async {
    expect(uniqueName, kNewChapterPeriodicName);
    expect(taskName, kNewChapterCheckTask);
    expect(existingWorkPolicy, ExistingPeriodicWorkPolicy.update);
    registrations.add(constraints!);
    if (refuseRegistration) throw StateError('Scheduler unavailable');
  }

  final oneOffRegistrations = <({String name, Duration? initialDelay})>[];

  @override
  Future<void> registerOneOffTask(
    String uniqueName,
    String taskName, {
    String? tag,
    ExistingWorkPolicy? existingWorkPolicy,
    Duration? initialDelay,
    Constraints? constraints,
    BackoffPolicy? backoffPolicy,
    Duration? backoffPolicyDelay,
    OutOfQuotaPolicy? outOfQuotaPolicy,
    Map<String, dynamic>? inputData,
    ForegroundServiceConfig? foregroundServiceConfig,
    bool expedited = false,
  }) async {
    oneOffRegistrations.add((name: uniqueName, initialDelay: initialDelay));
  }

  @override
  Future<void> cancelByUniqueName(String uniqueName) async {
    cancellations.add(uniqueName);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late Directory support;
  late OfflinePaths paths;
  late OfflineDatabase db;
  late ProviderContainer container;
  late _Schedule schedule;
  late PathProviderPlatform previousPaths;
  late WorkmanagerPlatform previousSchedule;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'Tsumiru',
      packageName: 'io.github.aaronbamblett.tsumiru',
      version: '1.1.5',
      buildNumber: '1',
      buildSignature: '',
    );
    Workmanager();
    previousSchedule = WorkmanagerPlatform.instance;
    schedule = _Schedule();
    WorkmanagerPlatform.instance = schedule;
    previousPaths = PathProviderPlatform.instance;
    support = await Directory.systemTemp.createTemp('background-schedule-test');
    paths = OfflinePaths('${support.path}/offline');
    PathProviderPlatform.instance = _SupportDirectory(support.path);
    SharedPreferences.setMockInitialValues({
      DBKeys.offlineCatalogServerId.name: 'catalog',
      DBKeys.offlineLastServerId.name: 'catalog',
      DBKeys.offlineLastServerAddress.name: 'https://server.test:443',
      DBKeys.serverUrl.name: 'https://server.test',
      DBKeys.serverPortToggle.name: false,
      DBKeys.notificationsNewChaptersEnabled.name: false,
      DBKeys.notificationsAppUpdatesEnabled.name: false,
      DBKeys.notificationsExtensionUpdatesEnabled.name: false,
      DBKeys.downloadOnlyOverWifi.name: false,
    });
    prefs = await SharedPreferences.getInstance();
    await CatchupStateStore(prefs).setEnabled(false);
    await CatchupStateStore(prefs).setDownloadEnabled(false);
    db = testOfflineDatabase();
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        offlineDatabaseProvider.overrideWithValue(db),
        offlinePathsProvider.overrideWithValue(paths),
        offlineEnabledProvider.overrideWith((ref) => true),
        offlineActiveProvider.overrideWith((ref) => true),
      ],
    );
    await db.upsertMangaMetadata(
      id: 1,
      title: 'Queued manga',
      updatedAt: DateTime(2026),
    );
    await db.upsertChapterMetadata(
      id: 5,
      mangaId: 1,
      name: 'Queued chapter',
      chapterIndex: 0,
      isRead: false,
      lastPageRead: 0,
      isBookmarked: false,
      serverIsDownloaded: true,
      pageCount: 2,
      updatedAt: DateTime(2026),
    );
    await db.setChapterDeviceState(5, OfflineDeviceState.queued);
  });

  tearDown(() async {
    container.dispose();
    await db.close();
    PathProviderPlatform.instance = previousPaths;
    WorkmanagerPlatform.instance = previousSchedule;
  });

  Future<void> config({bool notices = false, bool charging = false}) =>
      NotificationStateStore(prefs).writeConfig(
        NotificationWorkerConfig(
          serverId: 'https://server.test|-',
          endpoint: const NotificationEndpoint(
            baseUrl: 'https://server.test',
            addPort: false,
          ),
          newChaptersEnabled: notices,
          includedCategoryIds: const {},
          excludedCategoryIds: const {},
          hideContent: false,
          wifiOnly: true,
          chargingOnly: charging,
          catalogServerId: 'catalog',
          verifiedAddress: 'https://server.test:443',
        ),
      );

  String jwt(int expiry, String account) {
    final payload = base64Url
        .encode(utf8.encode(jsonEncode({'exp': expiry, 'sub': account})))
        .replaceAll('=', '');
    return 'eyJhbGciOiJub25lIn0.$payload.signature';
  }

  Future<void> login(String access, String refresh) async {
    await prefs.setInt(DBKeys.authType.name, AuthType.uiLogin.index);
    await container.read(authCredentialsStoreProvider.future);
    await container
        .read(authCredentialsStoreProvider.notifier)
        .saveUiLoginTokens(accessToken: access, refreshToken: refresh);
  }

  test(
    'notification identity survives sync but rejects a replacement login',
    () async {
      await login(jwt(2000000000, 'A'), 'refresh-A');
      final controller = container.read(notificationsControllerProvider);
      await controller.sync();
      final store = NotificationStateStore(prefs);
      final first = store.readTokenRecord()!;
      final owner = store.readConfig()!;
      final payload = NotificationPayload.chapter(
        mangaId: 1,
        chapterId: 5,
        chapterIds: [5],
        identityEpoch: owner.identityEpoch,
        catalogServerId: owner.catalogServerId,
        sessionFingerprint: owner.sessionFingerprint,
      );
      expect(controller.acceptsNotification(payload), isTrue);
      await controller.sync();
      expect(
        store.readTokenRecord()!.notificationSessionId,
        first.notificationSessionId,
      );
      await login(jwt(2000000000, 'B'), 'refresh-B');
      expect(controller.acceptsNotification(payload), isFalse);
      await controller.sync();
      expect(
        store.readTokenRecord()!.notificationSessionId,
        isNot(first.notificationSessionId),
      );
      expect(controller.acceptsNotification(payload), isFalse);
    },
  );

  test('sync adopts worker tokens once, then leaves the store alone', () async {
    await login(jwt(2000000000, 'A'), 'refresh-A');
    final controller = container.read(notificationsControllerProvider);
    await controller.sync();
    final store = NotificationStateStore(prefs);
    final published = store.readTokenRecord()!;
    // The worker refreshed in the background.
    final refreshedAccess = jwt(2000000100, 'A');
    await store.writeTokenRecord(
      published.copyWith(
        gen: published.gen + 1,
        accessToken: refreshedAccess,
        refreshToken: 'refresh-A2',
      ),
    );

    await controller.sync();
    final credentials = container.read(authCredentialsStoreProvider).value!;
    expect(credentials.uiAccessToken, refreshedAccess);
    expect(credentials.uiRefreshToken, 'refresh-A2');

    // Writing the same tokens again would notify every credentials listener,
    // the server identity among them, whose change publishes and syncs again.
    var emissions = 0;
    final sub = container.listen(
      authCredentialsStoreProvider,
      (_, _) => emissions++,
    );
    addTearDown(sub.close);
    await controller.sync();
    await controller.sync();
    expect(emissions, 0);
    expect(store.readTokenRecord()!.accessToken, refreshedAccess);
    expect(store.readTokenRecord()!.gen, published.gen + 1);
  });

  test(
    'the detection key survives a launch and a switch to the LAN address',
    () async {
      await prefs.setString(DBKeys.serverExternalUrl.name, 'https://server.test');
      await prefs.setString(DBKeys.serverLanUrl.name, 'http://192.168.1.10:4567');
      final controller = container.read(notificationsControllerProvider);
      await controller.sync();
      final store = NotificationStateStore(prefs);
      final first = store.readConfig()!;

      // A launch bumps the background identity epoch, then the LAN is picked.
      final controls = CatchupStateStore(prefs);
      await controls.setIdentityAuthorized(false);
      await controls.setIdentityAuthorized(true);
      await prefs.setString(DBKeys.serverUrl.name, 'http://192.168.1.10:4567');
      container.invalidate(serverUrlProvider);
      await controller.sync();
      final second = store.readConfig()!;

      expect(second.sessionFingerprint, isNot(first.sessionFingerprint));
      expect(second.detectionKey, isNotNull);
      expect(second.detectionKey, first.detectionKey);
    },
  );

  test('a switch to the LAN address keeps the worker config', () async {
    await prefs.setString(DBKeys.serverExternalUrl.name, 'https://server.test');
    await prefs.setString(DBKeys.serverLanUrl.name, 'http://192.168.1.10:4567');
    final controller = container.read(notificationsControllerProvider);
    await controller.sync();
    final store = NotificationStateStore(prefs);
    final first = store.readConfig()!;
    final token = store.readTokenRecord()!;

    await prefs.setString(DBKeys.serverUrl.name, 'http://192.168.1.10:4567');
    container.invalidate(serverUrlProvider);
    await controller.sync();
    final second = store.readConfig()!;

    expect(second.endpoint.baseUrl, 'https://server.test');
    expect(second.serverId, first.serverId);
    expect(second.sessionFingerprint, first.sessionFingerprint);
    expect(second.matchesToken(token), isTrue);
  });

  test('stale app-only config schedules only outside Play', () async {
    await config();
    final store = NotificationStateStore(prefs);
    await prefs.setString(
      'notif_worker_config',
      jsonEncode({...store.readConfig()!.toJson(), 'appUpdatesEnabled': true}),
    );
    await reconcileBackgroundSchedule();
    expect(schedule.registrations, hasLength(isGooglePlayBuild ? 0 : 1));
    expect(
      schedule.cancellations,
      isGooglePlayBuild ? [kNewChapterPeriodicName] : isEmpty,
    );
  });

  test('pausing cancels a queue-only schedule', () async {
    await config();
    await writeCatchupWorkSpec(container.read);
    await reconcileBackgroundSchedule();
    await prefs.setBool(DBKeys.offlineDownloadsPaused.name, true);
    await reconcileBackgroundSchedule();

    expect(schedule.registrations, hasLength(1));
    expect(schedule.cancellations, [kNewChapterPeriodicName]);
  });

  test('an unchanged schedule is not applied again', () async {
    await config();
    await writeCatchupWorkSpec(container.read);
    await reconcileBackgroundSchedule();
    await reconcileBackgroundSchedule();
    expect(schedule.registrations, hasLength(1));

    await config(notices: true, charging: true);
    await reconcileBackgroundSchedule();
    expect(
      schedule.registrations,
      hasLength(1),
      reason: 'download demand ignores charging, so nothing changed',
    );

    await prefs.setBool(DBKeys.offlineDownloadsPaused.name, true);
    await reconcileBackgroundSchedule();
    expect(schedule.registrations, hasLength(2));
    expect(schedule.registrations.last.requiresCharging, isTrue);
  });

  test('an unchanged spec is not written again', () async {
    final store = CatchupStateStore(prefs);
    var changes = <bool>[];
    await writeCatchupWorkSpec(container.read, onWrite: changes.add);
    await writeCatchupWorkSpec(container.read, onWrite: changes.add);
    expect(changes, [true, false]);

    changes = [];
    await db.setChapterDeviceState(5, OfflineDeviceState.downloaded);
    await writeCatchupWorkSpec(container.read, onWrite: changes.add);
    expect(changes, [true]);
    expect(store.readSpec()!.queuedChapters, isEmpty);
  });
}
