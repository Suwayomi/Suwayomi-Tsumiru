import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../constants/enum.dart';
import '../../../global_providers/global_providers.dart';
import '../../../graphql/__generated__/schema.graphql.dart';
import '../../auth/data/auth_coordinator.dart';
import '../../auth/data/auth_credentials_store.dart';
import '../../auth/data/jwt_utils.dart';
import '../../offline/data/background/catchup_work_spec.dart';
import '../../offline/data/offline_runtime_storage.dart';
import '../../offline/data/server_reachability.dart';
import '../domain/account_access.dart';
import 'account_permission.dart';
import 'account_repository.dart';
import 'graphql/__generated__/account.graphql.dart';
import 'permission_refusals.dart';

final Provider<AccountRepository> accountRepositoryProvider =
    Provider<AccountRepository>((ref) {
      return AccountRepository(
        ref.watch(graphQlClientProvider),
        access: () {
          if (!ref.mounted) throw const AccountPermissionUnavailable();
          return ref.container.read(settledAccountAccessProvider);
        },
      );
    });

/// First delay before a failed account check runs again, doubled after each
/// failure in a row up to [accountCheckRetryMax].
const accountCheckRetryDelay = Duration(seconds: 5);
const accountCheckRetryMax = Duration(minutes: 5);

class _AccountCheckFailures {
  int inARow = 0;

  Duration nextDelay() {
    // Past 6 doublings the delay is over the maximum.
    final delay = accountCheckRetryDelay * (1 << min(inARow, 6));
    inARow++;
    return delay < accountCheckRetryMax ? delay : accountCheckRetryMax;
  }
}

final _accountCheckFailuresProvider = Provider<_AccountCheckFailures>(
  (ref) => _AccountCheckFailures(),
);

/// The latest run of [accountAccessProvider], whichever caller asked for it.
class _AccountCheck {
  _AccountCheck(this.refusals);

  /// The refusals already counted when it started.
  final int refusals;

  /// The offline storage its answer was recorded in, for background downloads.
  OfflineStorage? storage;

  /// Null while it runs, and when it verified nothing.
  DateTime? verifiedAt;
}

class _LatestAccountCheck {
  _AccountCheck? value;
}

final _latestAccountCheckProvider = Provider<_LatestAccountCheck>(
  (ref) => _LatestAccountCheck(),
);

/// What the server says the account may do. Checked at launch, when the
/// account or the server changes, and through [refreshAccountAccessProvider];
/// a new access token alone does not check again.
final accountAccessProvider = FutureProvider<AccountAccess>(
  (ref) async {
    final failures = ref.read(_accountCheckFailuresProvider);
    final check = _AccountCheck(ref.read(permissionRefusalsProvider));
    ref.read(_latestAccountCheckProvider).value = check;
    try {
      final access = await _checkAccountAccess(ref, check);
      failures.inARow = 0;
      if (access.capability != AccountCapability.unknown) {
        check.verifiedAt = accountAccessClock();
      }
      return access;
    } catch (_) {
      // Signed out, the next sign-in checks the account.
      if (ref.mounted &&
          ref.read(authCredentialsStoreProvider.notifier).uiLoginTokens() !=
              null) {
        final retry = Timer(failures.nextDelay(), ref.invalidateSelf);
        ref.onDispose(retry.cancel);
      }
      rethrow;
    }
  },
  // While Riverpod retries, `future` stays pending: callers waiting for the
  // check would wait for every attempt instead of getting the failure.
  retry: (_, _) => null,
);

Future<AccountAccess> _checkAccountAccess(
  Ref ref,
  _AccountCheck check,
) async {
  if (ref.watch(authTypeKeyProvider) != AuthType.uiLogin) {
    return AccountAccess(capability: AccountCapability.unsupported);
  }
  final repository = ref.watch(accountRepositoryProvider);
  final unreachable = ref.watch(serverUnreachableProvider);
  final session = await ref.watch(
    authCredentialsStoreProvider.selectAsync(
      (value) => (
        epoch: value.sessionEpoch,
        changing: value.sessionChanging,
        binding: value.accountBinding,
        signedIn: value.uiAccessToken != null,
      ),
    ),
  );
  if (unreachable || session.changing) {
    return AccountAccess(capability: AccountCapability.unknown);
  }
  final store = ref.read(authCredentialsStoreProvider.notifier);
  final current = store.captureSession();
  final epoch = store.sessionEpoch;
  bool valid() => ref.mounted && current();
  final binding = session.binding;
  final permissionStore = binding == null
      ? null
      : CatchupStateStore(ref.read(sharedPreferencesProvider));
  await permissionStore?.reload();
  if (!valid()) throw StateError('Authentication session changed');
  final permissionRevision = binding == null
      ? 0
      : permissionStore!.downloadPermissionRevision(binding.catalogId);
  final (:capability, :user) = await repository.checkAccount(
    stillWanted: valid,
  );
  if (!valid()) throw StateError('Authentication session changed');
  if (capability == AccountCapability.unknown) {
    throw StateError('Could not verify account support');
  }
  check.storage = ref.read(offlineRuntimeStorageProvider);
  if (capability != AccountCapability.supported) {
    return AccountAccess(capability: capability);
  }
  if (user == null || user.id <= 0 || user.username.isEmpty) {
    throw StateError('Could not verify the signed-in account');
  }
  // The server enforces the permissions written in the access token. Without
  // a new one it would refuse what the app starts offering.
  final token = store.uiLoginTokens()?.accessToken;
  if (token != null && _missesGrant(token, user)) {
    await ref
        .read(authCoordinatorProvider.notifier)
        .refreshUiAccessToken(
          gqlClient: ref.read(unauthenticatedGraphQlClientProvider),
          trigger: 'new-permission',
        );
    if (!valid()) throw StateError('Authentication session changed');
  }
  if (binding?.userId != null) {
    if (binding!.userId != user.id) {
      throw StateError('The server returned a different account');
    }
    final preferences = ref.read(sharedPreferencesProvider);
    final saved = await store.commitForSession(epoch, () async {
      if (!valid()) throw StateError('Authentication session changed');
      final runtime = check.storage = ref.read(offlineRuntimeStorageProvider);
      if (runtime != null) {
        await permissionStore!.recordDownloadPermission(
          binding.catalogId,
          allowed: AccountAccess(
            capability: capability,
            user: user,
          ).allows(Enum$UserPermission.DOWNLOAD_CHAPTERS),
          expectedRevision: permissionRevision,
          isCurrent: valid,
          baseDir: runtime.paths.baseDir,
        );
      }
      await preferences.setString(
        'account.current/${binding.catalogId}',
        jsonEncode({'catalogId': binding.catalogId, 'user': user.toJson()}),
      );
    });
    if (!saved || !valid()) throw StateError('Authentication session changed');
  }
  return AccountAccess(capability: AccountCapability.supported, user: user);
}

/// Whether [user] has a permission [accessToken] was issued without.
bool _missesGrant(String accessToken, Fragment$AccountDto user) {
  final roles = decodeJwtStrings(accessToken, 'roles');
  final permissions = decodeJwtStrings(accessToken, 'permissions');
  if (roles == null || permissions == null) return false;
  if (roles.contains(Enum$UserRole.ADMIN.name)) return false;
  if (user.roles.contains(Enum$UserRole.ADMIN)) return true;
  return user.permissions.any(
    (permission) =>
        permission != Enum$UserPermission.$unknown &&
        !permissions.contains(permission.name),
  );
}

final settledAccountAccessProvider = Provider<AccountAccess>((ref) {
  ref.watch(authCredentialsStoreProvider);
  if (!ref.read(authCredentialsStoreProvider.notifier).sessionAdmitted) {
    return AccountAccess(capability: AccountCapability.unknown);
  }
  if (ref.watch(authTypeKeyProvider) != AuthType.uiLogin) {
    return AccountAccess(capability: AccountCapability.unsupported);
  }
  if (ref.read(authCredentialsStoreProvider.notifier).uiLoginTokens() == null ||
      ref.read(authCredentialsStoreProvider).value?.accountBinding == null) {
    return AccountAccess(capability: AccountCapability.unknown);
  }
  final credentials = ref.watch(authCredentialsStoreProvider).value;
  if (credentials?.sessionChanging == true) {
    return AccountAccess(capability: AccountCapability.unknown);
  }
  final binding = credentials!.accountBinding!;
  final key = '${binding.catalogId}/${binding.userId}';
  final cache = ref.read(_settledAccessCacheProvider);
  final access = ref.watch(accountAccessProvider);
  final fresh = access.hasError ? null : access.asData?.value;
  if (fresh != null && fresh.capability != AccountCapability.unknown) {
    cache.remember(key, fresh);
    return fresh;
  }
  // Keep settled grants during rechecks or reachability failures; the server still enforces them.
  return cache.recall(key) ??
      AccountAccess(capability: AccountCapability.unknown);
});

final showAccountEntryProvider = Provider<bool>((ref) {
  return ref.watch(authTypeKeyProvider) == AuthType.uiLogin &&
      ref.watch(settledAccountAccessProvider).capability !=
          AccountCapability.unsupported;
});

class _SettledAccessCache {
  String? _key;
  AccountAccess? _access;

  void remember(String key, AccountAccess access) {
    _key = key;
    _access = access;
  }

  AccountAccess? recall(String key) => _key == key ? _access : null;
}

final _settledAccessCacheProvider = Provider<_SettledAccessCache>(
  (ref) => _SettledAccessCache(),
);

final currentAccountProvider = Provider<Fragment$AccountDto?>((ref) {
  if (ref.watch(authTypeKeyProvider) != AuthType.uiLogin) return null;
  final credentials = ref.watch(authCredentialsStoreProvider).value;
  if (credentials == null ||
      !ref.read(authCredentialsStoreProvider.notifier).sessionAdmitted) {
    return null;
  }
  final live = ref.watch(settledAccountAccessProvider).user;
  if (live != null) return live;
  final binding = credentials.accountBinding;
  if (binding?.userId == null) return null;
  final cached = ref
      .watch(sharedPreferencesProvider)
      .getString('account.current/${binding!.catalogId}');
  if (cached == null) return null;
  try {
    final data = jsonDecode(cached) as Map<String, dynamic>;
    if (data['catalogId'] != binding.catalogId) return null;
    final user = Fragment$AccountDto.fromJson(
      data['user'] as Map<String, dynamic>,
    );
    if (user.id != binding.userId || user.username.isEmpty) return null;
    return user;
  } on Object {
    return null;
  }
});

bool _downloadsPausedForPermission(Ref ref) {
  final binding = ref.read(authCredentialsStoreProvider).value?.accountBinding;
  if (binding == null) return false;
  return CatchupStateStore(
    ref.read(sharedPreferencesProvider),
  ).downloadPermissionPaused(binding.catalogId);
}

/// How long a verified account answer, such as the one the first screens asked
/// for, is reused by [refreshAccountAccessProvider].
const accountAccessReuse = Duration(seconds: 30);

/// Replaced in tests.
DateTime Function() accountAccessClock = DateTime.now;

/// Whether [time] is less than [accountAccessReuse] away. A time ahead of a
/// clock set back since then must not count as recent until it is reached.
bool isRecentAccountCheck(DateTime time) =>
    accountAccessClock().difference(time).abs() < accountAccessReuse;

final refreshAccountAccessProvider = Provider<Future<AccountAccess> Function()>(
  (ref) {
    final current = watchAuthSession(ref);
    Completer<AccountAccess>? pending;
    ref.onDispose(() {
      if (pending?.isCompleted == false) {
        pending!.completeError(const AccountPermissionUnavailable());
      }
    });
    return () {
      if (!current()) return Future.error(const AccountPermissionUnavailable());
      if (pending != null) return pending!.future;
      // Read first: this starts a check left to run, by an account change for instance.
      final state = ref.read(accountAccessProvider);
      final latest = ref.read(_latestAccountCheckProvider).value;
      // A refusal by the server since then proves the answer out of date.
      // Denied downloads resume only after a fresh check observes the grant restored.
      final usable =
          latest != null &&
          latest.refusals == ref.read(permissionRefusalsProvider) &&
          !_downloadsPausedForPermission(ref);
      // Reuse recent checks to avoid one account query per reconciled series.
      final verifiedAt = latest?.verifiedAt;
      if (usable &&
          !state.isLoading &&
          verifiedAt != null &&
          isRecentAccountCheck(verifiedAt) &&
          latest.storage == ref.read(offlineRuntimeStorageProvider)) {
        return Future.value(state.requireValue);
      }
      final request = Completer<AccountAccess>();
      pending = request;
      // A check already running answers this one too.
      if (!usable || !state.isLoading) ref.invalidate(accountAccessProvider);
      ref
          .read(accountAccessProvider.future)
          .then(
            (access) {
              if (request.isCompleted) return;
              if (!current()) {
                request.completeError(const AccountPermissionUnavailable());
              } else {
                request.complete(access);
              }
            },
            onError: (Object error, StackTrace stack) {
              if (!request.isCompleted) request.completeError(error, stack);
            },
          );
      return request.future.whenComplete(() {
        if (identical(pending, request)) pending = null;
      });
    };
  },
);
