// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../constants/enum.dart';
import '../../../global_providers/global_providers.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/network/check_retry.dart';
import '../../../utils/network/graphql_errors.dart';
import '../../account/data/account_repository.dart';
import '../../auth/data/auth_credentials_store.dart';
import '../../local_server/data/local_server_controller.dart';
import '../../settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import 'background/catchup_work_spec.dart';
import 'graphql/__generated__/server_identity.graphql.dart';
import 'offline_server_identity.dart';
import 'offline_storage_identity.dart';
import 'server_reachability.dart';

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

/// How long a verification stands while the socket seems connected: one whose
/// server vanished without closing it can seem so for a while.
const identityCheckMaxAge = Duration(hours: 1);

final _identityCheckBackoffProvider = Provider<CheckRetryBackoff>(
  (ref) => CheckRetryBackoff(),
);

/// The id of the server and account in use, verified by asking the server.
/// Offline work is authorized until a verification proves another server or
/// account, or the server refuses it; one that got no answer proves nothing.
/// Verified when the account or the address changes, at the startup passes and
/// after a reconnection of the socket; while the socket stays connected, a new
/// access token verifies again only past [identityCheckMaxAge].
final verifiedServerInstanceIdProvider = FutureProvider<String>(
  (ref) async {
    final backoff = ref.read(_identityCheckBackoffProvider);
    try {
      final id = await _verifyServerInstanceId(ref);
      backoff.succeeded();
      return id;
    } catch (_) {
      // Without a verified sign-in there is nothing to ask; the sign-in
      // verifies again.
      if (ref.mounted &&
          (ref.read(authTypeKeyProvider) != AuthType.uiLogin ||
              ref.read(authCredentialsStoreProvider).value?.accountBinding !=
                  null)) {
        final retry = Timer(backoff.nextDelay(), () {
          // Verified again by a startup pass once the server answers.
          if (!ref.read(serverUnreachableProvider)) ref.invalidateSelf();
        });
        ref.onDispose(retry.cancel);
      }
      rethrow;
    }
  },
  // While Riverpod retries, `future` stays pending: the startup pass would
  // wait for every attempt instead of getting the failure.
  retry: (_, _) => null,
);

Future<String> _verifyServerInstanceId(Ref ref) async {
  final preferences = ref.watch(sharedPreferencesProvider);
  // Verified through the active address; recorded under the identity one.
  final address = ref.watch(currentServerAddressProvider);
  final identityAddress = ref.watch(serverIdentityAddressProvider);
  final authType = ref.watch(authTypeKeyProvider);
  final localServer = ref.watch(localServerEnabledProvider);
  final repository = ref.watch(offlineServerIdentityRepositoryProvider);
  final session = await ref.watch(
    authCredentialsStoreProvider.selectAsync(
      (value) => (
        epoch: value.sessionEpoch,
        changing: value.sessionChanging,
        binding: value.accountBinding,
      ),
    ),
  );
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
  final binding = session.binding;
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
    final committed = await store.commitForSession(sessionEpoch, () async {
      if (!valid()) {
        throw StateError('Server identity changed during verification');
      }
      if (!localServer) {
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
    return id;
  } catch (error) {
    // Android cuts the network of an app in the background: revoking then
    // would stop the background downloads until the app is opened again.
    if (!isUnansweredCheck(error) && valid()) {
      await store.commitForSession(sessionEpoch, () async {
        if (valid()) await controls.setIdentityAuthorized(false);
      });
    }
    rethrow;
  }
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

/// Whether a check failed because no server answered it.
bool isUnansweredCheck(Object error) => isConnectionError(
  error is OperationMessageException ? error.exception : error,
);

String? cachedServerIdForFailure({
  required Object error,
  required String currentAddress,
  required String? cachedAddress,
  required String? cachedId,
}) {
  if (!isUnansweredCheck(error) ||
      cachedAddress != currentAddress ||
      cachedId == null ||
      cachedId.isEmpty) {
    return null;
  }
  return cachedId;
}
