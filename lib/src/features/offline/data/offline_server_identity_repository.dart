// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../constants/db_keys.dart';
import '../../../constants/endpoints.dart';
import '../../../constants/enum.dart';
import '../../../global_providers/global_providers.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/network/endpoint_selection.dart';
import '../../../utils/network/graphql_errors.dart';
import '../../../utils/network/server_instance_pin.dart';
import '../../account/data/account_repository.dart';
import '../../auth/data/auth_credentials_store.dart';
import '../../auth/data/custom_headers_store.dart';
import '../../local_server/data/local_server_controller.dart';
import '../../settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'background/catchup_work_spec.dart';
import 'graphql/__generated__/server_identity.graphql.dart';
import 'offline_server_identity.dart';
import 'offline_storage_identity.dart';

part 'offline_server_identity_repository.g.dart';

class OfflineServerIdentityRepository {
  const OfflineServerIdentityRepository(this.client);

  final GraphQLClient client;

  Future<String?> read() => client
      .query$OfflineServerIdentity(
        Options$Query$OfflineServerIdentity(
          variables: Variables$Query$OfflineServerIdentity(
            key: kTsumiruServerIdMetaKey,
          ),
        ),
      )
      .getData((data) => data.metas.nodes.firstOrNull?.value);

  Future<void> write(String value) => client
      .mutate$SetOfflineServerIdentity(
        Options$Mutation$SetOfflineServerIdentity(
          variables: Variables$Mutation$SetOfflineServerIdentity(
            key: kTsumiruServerIdMetaKey,
            value: value,
          ),
        ),
      )
      .getData((data) => data.setGlobalMeta?.meta.value);

  /// The server's `aboutServer.instanceId`; null on a server without the
  /// field (see server_instance_pin.dart).
  Future<String?> instanceId() async {
    final result = await client.query$ServerInstanceId(
      Options$Query$ServerInstanceId(fetchPolicy: FetchPolicy.networkOnly),
    );
    if (result.hasException) return null;
    final id = result.parsedData?.aboutServer.instanceId;
    return id == null || id.isEmpty ? null : id;
  }

  Future<String> resolve() => resolveServerInstanceId(
    read: read,
    write: write,
    create: createServerInstanceId,
  );
}

Future<String> resolveServerInstanceId({
  required Future<String?> Function() read,
  required Future<void> Function(String value) write,
  required String Function() create,
}) async {
  final existing = await read();
  if (existing != null && existing.isNotEmpty) return existing;
  await write(create());
  final stored = await read();
  if (stored == null || stored.isEmpty) {
    throw StateError('Server identity was not persisted');
  }
  return stored;
}

@riverpod
OfflineServerIdentityRepository offlineServerIdentityRepository(Ref ref) =>
    OfflineServerIdentityRepository(ref.watch(graphQlClientProvider));

@riverpod
String currentServerAddress(Ref ref) => serverAddress(
  baseUrl: ref.watch(serverUrlProvider),
  port: ref.watch(serverPortProvider),
  addPort: ref.watch(serverPortToggleProvider).ifNull(),
);

/// See [identityBaseUrl].
@riverpod
String? serverIdentityBaseUrl(Ref ref) => identityBaseUrl(
  active: ref.watch(serverUrlProvider),
  external: ref.watch(serverExternalUrlProvider),
);

/// The address background state is bound to; a LAN/external switch keeps it.
@riverpod
String serverIdentityAddress(Ref ref) => serverAddress(
  baseUrl: ref.watch(serverIdentityBaseUrlProvider),
  port: ref.watch(serverPortProvider),
  addPort: ref.watch(serverPortToggleProvider).ifNull(),
);

@riverpod
Set<String> knownServerAddresses(Ref ref) {
  final port = ref.watch(serverPortProvider);
  final addPort = ref.watch(serverPortToggleProvider).ifNull();
  final external = ref.watch(serverExternalUrlProvider);
  final lan = ref.watch(serverLanUrlProvider);
  return {
    ref.watch(currentServerAddressProvider),
    if (external != null && external.isNotEmpty)
      serverAddress(baseUrl: external, port: port, addPort: addPort),
    if (lan != null && lan.isNotEmpty)
      serverAddress(baseUrl: lan, port: port, addPort: addPort),
  };
}

final verifiedServerInstanceIdProvider = FutureProvider<String>((ref) async {
  final preferences = ref.watch(sharedPreferencesProvider);
  // Verified through the active address; recorded under the identity one.
  final address = ref.watch(currentServerAddressProvider);
  final identityAddress = ref.watch(serverIdentityAddressProvider);
  final authType = ref.watch(authTypeKeyProvider);
  final localServer = ref.watch(localServerEnabledProvider);
  final repository = ref.watch(offlineServerIdentityRepositoryProvider);
  final credentials = await ref.watch(authCredentialsStoreProvider.future);
  final store = ref.read(authCredentialsStoreProvider.notifier);
  final sessionEpoch = store.sessionEpoch;
  final controls = CatchupStateStore(preferences);
  final identityEpoch = controls.identityEpoch;
  final current = store.captureSession();
  bool valid() =>
      ref.mounted &&
      current() &&
      !controls.identityChanging &&
      controls.identityEpoch == identityEpoch &&
      ref.read(currentServerAddressProvider) == address &&
      ref.read(serverIdentityAddressProvider) == identityAddress;
  if (!valid()) throw StateError('Authentication session changed');
  final binding = credentials.accountBinding;
  if (authType == AuthType.uiLogin && binding == null) {
    throw StateError('Account identity has not been verified');
  }
  try {
    if (authType == AuthType.uiLogin && binding!.userId != null) {
      final user = await AccountRepository(repository.client).current();
      if (!valid() || user?.id != binding.userId) {
        throw StateError('The server returned a different account');
      }
    }
    final id = await repository.resolve();
    if (!valid()) {
      throw StateError('Server identity changed during verification');
    }
    if (authType == AuthType.uiLogin && id != binding!.catalogId) {
      throw StateError('The server returned a different catalogue');
    }
    // Read before this verification replaces the last seen one.
    final proven = localServer
        ? null
        : provenCatalogueId(
            preferences,
            identityAddress,
            lastSeen:
                {
                  identityAddress,
                  ...ref.read(knownServerAddressesProvider),
                }.contains(
                  preferences.getString(
                    offlineLastServerAddressKey(preferences),
                  ),
                )
                ? preferences.getString(offlineLastServerIdKey(preferences))
                : null,
          );
    // With UI login the account and catalogue checks above prove the server;
    // otherwise its catalogue must be the one already proven, if any.
    final vouched =
        authType == AuthType.uiLogin || proven == null || proven == id;
    final committed = await store.commitForSession(sessionEpoch, () async {
      if (!valid()) {
        throw StateError('Server identity changed during verification');
      }
      if (!localServer) {
        await keepProvenCatalogueId(
          preferences,
          identityAddress,
          vouched ? id : proven,
        );
        await preferences.setString(offlineLastServerIdKey(preferences), id);
        await preferences.setString(
          offlineLastServerAddressKey(preferences),
          identityAddress,
        );
      }
      await controls.setIdentityAuthorized(true);
      await controls.setLaunchHold(false);
    });
    if (!committed) throw StateError('Authentication session changed');
    // From now on an address must answer this server's instance id. The app's
    // own local server is not recorded: it would replace the remote server's.
    if (!localServer && vouched) {
      unawaited(
        pinVerifiedServerInstance(
          repository: repository,
          preferences: preferences,
          externalUrl:
              ref.read(serverExternalUrlProvider) ?? DBKeys.serverUrl.initial,
          readOpenly: () async => (await probeServer(
            Endpoints.baseApi(
              baseUrl: ref.read(serverUrlProvider),
              port: ref.read(serverPortProvider),
              addPort: ref.read(serverPortToggleProvider).ifNull(),
              appendApiToUrl: false,
            ),
            customHeaders: await ref.read(customHttpHeadersProvider.future),
          )).instanceId,
          isCurrent: valid,
        ),
      );
    }
    return id;
  } catch (_) {
    if (valid()) {
      await store.commitForSession(sessionEpoch, () async {
        if (valid()) await controls.setIdentityAuthorized(false);
      });
    }
    rethrow;
  }
});

/// Pins the instance id of a server just verified. [readOpenly] must read the
/// same id without credentials, as every later check does: Basic auth hides
/// it, and pinning it would refuse the user's own server. A server without
/// the field, or a failure, pins nothing. An id already pinned for this
/// address is never replaced: only the user can accept another server there.
Future<void> pinVerifiedServerInstance({
  required OfflineServerIdentityRepository repository,
  required SharedPreferences preferences,
  required String externalUrl,
  required Future<String?> Function() readOpenly,
  required bool Function() isCurrent,
}) async {
  bool pinned() => pinnedServerInstanceId(preferences, externalUrl) != null;
  if (pinned()) return;
  try {
    final id = await repository.instanceId();
    if (id == null || !isCurrent()) return;
    if (await readOpenly() == id && isCurrent() && !pinned()) {
      await pinServerInstanceId(preferences, externalUrl, id);
    }
  } catch (_) {}
}

@riverpod
Future<String> serverInstanceId(Ref ref) async {
  final preferences = ref.watch(sharedPreferencesProvider);
  final authType = ref.watch(authTypeKeyProvider);
  final verified = ref.watch(verifiedServerInstanceIdProvider);
  if (authType == AuthType.uiLogin) {
    final credentials = await ref.watch(authCredentialsStoreProvider.future);
    if (credentials.sessionChanging || credentials.accountBinding == null) {
      throw StateError('Account identity has not been verified');
    }
    return credentials.accountBinding!.catalogId;
  }
  if (!verified.isLoading && verified.asData != null) {
    return verified.requireValue;
  }
  final cachedId = preferences.getString(offlineLastServerIdKey(preferences));
  final cachedAddress = preferences.getString(
    offlineLastServerAddressKey(preferences),
  );
  if (cachedId != null &&
      cachedId.isNotEmpty &&
      ref.watch(knownServerAddressesProvider).contains(cachedAddress)) {
    return cachedId;
  }
  return ref.watch(verifiedServerInstanceIdProvider.future);
}

String? cachedServerIdForFailure({
  required Object error,
  required String currentAddress,
  required String? cachedAddress,
  required String? cachedId,
}) {
  final cause = error is OperationMessageException ? error.exception : error;
  if (!isConnectionError(cause) ||
      cachedAddress != currentAddress ||
      cachedId == null ||
      cachedId.isEmpty) {
    return null;
  }
  return cachedId;
}
