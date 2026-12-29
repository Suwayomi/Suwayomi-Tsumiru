// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart'
    show ProviderListenable;

import '../../../constants/enum.dart';
import '../../../global_providers/global_providers.dart';
import '../../../utils/crash/diagnostics.dart';
import '../../../utils/platform/is_android_native.dart';
import '../../../utils/platform/supports_local_notifications.dart';
import '../../auth/data/auth_credentials_store.dart';
import '../../migration/controller/bulk_migration_providers.dart';
import '../../notifications/controller/notifications_controller.dart';
import '../../offline/data/account_storage_recovery_state.dart';
import '../../offline/data/background/background_download_controller_shim.dart';
import '../../offline/data/background/catchup_spec_writer.dart';
import '../../offline/data/background/catchup_work_spec.dart';
import '../../offline/data/chapter_commit.dart';
import '../../offline/data/offline_background_downloads.dart';
import '../../offline/data/offline_chapter_catchup.dart';
import '../../offline/data/offline_download_permission.dart';
import '../../offline/data/offline_download_providers.dart';
import '../../offline/data/offline_repository.dart';
import '../../offline/data/offline_runtime_storage.dart';
import '../../offline/data/offline_server_identity_repository.dart';
import '../../offline/data/offline_storage_location.dart';
import '../../offline/data/server_reachability.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import '../domain/account_access.dart';
import 'account_bootstrap.dart';
import 'account_providers.dart';
import 'account_session_storage.dart';
import 'permission_refusals.dart';
import 'subscription_socket_idle.dart';

class AccountSessionStartup {
  AccountSessionStartup(
    this.container, {
    @visibleForTesting this.returnConnectionWait = const Duration(seconds: 10),
  }) : _sessionCurrent = container
           .read(authCredentialsStoreProvider.notifier)
           .captureSession();

  final ProviderContainer container;

  /// How long the server may take to answer when the app comes back before it
  /// is verified anyway.
  final Duration returnConnectionWait;
  final bool Function() _sessionCurrent;
  final _subscriptions = <ProviderSubscription<dynamic>>[];
  AppLifecycleListener? _lifecycle;
  SubscriptionSocketIdle? _socketIdle;
  BackgroundDownloadController? _background;
  Future<void>? _flight;
  bool _started = false;
  bool _disposed = false;
  bool _initialized = false;
  bool _launchStepsFailed = false;
  bool _verificationFailed = false;
  DateTime? _verifiedAt;

  /// The next pass uses the verification just made or started.
  bool _verified = false;
  bool _rerun = false;
  bool _restoreUnboundRequested = false;
  bool _fullPassRequested = false;
  bool _endpointChanged = false;
  bool _catchupStarted = false;
  bool _notificationSyncDeferred = false;
  bool _offlineActivationPending = false;
  bool? _downloadsAllowed;
  int _permissionRevision = 0;
  DateTime? _refusalCheckedAt;

  bool get _current => !_disposed && _sessionCurrent();

  int get _currentPermissionRevision {
    final state = CatchupStateStore(container.read(sharedPreferencesProvider));
    final id = state.catalogServerId;
    return id == null ? 0 : state.downloadPermissionRevision(id);
  }

  Future<void> start() {
    if (_started || !_current) return _flight ?? Future.value();
    _started = true;
    _permissionRevision = _currentPermissionRevision;
    container.read(serverEndpointResolverProvider.notifier);
    if (isAndroidNative) {
      _background = container.read(backgroundDownloadControllerProvider);
      _background!.register();
    }
    _subscriptions.add(
      // A new active address is only re-verified: the launch steps would take
      // the download lock and pause a running download. The identity address
      // listener below runs the full pass when that address changes too.
      container.listen<String>(currentServerAddressProvider, (previous, next) {
        if (!_current || previous == null || previous == next) return;
        unawaited(_request(verifyOnly: true));
      }),
    );
    _subscriptions.add(
      container.listen<String>(serverIdentityAddressProvider, (previous, next) {
        if (!_current || previous == null || previous == next) return;
        _endpointChanged = true;
        unawaited(_request());
      }),
    );
    _subscriptions.add(
      container.listen<String?>(serverLanUrlProvider, _addressSettingChanged),
    );
    _subscriptions.add(
      container.listen<String?>(
        serverExternalUrlProvider,
        _addressSettingChanged,
      ),
    );
    _subscriptions.add(
      container.listen<bool>(serverUnreachableProvider, (previous, next) {
        if (_current && previous == true && !next) unawaited(_request());
      }),
    );
    _subscriptions.add(
      container.listen<bool>(offlineActiveProvider, (previous, next) {
        if (!_current || previous == true || !next) return;
        // Rerun only if the active pass already read offline state before activation.
        if (_flight != null) {
          _offlineActivationPending = true;
        } else {
          unawaited(_request());
        }
      }),
    );
    _subscriptions.add(
      container.listen<AccountAccess>(settledAccountAccessProvider, (_, next) {
        if (!_current || next.capability == AccountCapability.unknown) return;
        final allowed = downloadPermissionAllowed(container.read);
        final revision = _currentPermissionRevision;
        final restored =
            allowed &&
            (_downloadsAllowed == false || revision != _permissionRevision);
        _downloadsAllowed = allowed;
        _permissionRevision = revision;
        if (restored) unawaited(_request());
      }),
    );
    _subscriptions.add(
      container.listen<int>(permissionRefusalsProvider, (_, _) {
        // A screen the server keeps refusing must not check on every answer.
        final last = _refusalCheckedAt;
        if (last != null && isRecentAccountCheck(last)) return;
        if (_checkAccess()) _refusalCheckedAt = accountAccessClock();
      }),
    );
    _subscriptions.add(
      container.listen<AsyncValue<String>>(verifiedServerInstanceIdProvider, (
        _,
        next,
      ) {
        if (next.isLoading) return;
        if (next.hasError) {
          _verificationFailed = true;
          return;
        }
        _verifiedAt = accountAccessClock();
        // A verification that failed and then succeeded by itself runs the
        // steps its failure held back.
        final recovered = _verificationFailed;
        _verificationFailed = false;
        if (!recovered || !_current || _flight != null) return;
        _verified = true;
        unawaited(_request());
      }, onError: (_, _) {}),
    );
    // The first pass uses the verification this listener just started, but not
    // one that ended before.
    _verified = container.read(verifiedServerInstanceIdProvider).isLoading;
    _subscriptions.add(
      container.listen<int>(
        socketConnectionsProvider,
        (_, _) => _verifyIfOlderThan(accountAccessReuse),
      ),
    );
    // Without a connected socket, as where a proxy blocks it, no reconnection
    // tells that the server changed: every new token verifies again. One paused
    // in the background reconnects when the app comes back.
    _subscriptions.add(
      container.listen<String?>(
        authCredentialsStoreProvider.select((s) => s.value?.uiAccessToken),
        (_, token) {
          if (token == null || !_current) return;
          final socket = container.read(subscriptionSocketPauseProvider);
          _verifyIfOlderThan(
            socket.connected || socket.paused
                ? identityCheckMaxAge
                : accountAccessReuse,
          );
        },
      ),
    );
    _lifecycle = AppLifecycleListener(
      onPause: _snapshot,
      onHide: _snapshot,
      onResume: () {
        if (_current && isAndroidNative) {
          container.invalidate(offlineMediaStateProvider);
          container.invalidate(androidStorageVolumesProvider);
        }
        _retryFailedLaunch();
        _checkAccess();
      },
    );
    // Backgrounded, the subscription socket only pings to stay open once
    // nothing needs it; pausing it spares the radio.
    if (isAndroidNative) {
      _socketIdle = SubscriptionSocketIdle(
        container,
        // Until the launch steps succeed the catch-up has not loaded its
        // saved state, and the retry that runs them catches up itself.
        runCatchUp: () async {
          if (_current && _initialized && await verifiedSinceReturn()) {
            await runKeepRuleCatchUp(container);
          }
        },
      )..start();
    }
    return _request(restoreUnbound: false);
  }

  /// Asks the server what the account may do now, and returns whether it
  /// could. A failed check runs again by itself, and one is made anyway when
  /// an unreachable server answers again.
  bool _checkAccess() {
    if (!_current ||
        container.read(authTypeKeyProvider) != AuthType.uiLogin ||
        container.read(serverUnreachableProvider) ||
        container.read(authCredentialsStoreProvider.notifier).uiLoginTokens() ==
            null) {
      return false;
    }
    container.read(refreshAccountAccessProvider)().ignore();
    return true;
  }

  /// Verifies the server and the account again when the last verification is
  /// at least [age] old, or got no answer. Another server cannot take the
  /// address without cutting the socket, so a new connection asks for a recent
  /// one.
  void _verifyIfOlderThan(Duration age) {
    if (!_current || container.read(authTypeKeyProvider) != AuthType.uiLogin) {
      return;
    }
    final verified = container.read(verifiedServerInstanceIdProvider);
    if (verified.isLoading) return;
    final last = _verifiedAt;
    final error = verified.error;
    // One that failed runs again by itself, up to minutes later. The server
    // answers now: one that got no answer need not wait.
    if (error != null
        ? !isUnansweredCheck(error)
        : last != null &&
              // As in [isRecentAccountCheck], for a clock set back.
              accountAccessClock().difference(last).abs() < age) {
      return;
    }
    container.invalidate(verifiedServerInstanceIdProvider);
  }

  /// Whether the catch-up owed after a socket pause may run. The server can
  /// have changed during the pause: once it answers, it is verified again, and
  /// the catch-up waits for that. Verified before, a network still coming back
  /// would make the verification fail. The account check tells first that the
  /// server answers: a connection the background held back can keep the socket
  /// waiting for a minute.
  @visibleForTesting
  Future<bool> verifiedSinceReturn() async {
    if (container.read(authTypeKeyProvider) != AuthType.uiLogin ||
        container.read(subscriptionSocketPauseProvider).connected) {
      return true;
    }
    final answered = Completer<void>();
    void answer() {
      if (!answered.isCompleted) answered.complete();
    }

    final subscription = container.listen<int>(socketConnectionsProvider, (
      _,
      _,
    ) {
      answer();
    });
    container
        .read(refreshAccountAccessProvider)()
        .then((_) => answer())
        .ignore();
    await answered.future.timeout(returnConnectionWait, onTimeout: () {});
    subscription.close();
    // Once an unreachable server answers, the pass it starts catches up.
    if (!_current || container.read(serverUnreachableProvider)) return false;
    _verifyIfOlderThan(accountAccessReuse);
    return true;
  }

  /// Launch steps that failed run again when the app comes back, instead of
  /// waiting for a network or permission change to request another pass.
  void _retryFailedLaunch() {
    if (!_current ||
        !_launchStepsFailed ||
        _initialized ||
        _flight != null ||
        _deferredSteps != null) {
      return;
    }
    _launchStepsFailed = false;
    _logPass('launch-steps retry reason=resume');
    unawaited(_request());
  }

  /// [verifyOnly] re-verifies the server without the launch steps once the
  /// session is initialized. A pass still runs them when another request, an
  /// offline activation or an identity address change is pending.
  Future<void> _request({bool restoreUnbound = true, bool verifyOnly = false}) {
    if (!_current) return Future.value();
    _restoreUnboundRequested |= restoreUnbound;
    _fullPassRequested |= !verifyOnly;
    if (_flight != null) {
      _rerun = true;
      return _flight!;
    }
    final work = Future<void>(() async {
      do {
        final verifyOnly =
            _initialized &&
            !_fullPassRequested &&
            !_offlineActivationPending &&
            !_endpointChanged;
        _fullPassRequested = false;
        _rerun = false;
        _offlineActivationPending = false;
        final restoreUnbound = _restoreUnboundRequested;
        _restoreUnboundRequested = false;
        final verified = _verified;
        _verified = false;
        if (!_current) return;
        try {
          if (container.read(accountStorageRecoveryProvider)?.phase ==
              AccountStorageRecoveryPhase.pending) {
            unawaited(container.read(accountSessionStorageProvider).recover());
          }
          final credentials = container
              .read(authCredentialsStoreProvider)
              .value;
          if (container.read(authTypeKeyProvider) == AuthType.uiLogin &&
              container
                      .read(authCredentialsStoreProvider.notifier)
                      .uiLoginTokens() ==
                  null) {
            return;
          }
          if (restoreUnbound &&
              !container.read(serverUnreachableProvider) &&
              container.read(authTypeKeyProvider) == AuthType.uiLogin &&
              credentials?.accountBinding == null &&
              container
                      .read(authCredentialsStoreProvider.notifier)
                      .uiLoginTokens() !=
                  null) {
            await restoreAccountSession(container);
            if (!_current) return;
          }
          // A verification that restores a revoked background identity runs
          // the full pass, so the downloads it held back resume.
          final wasAuthorized = CatchupStateStore(
            container.read(sharedPreferencesProvider),
          ).identityAuthorized;
          if (!verified ||
              container.read(verifiedServerInstanceIdProvider).hasError) {
            container.invalidate(verifiedServerInstanceIdProvider);
          }
          final catalogId = await container.read(
            verifiedServerInstanceIdProvider.future,
          );
          if (!_current) return;
          if (verifyOnly && wasAuthorized) continue;
          try {
            await container.read(refreshAccountAccessProvider)();
          } catch (_) {}
          if (!_current) return;
          if (_initialized && _endpointChanged) {
            _endpointChanged = false;
            if (isAndroidNative) {
              await container
                  .read(backgroundDownloadControllerProvider)
                  .restartForEndpointChange();
              if (!_current) return;
            }
          }
          if (!_initialized) {
            try {
              await _initialize(catalogId);
            } catch (_) {
              _launchStepsFailed = true;
              rethrow;
            }
          } else {
            await pushPendingProgress(container);
            if (!_current) return;
            await pushPendingCategoryMeta(container);
            if (!_current) return;
            await _resume();
          }
          if (!_current) return;
        } catch (error, stack) {
          if (_current) debugPrint('Account startup failed: $error\n$stack');
        }
      } while ((_rerun || _offlineActivationPending) && _current);
    });
    _flight = work;
    return work.whenComplete(() {
      _flight = null;
      // The pending flags decide whether this rerun runs the launch steps.
      if ((_rerun || _offlineActivationPending) && _current) {
        unawaited(_request(verifyOnly: true));
      }
    });
  }

  Future<void> _initialize(String catalogId) async {
    // Launch steps already wait for the download service to stop: this pass
    // joins them, and they run the resume steps after.
    if (_deferredSteps != null) {
      _deferredAgain = true;
      return;
    }
    if (supportsLocalNotifications) {
      try {
        await container.read(notificationsControllerProvider).sync();
      } catch (error) {
        if (_current) debugPrint('Notification startup failed: $error');
      }
    }
    if (!_current) return;
    if (!_offlineActiveNow()) {
      await recoverBulkMigrationsAtLaunch(container);
      return;
    }
    final runtime = container.read(offlineRuntimeStorageProvider.notifier);
    final background = isAndroidNative
        ? container.read(backgroundDownloadControllerProvider)
        : null;
    // Launched while downloads run: the chapters they finished show now, and
    // the steps that take the download lock wait for the service to stop
    // instead of pausing it.
    final deferLocked = background != null && await background.serviceRunning;
    if (!_current) return;
    // Recover disk state before reconcile/catch-up; Android uses worker replay, other platforms recover here.
    if (deferLocked) {
      await runtime.track(background.applyLoggedCompletions);
      if (!_current) return;
    } else if (background != null) {
      await runtime.track(background.replayAtLaunch);
      if (!_current) return;
    } else {
      await runtime.track(() => recoverDiskAtLaunch(container));
      if (!_current) return;
    }
    await pushPendingProgress(container);
    if (!_current) return;
    await pushPendingCategoryMeta(container);
    if (!_current) return;
    // Recovery may remove sources, so it runs after pending progress is pushed.
    await recoverBulkMigrationsAtLaunch(container);
    if (!_current) return;
    if (deferLocked) {
      // The session is initialized only once these steps succeed: if one
      // fails, the next pass runs them again, catch-up included.
      _runWhenServiceIdle('launch-steps', () async {
        await runtime.track(background.replayAtLaunch);
        if (!_current) return;
        await _lockedLaunchSteps(catalogId);
        if (!_current) return;
        _initialized = true;
        _endpointChanged = false;
      }, then: background.maybeStartAfterReplay);
      return;
    }
    await _lockedLaunchSteps(catalogId);
    if (!_current) return;
    _initialized = true;
    _endpointChanged = false;
    if (isAndroidNative) {
      await container
          .read(backgroundDownloadControllerProvider)
          .maybeStartAfterReplay();
    } else {
      await _resume();
    }
  }

  Future<void>? _deferredSteps;
  bool _deferredAgain = false;

  /// Runs [steps] once the download service stops by itself, then [then].
  /// A request while they wait joins them, as the launch steps include the
  /// resume steps; one that comes while they run gets the resume steps after.
  void _runWhenServiceIdle(
    String reason,
    Future<void> Function() steps, {
    required Future<void> Function() then,
  }) {
    if (_deferredSteps != null) {
      _deferredAgain = true;
      return;
    }
    _logPass('$reason deferred reason=downloads-running');
    final background = container.read(backgroundDownloadControllerProvider);
    _deferredSteps = () async {
      var next = steps;
      var nextReason = reason;
      do {
        final release = await background.holdWhenServiceIdle(
          reason: nextReason,
          keepWaiting: () => _current,
        );
        _deferredAgain = false;
        try {
          if (!_current) return;
          await next();
        } catch (error) {
          // As on the direct path, a failed step starts nothing after it;
          // the next pass runs the steps again.
          if (_current) {
            _logPass('$nextReason failed cause=${error.runtimeType}');
            if (!_initialized) _launchStepsFailed = true;
          }
          return;
        } finally {
          release();
        }
        next = _resumeSteps;
        nextReason = 'resume-steps';
      } while (_deferredAgain && _current);
      if (_current) await then();
    }().whenComplete(() => _deferredSteps = null);
  }

  /// Launch steps that take the download lock.
  Future<void> _lockedLaunchSteps(String catalogId) async {
    final runtime = container.read(offlineRuntimeStorageProvider.notifier);
    await reconcileAllAtLaunch(container);
    if (!_current) return;
    initChapterCatchUp(container);
    _catchupStarted = true;
    final preferences = container.read(sharedPreferencesProvider);
    final cleanupKey = 'offlinePhantomCleanupDone/$catalogId';
    if (preferences.getBool(cleanupKey) != true) {
      try {
        await runtime.track(() async {
          if (!_current) return;
          await container.read(offlineDatabaseProvider).purgeNonLibraryManga();
          if (!_current) return;
          await preferences.setBool(cleanupKey, true);
        });
      } catch (error) {
        if (_current) debugPrint('Account catalogue cleanup failed: $error');
      }
      if (!_current) return;
    }
    if (!isAndroidNative) {
      final db = container.read(offlineDatabaseProvider);
      final store = container.read(offlinePageStoreProvider);
      await runtime.track(() => recoverChaptersOnDisk(db: db, store: store));
    }
  }

  Future<void> _resume() async {
    if (!_current ||
        !_offlineActiveNow() ||
        !await resolvedDownloadPermissionAllowed(container.read)) {
      return;
    }
    if (isAndroidNative) {
      final background = container.read(backgroundDownloadControllerProvider);
      // Deferred steps still waiting or running cover this pass too.
      if (_deferredSteps != null || await background.serviceRunning) {
        await container
            .read(offlineRuntimeStorageProvider.notifier)
            .track(background.applyLoggedCompletions);
        if (!_current) return;
        _runWhenServiceIdle(
          'resume-steps',
          _resumeSteps,
          then: () => background.ensureServiceRunning(force: true),
        );
        return;
      }
    }
    await _resumeSteps();
    if (!_current || !await resolvedDownloadPermissionAllowed(container.read)) {
      return;
    }
    if (isAndroidNative) {
      await container
          .read(backgroundDownloadControllerProvider)
          .ensureServiceRunning(force: true);
    } else {
      final coordinator = container.read(offlineDownloadCoordinatorProvider);
      if (coordinator != null) {
        unawaited(
          coordinator.pumpDownloads().catchError((Object error) {
            if (_current) debugPrint('Account download resume failed: $error');
          }),
        );
      }
    }
  }

  /// Resume steps that take the download lock.
  Future<void> _resumeSteps() async {
    if (isAndroidNative) {
      await container
          .read(offlineRuntimeStorageProvider.notifier)
          .track(
            () => container
                .read(backgroundDownloadControllerProvider)
                .replayAtLaunch(),
          );
      if (!_current ||
          !await resolvedDownloadPermissionAllowed(container.read)) {
        return;
      }
    }
    await reconcileAllAtLaunch(container);
    if (!_current || !await resolvedDownloadPermissionAllowed(container.read)) {
      return;
    }
    // Downloads that started meanwhile, such as ones these steps queued, make
    // the catch-up wait for the run to end. It waits on its own then: holding
    // this pass that long would hold back every later one, such as the
    // re-verification after an address switch.
    if (isAndroidNative &&
        await container
            .read(backgroundDownloadControllerProvider)
            .serviceRunning) {
      if (!_current) return;
      unawaited(
        runKeepRuleCatchUp(container).catchError((Object error) {
          if (_current) _logPass('catch-up failed cause=${error.runtimeType}');
        }),
      );
      return;
    }
    await runKeepRuleCatchUp(container);
  }

  void _logPass(String event) => recordDiagnostic(
    '[${DateTime.now().toIso8601String()}] account-startup: $event\n',
  );

  /// Records the pass's offline-state read so earlier activations do not schedule another pass.
  bool _offlineActiveNow() {
    _offlineActivationPending = false;
    return container.read(offlineActiveProvider);
  }

  void _addressSettingChanged(String? previous, String? next) {
    if (!_current || previous == next) return;
    final credentials = container.read(authCredentialsStoreProvider.notifier);
    if (!credentials.identityChanging) {
      _syncNotifications();
      return;
    }
    if (_notificationSyncDeferred) return;
    _notificationSyncDeferred = true;
    unawaited(_syncNotificationsOnceSettled(credentials));
  }

  Future<void> _syncNotificationsOnceSettled(
    AuthCredentialsStore credentials,
  ) async {
    try {
      await credentials.outsideIdentityChange(() async {
        while (_current && credentials.identityChanging) {
          if (!await credentials.identitySettled(
            timeout: const Duration(seconds: 5),
          )) {
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
        }
      });
    } finally {
      _notificationSyncDeferred = false;
    }
    _syncNotifications();
  }

  void _syncNotifications() {
    if (!supportsLocalNotifications || !_current) return;
    unawaited(
      Future<void>.sync(
        () => container.read(notificationsControllerProvider).sync(),
      ).catchError((Object error) {
        if (_current) debugPrint('Notification re-sync failed: $error');
      }),
    );
  }

  void _snapshot() {
    if (!_current || !_initialized || !container.read(offlineActiveProvider)) {
      return;
    }
    final runtime = container.read(offlineRuntimeStorageProvider.notifier);
    unawaited(
      runtime
          .track(() async {
            await writeCatchupWorkSpec(<T>(ProviderListenable<T> provider) {
              if (!_current) {
                throw StateError('Account session changed');
              }
              return container.read(provider);
            });
          })
          .catchError((Object error) {
            if (_current) debugPrint('Account work snapshot failed: $error');
          }),
    );
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final subscription in _subscriptions) {
      subscription.close();
    }
    _subscriptions.clear();
    _lifecycle?.dispose();
    _socketIdle?.dispose();
    _background?.dispose();
    if (_catchupStarted) detachChapterCatchUp();
  }
}
