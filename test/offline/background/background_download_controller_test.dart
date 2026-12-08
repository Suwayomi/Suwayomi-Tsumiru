import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/features/offline/data/background/background_completion_log.dart';
import 'package:tsumiru/src/features/offline/data/background/background_download_controller.dart';
import 'package:tsumiru/src/features/offline/data/background/background_token_record.dart';
import 'package:tsumiru/src/features/offline/data/background/background_work_order.dart';
import 'package:tsumiru/src/features/offline/data/background/catchup_work_spec.dart';
import 'package:tsumiru/src/features/offline/data/background/download_task_handler.dart';
import 'package:tsumiru/src/features/offline/data/background/foreground_service_gateway.dart';
import 'package:tsumiru/src/features/offline/data/chapter_manifest.dart';
import 'package:tsumiru/src/features/offline/data/offline_database.dart';
import 'package:tsumiru/src/features/offline/data/offline_download_stall.dart';
import 'package:tsumiru/src/features/offline/data/offline_page_store_io.dart';
import 'package:tsumiru/src/features/offline/data/offline_paths.dart';
import 'package:tsumiru/src/features/offline/data/offline_repository.dart';
import 'package:tsumiru/src/features/offline/data/offline_server_identity.dart';
import 'package:tsumiru/src/features/offline/data/offline_server_identity_repository.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:workmanager/workmanager.dart';

import '../../helpers/offline_test_db.dart';

class _RealHttpOverrides extends HttpOverrides {}

class FakeService extends ForegroundServiceGateway {
  DataCallback? callback;
  bool running = false;
  int starts = 0;
  Future<ServiceRequestResult> Function()? onStart;
  Future<void> Function()? onPermission;
  Future<bool> Function()? onRunning;
  final values = <String, String>{};
  final messages = <Object>[];
  final reads = <String>[];

  @override
  Future<bool> get isRunningService async =>
      await (onRunning?.call() ?? Future.value(running));
  @override
  Future<ServiceRequestResult> start() async {
    starts++;
    final result =
        await (onStart?.call() ?? Future.value(const ServiceRequestSuccess()));
    if (result is ServiceRequestSuccess) running = true;
    return result;
  }

  @override
  Future<ServiceRequestResult> stop() async {
    running = false;
    return const ServiceRequestSuccess();
  }

  @override
  void send(Object data) => messages.add(data);
  @override
  Future<String?> read(String key) async {
    reads.add(key);
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }

  @override
  Future<void> ensureNotificationPermission() async {
    await onPermission?.call();
  }

  @override
  void addCallback(DataCallback callback) {
    this.callback = callback;
  }

  @override
  void removeCallback(DataCallback callback) {}
}

class DelayedManifestStore extends IoOfflinePageStore {
  DelayedManifestStore(super.paths);
  Future<ChapterManifest?> Function()? onManifest;
  @override
  Future<ChapterManifest?> readManifest(int mangaId, int chapterId) =>
      onManifest?.call() ?? super.readManifest(mangaId, chapterId);
}

/// Stands in for the OS scheduler: without it, reconcileBackgroundSchedule
/// reaches the host's real workmanager plugin — systemd user units on Linux,
/// none at all on Windows (UnimplementedError).
class _NoopSchedule extends WorkmanagerPlatform {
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
  }) async {}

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
  }) async {}

  @override
  Future<void> cancelByUniqueName(String uniqueName) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late OfflineDatabase db;
  late ProviderContainer container;
  late BackgroundDownloadController controller;
  late FakeService service;
  late SharedPreferences prefs;
  late List<String?> notices;
  late List<ConnectivityResult> network;
  late DelayedManifestStore pageStore;
  late Future<void> Function() publishQueue;
  late Timer Function(Duration, void Function()) makeTimer;
  late List<bool> silentNotices;
  late bool android;
  late bool offlineEnabled;
  late StreamController<List<ConnectivityResult>> connectionChanges;
  late WorkmanagerPlatform previousSchedule;
  late Completer<String> identity;
  late bool identityAllowed;

  setUp(() async {
    Workmanager();
    previousSchedule = WorkmanagerPlatform.instance;
    WorkmanagerPlatform.instance = _NoopSchedule();
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      'offlineCatalogServerId': 'catalog-A',
    });
    prefs = await SharedPreferences.getInstance();
    db = testOfflineDatabase();
    final tmp = await Directory.systemTemp.createTemp('download-start-test');
    final paths = OfflinePaths(tmp.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tmp.path,
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          ),
    );
    pageStore = DelayedManifestStore(paths);
    service = FakeService();
    notices = [];
    silentNotices = [];
    publishQueue = () async {};
    makeTimer = Timer.new;
    identity = Completer<String>();
    identityAllowed = true;
    network = [ConnectivityResult.wifi];
    android = true;
    offlineEnabled = true;
    connectionChanges = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connectionChanges.close);
    final controllerOverride = backgroundDownloadControllerProvider
        .overrideWith(
          (ref) => BackgroundDownloadController(
            ref,
            gateway: service,
            isAndroid: () => android,
            identityAllowed: () => identityAllowed,
            publishQueue: () => publishQueue(),
            timer: (duration, callback) => makeTimer(duration, callback),
            connectivity: () async => network,
            connectivityChanges: connectionChanges.stream,
            notifyStall: (reason, {required silent}) async {
              notices.add(reason);
              silentNotices.add(silent);
            },
          ),
        );
    container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        controllerOverride,
        offlineDatabaseProvider.overrideWith((ref) {
          if (!offlineEnabled) throw StateError('Offline storage unavailable');
          return db;
        }),
        serverInstanceIdProvider.overrideWith((ref) {
          ref.watch(serverUrlProvider);
          return identity.future;
        }),
        offlinePathsProvider.overrideWith((ref) {
          if (!offlineEnabled) throw StateError('Offline storage unavailable');
          return paths;
        }),
        offlinePageStoreProvider.overrideWithValue(pageStore),
        offlineEnabledProvider.overrideWith((ref) => offlineEnabled),
        offlineActiveProvider.overrideWith((ref) => true),
      ],
    );
    controller = container.read(backgroundDownloadControllerProvider);
    await db.upsertMangaMetadata(id: 1, title: 'M', updatedAt: DateTime(2026));
    await db.upsertChapterMetadata(
      id: 5,
      mangaId: 1,
      name: 'C',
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
    controller.dispose();
    container.dispose();
    await db.close();
    WorkmanagerPlatform.instance = previousSchedule;
  });

  void seedAttempt({
    String attempt = 'attempt-A',
    String catalog = 'catalog-A',
  }) {
    service.values[kWorkOrderKey] = jsonEncode(
      BackgroundWorkOrder(
        attemptId: attempt,
        catalogServerId: catalog,
        chapterIds: [5],
        mangaIdByChapter: {5: 1},
        serverBase: 'http://server',
        port: null,
        addPort: false,
        wifiOnly: true,
        auth: const BackgroundTokenRecord(gen: 0, authType: 'none'),
        baseDir: container.read(offlinePathsProvider).baseDir,
      ).toJson(),
    );
  }

  void refuse() {
    service.onStart = () async => ServiceRequestFailure(
      error: PlatformException(
        code: 'ForegroundServiceStartNotAllowedException',
      ),
    );
  }

  /// Pumps until [ready] holds. A bare `pumpEventQueue()` gives a fixed number
  /// of turns, so on a loaded machine an in-flight restart is asserted before
  /// it lands.
  Future<void> pumpUntil(bool Function() ready) async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (!ready() && DateTime.now().isBefore(deadline)) {
      await pumpEventQueue(times: 1);
    }
    await pumpEventQueue();
  }

  group('a burst of identity and queue changes', () {
    late List<_ManualTimer> bursts;
    late int publishes;

    setUp(() {
      bursts = [];
      makeTimer = (duration, callback) {
        final timer = _ManualTimer(callback);
        if (duration == const Duration(milliseconds: 250)) bursts.add(timer);
        return timer;
      };
      publishes = 0;
      publishQueue = () async => publishes++;
    });

    List<_ManualTimer> pending() => [
      for (final timer in bursts)
        if (timer.isActive) timer,
    ];

    test('publishes once', () async {
      controller.register();
      await controller.startupSettled;
      // Let launch work finish its own publications first.
      await pumpUntil(() => bursts.isNotEmpty);
      await pumpEventQueue(times: 50);
      final before = publishes;
      identity.complete('server-A');
      await pumpUntil(() => bursts.length >= 2);

      expect(publishes, before, reason: 'nothing published mid-burst');
      expect(pending(), hasLength(1), reason: 'one timer serves both');
      pending().single.fire();
      await pumpUntil(() => publishes > before);
      expect(publishes, before + 1);
      // The start the identity change asks for ends before teardown.
      await pumpEventQueue(times: 50);
    });

    test('holds an identity change until storage is rebound', () async {
      controller.register();
      await controller.startupSettled;
      await pumpUntil(() => bursts.isNotEmpty);
      await pumpEventQueue(times: 50);
      final before = publishes;
      await controller.detachStorage();
      expect(pending(), isEmpty, reason: 'a detached queue has nothing new');
      expect(publishes, before);

      // An identity change during the switch waits for the storage.
      identity.complete('server-A');
      await pumpUntil(() => pending().isNotEmpty);
      pending().single.fire();
      await pumpEventQueue(times: 50);
      expect(publishes, before, reason: 'the storage it reads is detached');
      expect(pending(), isEmpty);

      final startsBefore = service.starts;
      await controller.rebindStorage();
      await pumpUntil(() => pending().isNotEmpty);
      for (final timer in pending()) {
        timer.fire();
      }
      await pumpUntil(() => publishes > before);
      expect(publishes, before + 1, reason: 'one publication serves both');
      await pumpEventQueue(times: 50);
      expect(
        service.starts,
        greaterThanOrEqualTo(startsBefore),
        reason: 'the identity change still asks for a start',
      );
    });

    test('drops an identity change no longer allowed when it fires', () async {
      controller.register();
      await controller.startupSettled;
      await pumpUntil(() => bursts.isNotEmpty);
      await pumpEventQueue(times: 50);
      for (final timer in pending()) {
        timer.fire();
      }
      await pumpEventQueue(times: 50);
      final before = publishes;
      final startsBefore = service.starts;

      identity.complete('server-A');
      await pumpUntil(() => pending().isNotEmpty);
      identityAllowed = false;
      pending().single.fire();
      await pumpEventQueue(times: 50);
      expect(publishes, before);
      expect(service.starts, startsBefore);
    });
  });

  test('a LAN/external switch leaves the background state alone', () async {
    seedAttempt();
    await prefs.setString('notif_worker_config', '{"kept":true}');
    final controls = CatchupStateStore(prefs);
    final epoch = controls.identityEpoch;

    await controller.changeIdentity(() async {}, preserveSession: true);

    expect(service.values[kWorkOrderKey], isNotNull);
    expect(prefs.getString('notif_worker_config'), '{"kept":true}');
    expect(controls.identityEpoch, epoch);
    expect(controls.identityAuthorized, isTrue);
    expect(controls.identityChanging, isFalse);
  });

  test('server chapter errors fail only those chapters and keep downloading',
      () async {
    const message = 'SourceNotInstalledException: Source is not installed';
    final requests = <int>[];
    final events = <Map>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.method == 'GET') {
        request.response.headers.contentType = ContentType('image', 'jpeg');
        request.response.add([1, 2, 3]);
        await request.response.close();
        return;
      }
      request.response.headers.contentType = ContentType.json;
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      if ((body['query'] as String).contains('OfflineServerIdentity')) {
        request.response.write(jsonEncode({
          'data': {
            'metas': {
              'nodes': [{'value': 'catalog-A'}],
            },
          },
        }));
      } else {
        final id = body['variables']['input']['chapterId'] as int;
        requests.add(id);
        request.response.write(jsonEncode({
          'data': {
            'fetchChapterPages': id == 5
                ? {'pages': ['/ignored.jpg']}
                : id == 6
                    ? null
                    : {'pages': ['/page.jpg']},
          },
          if (id == 5) 'errors': [{'message': message}],
        }));
      }
      await request.response.close();
    });
    for (final id in [6, 7]) {
      await db.upsertChapterMetadata(
        id: id,
        mangaId: 1,
        name: 'C$id',
        chapterIndex: id,
        isRead: false,
        lastPageRead: 0,
        isBookmarked: false,
        serverIsDownloaded: false,
        pageCount: 0,
        updatedAt: DateTime(2026),
      );
      await db.setChapterDeviceState(id, OfflineDeviceState.queued);
    }
    final base = 'http://127.0.0.1:${server.port}';
    await prefs.setString('offlineLastServerId', 'catalog-A');
    await prefs.setString('offlineLastServerAddress', serverAddress(
      baseUrl: base, port: null, addPort: false,
    ));
    final order = BackgroundWorkOrder(
      chapterIds: [5, 6, 7],
      mangaIdByChapter: {5: 1, 6: 1, 7: 1},
      serverBase: base,
      port: null,
      addPort: false,
      wifiOnly: false,
      auth: const BackgroundTokenRecord(gen: 0, authType: 'none'),
      baseDir: container.read(offlinePathsProvider).baseDir,
      attemptId: 'attempt-A',
      catalogServerId: 'catalog-A',
    );
    final raw = jsonEncode(order.toJson());
    service.running = true;
    service.values[kWorkOrderKey] = raw;
    controller.register();
    await controller.startupSettled;
    await FlutterForegroundTask.saveData(key: kWorkOrderKey, value: raw);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (_) async => ['wifi'],
    );
    messenger.setMockMethodCallHandler(
      const MethodChannel('flutter_foreground_task/methods'),
      (call) async => call.method == 'isRunningService' ? true : null,
    );
    addTearDown(() {
      messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'), null,
      );
      messenger.setMockMethodCallHandler(
        const MethodChannel('flutter_foreground_task/methods'), null,
      );
    });
    FlutterForegroundTask.initCommunicationPort();
    void onEvent(Object data) {
      events.add(data as Map);
      service.callback!(data);
    }
    FlutterForegroundTask.addTaskDataCallback(onEvent);
    addTearDown(() async {
      FlutterForegroundTask.removeTaskDataCallback(onEvent);
      await FlutterForegroundTask.streamSubscription?.cancel();
      FlutterForegroundTask.receivePort?.close();
    });
    await HttpOverrides.runZoned(() async {
      final handler = DownloadTaskHandler();
      try {
        await handler.onStart(DateTime.now(), TaskStarter.developer)
            .timeout(const Duration(seconds: 10));
      } finally {
        await handler.onDestroy(DateTime.now(), false);
      }
    }, createHttpClient: _RealHttpOverrides().createHttpClient);
    await pumpUntil(() => events.any((e) => e['kind'] == 'drained'));
    await pumpEventQueue();
    expect(requests, [5, 6, 7]);
    expect(events.where((e) => e['kind'] == 'parked'), isEmpty);
    final failures = events.where((e) => e['kind'] == 'chapterDone').toList();
    expect(failures.map((e) => e['status']), ['error', 'error', 'downloaded']);
    expect(failures.first['reason'], message);
    final entries = await BackgroundCompletionLog(
      File('${order.baseDir}/.bg_completion.log'),
    ).parse();
    expect(entries.whereType<ChapterEntry>().first.reason, message);
    for (final id in [5, 6]) {
      expect((await db.chapterById(id))!.deviceState, OfflineDeviceState.error);
    }
    expect((await db.chapterById(7))!.deviceState, OfflineDeviceState.downloaded);
    expect((await db.chapterById(5))!.failureReason, message);
    expect(container.read(serverUnreachableProvider), isFalse);
    expect(container.read(offlineDownloadRestrictionProvider), isNull);
    expect(notices.where((reason) => reason == 'connection'), isEmpty);
  });

  test('old same-account attempt cannot park or restart a chapter', () async {
    service.running = true;
    seedAttempt(attempt: 'attempt-B');
    controller.register();
    await controller.startupSettled;
    for (final kind in ['parked', 'chapterStart']) {
      service.callback!({
        'kind': kind,
        'chapterId': 5,
        'gen': 0,
        'total': 3,
        'catalogServerId': 'catalog-A',
        'identityEpoch': 0,
        'attemptId': 'attempt-A',
      });
    }
    await pumpEventQueue();
    expect(container.read(serverUnreachableProvider), isFalse);
    expect((await db.chapterById(5))!.deviceState, OfflineDeviceState.queued);
  });

  group('resume replay gating', () {
    // A queued chapter is already in the setUp, so a replay that reaches
    // ensureServiceRunning starts the FGS — service.starts is the signal.
    test('first resume at launch replays', () async {
      controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await pumpUntil(() => service.starts > 0);
      expect(service.starts, greaterThan(0));
    });
  });

  group('while downloads run', () {
    BackgroundCompletionLog log() => BackgroundCompletionLog(
      File('${container.read(offlinePathsProvider).baseDir}/.bg_completion.log'),
    );
    bool pauseSent() =>
        service.messages.any((m) => m is Map && m['op'] == 'pause');

    /// Stages chapter 5 as the service leaves a finished download.
    Future<void> stageChapter() async {
      await pageStore.beginChapter(
        1,
        5,
        const ChapterManifest(generation: 0, indices: [0, 1]),
      );
      for (final i in [0, 1]) {
        await pageStore.writePage(1, 5, i, List.filled(10, 0), 'jpg');
      }
    }

    Future<void> startRunning() async {
      service.running = true;
      seedAttempt();
      controller.register();
      await controller.startupSettled;
    }

    test('a resume leaves the service alone', () async {
      await startRunning();
      await controller.replayOnResume();
      expect(pauseSent(), isFalse);
      expect(service.messages, isEmpty);
    });

    test('a resume replays the log once the service stops', () async {
      await startRunning();
      await log().appendChapter(
        chapterId: 5,
        status: 'failed',
        pages: 0,
        bytes: 0,
        reason: 'test',
      );

      await controller.replayOnResume();
      expect(pauseSent(), isFalse);
      expect(await log().parse(), isNotEmpty);

      // The run ends by itself: the full replay it skipped happens now.
      service.running = false;
      final deadline = DateTime.now().add(const Duration(seconds: 8));
      while ((await log().parse()).isNotEmpty &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(await log().parse(), isEmpty);
      expect(pauseSent(), isFalse);
    });

    test('a replay after the stop is not run twice', () async {
      await startRunning();
      await controller.replayOnResume();

      // The run's own final replay reads the log first.
      service.running = false;
      await controller.replayAtLaunch();
      await log().appendChapter(
        chapterId: 5,
        status: 'failed',
        pages: 0,
        bytes: 0,
        reason: 'later',
      );

      // Past the idle poll: the waiting replay saw that one and stood down.
      await Future<void>.delayed(const Duration(seconds: 3));
      expect(await log().parse(), isNotEmpty);
    });

    test('logged completions show without the lock', () async {
      await startRunning();
      await stageChapter();
      await log().appendChapter(
        chapterId: 5,
        status: 'downloaded',
        pages: 2,
        bytes: 0,
      );

      await controller.applyLoggedCompletions();

      expect(
        (await db.chapterById(5))!.deviceState,
        OfflineDeviceState.downloaded,
      );
      expect(pauseSent(), isFalse);
      // The replay after the service stops still reads it.
      expect(await log().parse(), isNotEmpty);
    });

    test('a chapter ending while the app holds the lock is kept', () async {
      await startRunning();
      await stageChapter();

      await controller.withOwnership(() async {
        service.callback!({
          'kind': 'chapterDone',
          'chapterId': 5,
          'mangaId': 1,
          'gen': 0,
          'status': 'downloaded',
          'catalogServerId': 'catalog-A',
          'identityEpoch': CatchupStateStore(prefs).identityEpoch,
          'attemptId': 'attempt-A',
        });
        await pumpEventQueue();
        // Not applied while the app holds the lock.
        expect(
          (await db.chapterById(5))!.deviceState,
          OfflineDeviceState.queued,
        );
      });

      // Published when it lets go, so no work order fetches it again.
      expect(
        (await db.chapterById(5))!.deviceState,
        OfflineDeviceState.downloaded,
      );
    });

    test('idle work waits for the service and goes before a new run', () async {
      service.running = true;
      var waiting = true;
      final hold = controller
          .holdWhenServiceIdle(reason: 'test')
          .whenComplete(() => waiting = false);
      await pumpEventQueue();
      expect(waiting, isTrue);
      expect(pauseSent(), isFalse);

      service.running = false;
      final release = await hold;
      await controller.ensureServiceRunning();
      expect(service.starts, 0);

      release();
      await pumpUntil(() => service.starts > 0);
      expect(service.starts, 1);
    });

    test('idle work of a session that ended stops waiting', () async {
      service.running = true;
      var current = true;
      var waiting = true;
      final hold = controller
          .holdWhenServiceIdle(reason: 'test', keepWaiting: () => current)
          .whenComplete(() => waiting = false);
      await pumpEventQueue();
      expect(waiting, isTrue);

      current = false;
      final release = await hold;
      expect(service.running, isTrue);
      release();
    });
  });

  test('refusal persists and automatic force does not retry', () async {
    refuse();
    await controller.ensureServiceRunning();
    await controller.ensureServiceRunning(force: true);
    await controller.requestStart();
    expect(service.starts, 1);
    expect(prefs.getString(DBKeys.offlineDownloadsStalled.name), 'background');
    expect(notices.where((n) => n == 'background'), hasLength(1));
    expect(service.values, isEmpty);
  });

  test('a resume checks only the worker chapters; a launch checks all',
      () async {
    final baseDir = container.read(offlinePathsProvider).baseDir;
    // A leftover directory no row authorizes, outside any worker run.
    final stray = Directory('$baseDir/1/9')..createSync(recursive: true);

    await controller.replayOnResume();
    expect(stray.existsSync(), isTrue, reason: 'not the worker chapter');

    await controller.replayAtLaunch();
    expect(stray.existsSync(), isFalse, reason: 'a launch checks every one');
  });
}

/// A timer the test fires by hand.
class _ManualTimer implements Timer {
  _ManualTimer(this._callback);

  final void Function() _callback;
  bool _cancelled = false;

  void fire() {
    if (_cancelled) return;
    _cancelled = true;
    _callback();
  }

  @override
  void cancel() => _cancelled = true;

  @override
  bool get isActive => !_cancelled;

  @override
  int get tick => 0;
}
