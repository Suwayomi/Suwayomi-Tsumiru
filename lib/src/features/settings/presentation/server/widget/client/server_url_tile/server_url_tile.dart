// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../../../constants/db_keys.dart';
import '../../../../../../../constants/endpoints.dart';
import '../../../../../../../features/account/data/signed_out.dart';
import '../../../../../../../features/auth/data/auth_credentials_store.dart';
import '../../../../../../../features/auth/data/auth_state.dart';
import '../../../../../../../features/auth/data/custom_headers_store.dart';
import '../../../../../../../global_providers/global_providers.dart';
import '../../../../../../../utils/crash/diagnostics.dart';
import '../../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../../utils/misc/single_flight.dart';
import '../../../../../../../utils/mixin/shared_preferences_client_mixin.dart';
import '../../../../../../../utils/network/endpoint_selection.dart';
import '../../../../../../../utils/network/first_endpoint_selection.dart';
import '../../../../../../../utils/network/server_instance_lock.dart';
import '../../../../../../../utils/network/server_instance_pin.dart';
import '../../../../../../../widgets/input_popup/domain/settings_prop_type.dart';
import '../../../../../../../widgets/input_popup/settings_prop_tile.dart';
import '../../../../../../../widgets/popup_widgets/confirm_action.dart';
import '../../../../../../about/data/hosted_web_update.dart';
import '../../../../../../local_server/data/local_server_controller.dart';
import '../../../../../../offline/data/background/background_download_controller_shim.dart';
import '../../../../connection/prompt_sign_in.dart';
import '../../credential_popup/credentials_popup.dart';
import '../server_port_tile/server_port_tile.dart';
import 'hosted_base_uri.dart';
import 'server_search_button.dart';
import 'web_default_server_url.dart';

part 'server_url_tile.g.dart';

@riverpod
class ServerUrl extends _$ServerUrl with SharedPreferenceClientMixin<String> {
  @override
  String? build() {
    if (ref.watch(localServerEnabledProvider)) {
      return ref.watch(localServerActiveUrlProvider);
    }
    return initialize(
      DBKeys.serverUrl,
      initial: kIsWeb ? webInitialServerUrl() : DBKeys.serverUrl.initial,
    );
  }

  @override
  Future<void> update(String? value) async {
    if (value == state) return;
    final lease = ref.keepAlive();
    try {
      await ref.read(backgroundDownloadControllerProvider).changeIdentity(
        () async {
          if (_isDifferentHost(state, value)) {
            await clearCredentialsForServerChange(ref);
          }
          super.update(value);
        },
      );
    } finally {
      lease.close();
    }
  }

  Future<void> setActive(String? value, {bool Function()? isCurrent}) async {
    if (value == state || isCurrent?.call() == false) return;
    final lease = ref.keepAlive();
    try {
      await ref.read(backgroundDownloadControllerProvider).changeIdentity(
        () async {
          if (isCurrent?.call() == false) return;
          super.update(value);
        },
        preserveSession: true,
      );
    } finally {
      lease.close();
    }
  }
}

/// Migrates the legacy single URL on first read.
@riverpod
class ServerExternalUrl extends _$ServerExternalUrl
    with SharedPreferenceClientMixin<String> {
  @override
  String? build() {
    if (ref.watch(localServerEnabledProvider)) {
      return ref.watch(localServerActiveUrlProvider);
    }
    final prefs = ref.watch(sharedPreferencesProvider);
    return initialize(
      DBKeys.serverExternalUrl,
      initial:
          prefs.getString(DBKeys.serverUrl.name) ??
          (kIsWeb ? webInitialServerUrl() : DBKeys.serverUrl.initial),
    );
  }

  Future<void> migrateLegacyPort() async {
    if (ref.read(serverPortToggleProvider) != true) return;
    final lease = ref.keepAlive();
    try {
      await ref.read(backgroundDownloadControllerProvider).changeIdentity(
        () async {
          if (ref.read(serverPortToggleProvider) != true) return;
          final String url = state ?? DBKeys.serverUrl.initial;
          final port = ref.read(serverPortProvider);
          if (port != null && url.isNotBlank) {
            final merged = Endpoints.baseApi(
              baseUrl: url,
              port: port,
              addPort: true,
              appendApiToUrl: false,
            );
            super.update(merged);
            ref.read(serverPortToggleProvider.notifier)
                .updateWithPreviousState((_) => false);
            await ref.read(serverUrlProvider.notifier).setActive(merged);
          } else {
            ref.read(serverPortToggleProvider.notifier)
                .updateWithPreviousState((_) => false);
          }
        },
        preserveSession: true,
      );
    } finally {
      lease.close();
    }
  }

  @override
  Future<void> update(String? value) async {
    final normalised = _normaliseUrl(value);
    if (normalised == state) return;
    final lease = ref.keepAlive();
    try {
      await ref.read(backgroundDownloadControllerProvider).changeIdentity(
        () async {
          if (_isDifferentHost(state, normalised)) {
            await clearCredentialsForServerChange(ref);
          }
          super.update(normalised);
          await ref.read(serverUrlProvider.notifier).setActive(normalised);
        },
      );
    } finally {
      lease.close();
    }
  }

  /// Accepts another server at the current address, such as one whose data
  /// was reset: signs out, so it is never sent the previous server's
  /// credentials, and lets the next verification record it. The LAN address
  /// stays: a server set up again usually keeps it.
  Future<void> acceptServerAtAddress() async {
    final lease = ref.keepAlive();
    try {
      await ref
          .read(backgroundDownloadControllerProvider)
          .changeIdentity(
            () => clearCredentialsForServerChange(ref, keepLanUrl: true),
          );
    } finally {
      lease.close();
    }
  }

  Future<void> replaceForHostedServer(String target) async {
    final lease = ref.keepAlive();
    try {
      await ref.read(backgroundDownloadControllerProvider).changeIdentity(
        () async {
          await clearCredentialsForServerChange(ref);
          super.update(target);
          await ref.read(serverUrlProvider.notifier).setActive(target);
        },
      );
    } finally {
      lease.close();
    }
  }
}

/// LAN address for the same server; changing it preserves the shared credentials.
@riverpod
class ServerLanUrl extends _$ServerLanUrl
    with SharedPreferenceClientMixin<String> {
  @override
  String? build() {
    if (ref.watch(localServerEnabledProvider)) return null;
    return initialize(DBKeys.serverLanUrl);
  }

  @override
  void update(String? value) {
    super.update(_normaliseUrl(value));
  }
}

String webInitialServerUrl() {
  final candidate = webDefaultServerUrl(readHostedBaseUri());
  final parsed = Uri.tryParse(candidate);
  if (parsed != null && parsed.hasScheme && parsed.host.isNotEmpty) {
    return candidate;
  }
  return Uri.base.origin;
}

String? _normaliseUrl(String? value) => normaliseServerUrl(value);

/// Handles asynchronous connectivity failures, including missing D-Bus in sandboxed Linux.
@visibleForTesting
StreamSubscription<List<ConnectivityResult>> listenToConnectivity(
  Stream<List<ConnectivityResult>> changes,
  void Function() onChange,
) => changes.listen((_) => onChange(), onError: (_) {}, cancelOnError: false);

@Riverpod(keepAlive: true)
class ServerEndpointResolver extends _$ServerEndpointResolver {
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  final _flight = SingleFlight();

  /// Bumped by every selection, so a late LAN answer from an older one is ignored.
  int _generation = 0;

  @override
  String? build() {
    if (ref.watch(localServerEnabledProvider)) {
      ref.read(firstEndpointSelectionProvider).settle();
      return ref.watch(localServerActiveUrlProvider);
    }
    final external =
        ref.watch(serverExternalUrlProvider) ?? DBKeys.serverUrl.initial;
    // Settled once the first selection is over, whatever its outcome.
    final firstSelection = ref.read(firstEndpointSelectionProvider)..announce();
    if (ref.watch(hostedWebProvider)) {
      firstSelection.settle();
      return external;
    }
    ref.watch(serverLanUrlProvider);
    ref.watch(
      authCredentialsStoreProvider.select(
        (value) => (
          value.value?.sessionEpoch ?? 0,
          value.value?.sessionChanging ?? false,
        ),
      ),
    );
    // Connectivity plugins or D-Bus may be unavailable; startup selection must still work.
    try {
      _connectivitySubscription ??= listenToConnectivity(
        Connectivity().onConnectivityChanged,
        () {
          ServerInstanceLock.instance.networkChanged();
          unawaited(refresh(trigger: 'connectivity'));
        },
      );
    } catch (_) {}
    // Rebuilds also dispose; clear the field so the next build subscribes again.
    ref.onDispose(() {
      _connectivitySubscription?.cancel();
      _connectivitySubscription = null;
    });
    Future.microtask(() => refresh(trigger: 'startup'));
    return external;
  }

  /// Callers arriving during a probe await it, so a connection-failure
  /// handover reads the endpoint that probe selects rather than the stale one.
  Future<void> refresh({String trigger = 'connection-failure'}) {
    final firstSelection = ref.read(firstEndpointSelectionProvider);
    if (ref.read(hostedWebProvider) || ref.read(localServerEnabledProvider)) {
      firstSelection.settle();
      return Future<void>.value();
    }
    var attemptTrigger = trigger;
    final run = _flight.run(() async {
      final rerun = await _refreshOnce(attemptTrigger);
      attemptTrigger = 'settings-changed';
      return rerun;
    });
    unawaited(
      run
          .then((_) {}, onError: (Object _) {})
          .whenComplete(firstSelection.settle),
    );
    return run;
  }

  /// Returns true when the inputs changed mid-probe and selection must run again.
  Future<bool> _refreshOnce(String trigger) async {
    final credentials = ref.read(authCredentialsStoreProvider.notifier);
    if (credentials.sessionChanging) return false;
    final epoch = credentials.sessionEpoch;
    final external =
        ref.read(serverExternalUrlProvider) ?? DBKeys.serverUrl.initial;
    final lan = ref.read(serverLanUrlProvider);
    bool current() =>
        ref.mounted &&
        !credentials.sessionChanging &&
        credentials.sessionEpoch == epoch &&
        (ref.read(serverExternalUrlProvider) ?? DBKeys.serverUrl.initial) ==
            external &&
        ref.read(serverLanUrlProvider) == lan;
    // Inputs that changed mid-probe make the selection stale, so it runs again.
    bool inputsChanged() =>
        ref.mounted && !credentials.sessionChanging && !current();
    final customHeaders = ref.read(customHttpHeadersProvider).value;
    final generation = ++_generation;
    try {
      final watch = Stopwatch()..start();
      final race = await selectServerEndpoint(
        externalUrl: external,
        lanUrl: lan,
        customHeaders: customHeaders,
        expectedInstanceId: pinnedServerInstanceId(
          ref.read(sharedPreferencesProvider),
          external,
        ),
        onProbe: ServerInstanceLock.instance.recorder(),
      );
      watch.stop();
      if (!current()) return inputsChanged();
      final selected = race.selected;
      final previous = ref.read(serverUrlProvider);
      // Every failing request asks for a selection, so an outage would log
      // one line per request; a failure that keeps the address adds nothing
      // to the request's own http-retry line.
      final quietFailure =
          trigger == 'connection-failure' && selected == previous;
      if (!quietFailure &&
          (_normaliseUrl(lan) != null || selected != previous)) {
        recordDiagnostic(
          '[${DateTime.now().toIso8601String()}] endpoint: trigger=$trigger '
          'lan=${race.lanDiagnostic} probeMs=${watch.elapsedMilliseconds} '
          'selected=${selected == external ? 'external' : 'lan'}'
          '${selected == previous ? '' : ' switched'}\n',
        );
      }
      await ref
          .read(serverUrlProvider.notifier)
          .setActive(selected, isCurrent: current);
      if (current()) state = selected;
      final pendingLan = race.pendingLan;
      if (pendingLan != null) {
        unawaited(
          _moveToLanWhenItAnswers(
            pendingLan,
            lan: _normaliseUrl(lan)!,
            generation: generation,
            current: current,
          ),
        );
      }
      return inputsChanged();
    } catch (_) {
      // A rerun on the new inputs supersedes this attempt's failure.
      if (inputsChanged()) return true;
      rethrow;
    }
  }

  /// Moves the session to the LAN when its probe confirms after the external
  /// address was selected, unless a newer selection or input change came first.
  /// Rare (a LAN slower than the external address plus [kLanGrace]), and the
  /// same session-preserving handover as a Wi-Fi switch: requests already sent
  /// finish on the external address, later ones use the LAN.
  Future<void> _moveToLanWhenItAnswers(
    Future<bool> pendingLan, {
    required String lan,
    required int generation,
    required bool Function() current,
  }) async {
    if (!await pendingLan) return;
    bool stillCurrent() => generation == _generation && current();
    // The selection's own flight may still be running; once it ends, this
    // move runs in a flight of its own so no selection interleaves with it.
    while (stillCurrent()) {
      var ran = false;
      try {
        await _flight.run(() async {
          ran = true;
          if (!stillCurrent() || ref.read(serverUrlProvider) == lan) {
            return false;
          }
          recordDiagnostic(
            '[${DateTime.now().toIso8601String()}] endpoint: trigger=late-lan '
            'lan=reachable selected=lan switched\n',
          );
          await ref
              .read(serverUrlProvider.notifier)
              .setActive(lan, isCurrent: stillCurrent);
          if (stillCurrent()) state = lan;
          return false;
        });
      } catch (_) {
        return;
      }
      if (ran) return;
    }
  }
}

bool _isDifferentHost(String? a, String? b) {
  if (a == null || b == null || a == b) return false;
  final ua = Uri.tryParse(a);
  final ub = Uri.tryParse(b);
  if (ua == null || ub == null) return true;
  return ua.scheme != ub.scheme || ua.host != ub.host || ua.port != ub.port;
}

bool _isDifferentServerBase(String? a, String? b) {
  if (a == null || b == null || a == b) return false;
  final na = normaliseServerUrl(a);
  final nb = normaliseServerUrl(b);
  if (na == nb) return false;
  if (na == null || nb == null) return true;
  if (_isDifferentHost(na, nb)) return true;
  final ua = Uri.tryParse(na);
  final ub = Uri.tryParse(nb);
  if (ua == null || ub == null) return true;
  return ua.path != ub.path;
}

/// Clears credentials and bumps the epoch so an endpoint change cannot leak them to another server.
Future<void> clearCredentialsForServerChange(
  Ref ref, {
  bool keepLanUrl = false,
}) async {
  await ref.read(signedOutProvider.notifier).set(true);
  ref.read(needsReauthProvider.notifier).set(false);
  await ref.read(credentialsProvider.notifier).set(null);
  await ref
      .read(authCredentialsStoreProvider.notifier)
      .clearAllForServerSwitch();
  if (!keepLanUrl) ref.read(serverLanUrlProvider.notifier).update(null);
  final preferences = ref.read(sharedPreferencesProvider);
  await forgetProvenCatalogueId(preferences);
  await forgetRecordedServer(preferences);
}

Future<void> repairHostedServerAddress(
  ProviderContainer container, {
  String? pageBase,
}) async {
  final target =
      _normaliseUrl(pageBase ?? webInitialServerUrl()) ?? webInitialServerUrl();
  final currentExternal = container.read(serverExternalUrlProvider);
  final currentUrl = container.read(serverUrlProvider);
  final currentLan = container.read(serverLanUrlProvider);
  final portToggleOn = container.read(serverPortToggleProvider) == true;
  if (currentExternal == target &&
      currentUrl == target &&
      currentLan == null &&
      !portToggleOn) {
    return;
  }
  final differentExternal = _isDifferentServerBase(currentExternal, target);
  final staleActiveLan =
      !differentExternal &&
      currentLan != null &&
      !_isDifferentServerBase(currentUrl, currentLan);
  final differentServer =
      differentExternal ||
      (_isDifferentServerBase(currentUrl, target) && !staleActiveLan);
  if (differentServer) {
    await container
        .read(serverExternalUrlProvider.notifier)
        .replaceForHostedServer(target);
  } else {
    if (currentExternal != target) {
      container
          .read(serverExternalUrlProvider.notifier)
          .updateWithPreviousState((_) => target);
    }
    if (currentUrl != target) {
      container
          .read(serverUrlProvider.notifier)
          .updateWithPreviousState((_) => target);
    }
  }
  if (container.read(serverLanUrlProvider) != null) {
    container
        .read(serverLanUrlProvider.notifier)
        .updateWithPreviousState((_) => null);
  }
  if (portToggleOn) {
    container
        .read(serverPortToggleProvider.notifier)
        .updateWithPreviousState((_) => false);
  }
}

class ServerUrlTile extends ConsumerWidget {
  const ServerUrlTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final localOn = ref.watch(localServerEnabledProvider);
    final prefs = ref.watch(sharedPreferencesProvider);
    final serverUrl = localOn
        ? (prefs.getString(DBKeys.serverExternalUrl.name) ??
              prefs.getString(DBKeys.serverUrl.name) ??
              DBKeys.serverUrl.initial as String)
        : ref.watch(serverExternalUrlProvider);
    return SettingsPropTile(
      title: context.l10n.serverUrl,
      subtitle: serverUrl,
      type: SettingsPropType<void>.textField(
        hintText: context.l10n.serverUrlHintText,
        value: serverUrl,
        onChanged: (value) async {
          if (_isDifferentHost(serverUrl, _normaliseUrl(value))) {
            final confirmed = await confirmAction(
              context,
              title: context.l10n.confirmServerOriginTitle,
              message: context.l10n.confirmServerOriginMessage,
              action: context.l10n.save,
            );
            if (!confirmed || !context.mounted) return;
          }
          stayOnConnectionAfterIdentityChange();
          await ref.read(serverExternalUrlProvider.notifier).update(value);
          return;
        },
      ),
    );
  }
}

class ServerLanUrlTile extends ConsumerWidget {
  const ServerLanUrlTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final serverUrl = ref.watch(serverLanUrlProvider);
    return SettingsPropTile(
      title: context.l10n.serverLanUrl,
      subtitle: serverUrl ?? context.l10n.serverLanUrlOptional,
      trailing: !kIsWeb ? const ServerSearchButton() : null,
      type: SettingsPropType<void>.textField(
        hintText: context.l10n.serverLanUrlHintText,
        value: serverUrl,
        onChanged: (value) async {
          ref.read(serverLanUrlProvider.notifier).update(value);
        },
      ),
    );
  }
}
