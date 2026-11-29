// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:uuid/uuid.dart';
import 'package:workmanager/workmanager.dart';

import '../../../constants/db_keys.dart';
import '../../../constants/enum.dart';
import '../../../global_providers/global_providers.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/platform/is_android_native.dart';
import '../../account/domain/server_account_origin.dart';
import '../../auth/data/auth_credentials_store.dart';
import '../../auth/data/custom_headers_store.dart';
import '../../auth/data/jwt_utils.dart';
import '../../offline/data/background/background_schedule.dart';
import '../../offline/data/background/background_token_record.dart';
import '../../offline/data/background/catchup_work_spec.dart';
import '../../offline/data/offline_repository.dart';
import '../../offline/data/offline_server_identity_repository.dart';
import '../../settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import '../../settings/presentation/server/widget/credential_popup/credentials_popup.dart';
import '../../settings/presentation/server/widget/credential_popup/login_credentials_popup.dart';
import '../data/background/notification_background_client.dart';
import '../data/background/notification_background_entry.dart';
import '../data/local_notification_service.dart';
import '../data/notification_state_store.dart';
import 'notification_settings_providers.dart';

/// Sync on launch, settings, and auth changes to persist endpoint-bound worker config and scheduling.
class NotificationsController {
  NotificationsController(this._ref);
  final Ref _ref;

  String _serverId() {
    final usePort = _ref.read(serverPortToggleProvider).ifNull();
    final port = usePort ? _ref.read(serverPortProvider) : null;
    return '${_ref.read(serverUrlProvider)}|${port ?? '-'}';
  }

  NotificationEndpoint _endpoint() => NotificationEndpoint(
    baseUrl: _ref.read(serverUrlProvider) ?? '',
    port: _ref.read(serverPortProvider),
    addPort: _ref.read(serverPortToggleProvider).ifNull(),
    // Persist both addresses so the worker can choose for its current network.
    lanUrl: _ref.read(serverLanUrlProvider),
    externalUrl:
        _ref.read(serverExternalUrlProvider) ?? DBKeys.serverUrl.initial,
  );

  /// The account this device notifies for, whichever address and session it
  /// currently uses; null until that identity is reliably known.
  String? _detectionKey(BackgroundTokenRecord token) {
    final external = _ref.read(serverExternalUrlProvider);
    return notificationDetectionKey(
      origin: serverAccountOrigin(
        mode: _ref.read(authTypeKeyProvider) ?? AuthType.none,
        configuredServer: external == null || external.trim().isEmpty
            ? _ref.read(serverUrlProvider)
            : external,
        username: _ref.read(authUsernameProvider),
        binding: _ref.read(authCredentialsStoreProvider).value?.accountBinding,
      ),
      catalogServerId: token.catalogServerId,
    );
  }

  BackgroundTokenRecord _tokenRecord() {
    final authType = _ref.read(authTypeKeyProvider) ?? AuthType.none;
    final basicToken = _ref.read(credentialsProvider).value;
    final creds = _ref.read(authCredentialsStoreProvider).value;
    final controls = CatchupStateStore(_ref.read(sharedPreferencesProvider));
    final saved = NotificationStateStore(
      _ref.read(sharedPreferencesProvider),
    ).readTokenRecord();
    final sameSession =
        saved != null &&
        saved.authType == authType.name &&
        saved.endpoint == _serverId() &&
        saved.identityEpoch == controls.identityEpoch &&
        saved.catalogServerId == controls.catalogServerId &&
        switch (authType) {
          AuthType.uiLogin =>
            saved.originalRefreshToken == creds?.uiRefreshToken ||
                (saved.refreshToken == creds?.uiRefreshToken &&
                    saved.accessToken == creds?.uiAccessToken),
          AuthType.basic => saved.basicCredential == basicToken,
          AuthType.simpleLogin =>
            saved.simpleCookie == creds?.simpleLoginCookie,
          AuthType.none => true,
        };
    return BackgroundTokenRecord(
      notificationSessionId: sameSession && saved.notificationSessionId != null
          ? saved.notificationSessionId
          : const Uuid().v4(),
      gen: 0,
      authType: authType.name,
      endpoint: _serverId(),
      identityEpoch: controls.identityEpoch,
      catalogServerId: controls.catalogServerId,
      originalRefreshToken: creds?.uiRefreshToken,
      accessToken: creds?.uiAccessToken,
      refreshToken: creds?.uiRefreshToken,
      basicCredential: basicToken,
      simpleCookie: creds?.simpleLoginCookie,
      extraHeaders: Map<String, String>.from(
        _ref.read(customHttpHeadersProvider).value ?? const {},
      ),
    );
  }

  bool acceptsNotification(NotificationPayload payload) {
    if (_ref.read(authCredentialsStoreProvider.notifier).identityChanging) {
      return false;
    }
    final config = NotificationStateStore(
      _ref.read(sharedPreferencesProvider),
    ).readConfig();
    return config != null &&
        config.matchesToken(_tokenRecord()) &&
        payload.matchesConfig(config);
  }

  Future<void> sync() async {
    await withBackgroundScheduleLock(() async {
      final newChapters = _ref
          .read(notificationsNewChaptersEnabledProvider)
          .ifNull();
      final appUpdates = _ref
          .read(notificationsAppUpdatesEnabledProvider)
          .ifNull();
      final extUpdates = _ref
          .read(notificationsExtensionUpdatesEnabledProvider)
          .ifNull();
      final store = await NotificationStateStore.open();

      final appVersion = (await PackageInfo.fromPlatform()).version;
      var token = _tokenRecord();
      final saved = store.readTokenRecord();
      final controls = CatchupStateStore(_ref.read(sharedPreferencesProvider));
      final identityEpoch = controls.identityEpoch;
      if (controls.identityAuthorized &&
          store.readConfig()?.identityEpoch == controls.identityEpoch &&
          saved != null &&
          saved.identityEpoch == controls.identityEpoch &&
          saved.catalogServerId == controls.catalogServerId &&
          saved.originalRefreshToken != null &&
          (saved.originalRefreshToken == token.refreshToken ||
              (saved.accessToken == token.accessToken &&
                  saved.refreshToken == token.refreshToken)) &&
          saved.endpoint == token.endpoint &&
          saved.authType == token.authType &&
          saved.authType == 'uiLogin' &&
          saved.gen > 0 &&
          saved.accessToken != null &&
          saved.refreshToken != null) {
        final savedExpiry = decodeJwtExp(saved.accessToken!);
        final currentExpiry = token.accessToken == null
            ? null
            : decodeJwtExp(token.accessToken!);
        if (savedExpiry != null &&
            (currentExpiry == null || !currentExpiry.isAfter(savedExpiry))) {
          final credentials = _ref.read(authCredentialsStoreProvider.notifier);
          final epoch = credentials.serverEpoch;
          final adopted = await credentials.refreshUiLoginTokens(
            accessToken: saved.accessToken!,
            refreshToken: saved.refreshToken!,
            originalRefreshToken: token.refreshToken!,
            forEpoch: epoch,
          );
          if (!adopted ||
              credentials.identityChanging ||
              credentials.serverEpoch != epoch ||
              !controls.identityAuthorized ||
              controls.identityEpoch != identityEpoch) {
            return;
          }
          token = saved.copyWith(
            notificationSessionId: token.notificationSessionId,
          );
        }
      }
      final config = NotificationWorkerConfig(
        sessionFingerprint: notificationIdentityFingerprint(token),
        detectionKey: _detectionKey(token),
        serverId: _serverId(),
        endpoint: _endpoint(),
        newChaptersEnabled: newChapters,
        includedCategoryIds: _ids(
          _ref.read(notificationsCategoriesIncludeProvider),
        ),
        excludedCategoryIds: _ids(
          _ref.read(notificationsCategoriesExcludeProvider),
        ),
        hideContent: _ref.read(notificationsHideContentProvider).ifNull(),
        appUpdatesEnabled: appUpdates,
        extensionUpdatesEnabled: extUpdates,
        appVersion: appVersion,
        identityEpoch: token.identityEpoch!,
        wifiOnly: _ref.read(notificationsWifiOnlyProvider) ?? true,
        chargingOnly: _ref.read(notificationsChargingOnlyProvider) ?? false,
        intervalHours: _ref.read(notificationsCheckIntervalHoursProvider) ?? 6,
        catalogServerId: token.catalogServerId,
        verifiedAddress: _ref.read(offlineActiveProvider)
            ? _ref.read(currentServerAddressProvider)
            : null,
      );
      await store.writeTokenRecord(token);
      await store.writeConfig(config);

      if (!newChapters) await store.clearState();
      // A network handover leaves chapters fetched meanwhile unchecked until
      // the periodic run; ask for one check soon instead.
      if (store.catchUpPending) {
        if (newChapters && isAndroidNative) {
          await Workmanager().registerOneOffTask(
            kNewChapterCatchUpName,
            kNewChapterCheckTask,
            initialDelay: kCatchUpCheckDelay,
            constraints: catchUpCheckConstraints(config),
            existingWorkPolicy: ExistingWorkPolicy.keep,
          );
        }
        await store.clearCatchUp();
      }
    });
    await reconcileBackgroundSchedule();
  }

  /// Requests Android notification permission before enabling and reconciling scheduling.
  Future<void> requestPermissionAndSync() async {
    if (!isAndroidNative) return;
    final service = LocalNotificationService();
    await service.init();
    await service.requestPermission();
    await sync();
  }

  /// Uses a separate unique-work name so manual checks cannot suppress periodic scheduling.
  Future<void> checkNow() async {
    if (!isAndroidNative) return;
    await sync();
    await Workmanager().registerOneOffTask(
      kNewChapterCheckNowName,
      kNewChapterCheckTask,
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingWorkPolicy.replace,
    );
  }

  Set<int> _ids(List<String>? raw) => {
    for (final s in raw ?? const <String>[]) int.parse(s),
  };
}

/// Leaves the re-verification that follows a handover time to authorize the
/// background run before it starts.
const kCatchUpCheckDelay = Duration(minutes: 1);

/// The periodic check's network and charging rules, so a catch-up never
/// runs where the user would not let the regular one.
@visibleForTesting
Constraints catchUpCheckConstraints(NotificationWorkerConfig config) =>
    Constraints(
      networkType: config.wifiOnly
          ? NetworkType.unmetered
          : NetworkType.connected,
      requiresCharging: config.chargingOnly,
      requiresBatteryNotLow: true,
    );

final notificationsControllerProvider = Provider<NotificationsController>(
  (ref) => NotificationsController(ref),
);
