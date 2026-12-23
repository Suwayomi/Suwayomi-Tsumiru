import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../../constants/db_keys.dart';
import '../../../../../constants/enum.dart';
import '../../../../../global_providers/global_providers.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/misc/graphql_undefined_field.dart';
import '../../../../../utils/mixin/shared_preferences_client_mixin.dart';
import '../../../../account/data/account_providers.dart';
import '../../../../account/data/graphql/__generated__/account.graphql.dart';
import '../../../../account/domain/account_access.dart';
import '../../../../auth/data/auth_credentials_store.dart';
import '../../../../offline/data/offline_server_identity_repository.dart';
import '../../../data/account_or_legacy_settings.dart';
import '../../../domain/settings/graphql/__generated__/fragment.graphql.dart';
import './graphql/__generated__/query.graphql.dart';

class SyncYomiSettings {
  const SyncYomiSettings({
    required this.enabled,
    required this.host,
    required this.apiKey,
    required this.interval,
    required this.dataManga,
    required this.dataChapters,
    required this.dataCategories,
    required this.dataHistory,
    required this.dataTracking,
  });

  factory SyncYomiSettings.fromUser(Fragment$AccountSettingsDto user) =>
      SyncYomiSettings(
        enabled: user.syncYomiEnabled,
        host: user.syncYomiHost,
        apiKey: user.syncYomiApiKey,
        interval: user.syncInterval,
        dataManga: user.syncDataManga,
        dataChapters: user.syncDataChapters,
        dataCategories: user.syncDataCategories,
        dataHistory: user.syncDataHistory,
        dataTracking: user.syncDataTracking,
      );

  factory SyncYomiSettings.fromLegacy(Fragment$SyncYomiSettingsDto settings) =>
      SyncYomiSettings(
        enabled: settings.syncYomiEnabled,
        host: settings.syncYomiHost,
        apiKey: settings.syncYomiApiKey,
        interval: settings.syncInterval,
        dataManga: settings.syncDataManga,
        dataChapters: settings.syncDataChapters,
        dataCategories: settings.syncDataCategories,
        dataHistory: settings.syncDataHistory,
        dataTracking: settings.syncDataTracking,
      );

  /// Whether a sync can be started: turned on, with a server and a key.
  bool get canSync => enabled && host.isNotBlank && apiKey.isNotBlank;

  final bool enabled;
  final String host;
  final String apiKey;
  final String interval;
  final bool dataManga;
  final bool dataChapters;
  final bool dataCategories;
  final bool dataHistory;
  final bool dataTracking;
}

/// Null means the server has no SyncYomi settings at all.
final syncYomiSettingsProvider = FutureProvider<SyncYomiSettings?>((ref) async {
  final accounts = ref.read(_accountsProvider);
  final settings = await accountOrLegacySettings(
    ref,
    fromUser: (user) => user == null ? null : SyncYomiSettings.fromUser(user),
    legacy: () => _legacySettings(ref),
  );
  if (ref.mounted) {
    ref
        .read(syncYomiInactiveAccountsProvider.notifier)
        .record(accounts, inactive: !(settings?.canSync ?? false));
  }
  return settings;
});

/// What the settings belong to: the signed-in account, else the server, under
/// each address it is known by. Empty while the account is unknown.
final _accountsProvider = Provider<Set<String>>((ref) {
  if (ref.watch(authTypeKeyProvider) != AuthType.uiLogin) {
    return ref.watch(knownServerAddressesProvider);
  }
  final binding = ref.watch(
    authCredentialsStoreProvider.select((state) => state.value?.accountBinding),
  );
  return {if (binding != null) '${binding.catalogId}/${binding.userId}'};
});

/// The accounts whose sync was off, or not set up, when last read.
///
/// The setting lives on the server. Remembering that it is off lets the sync
/// button stay hidden without asking for it at every launch. Opening the sync
/// settings reads it again, which is how a change made elsewhere is noticed.
final syncYomiInactiveAccountsProvider =
    NotifierProvider<SyncYomiInactiveAccounts, List<String>?>(
      SyncYomiInactiveAccounts.new,
    );

class SyncYomiInactiveAccounts extends Notifier<List<String>?>
    with SharedPreferenceClientMixin<List<String>> {
  @override
  List<String>? build() => initialize(DBKeys.syncYomiInactiveAccounts);

  /// After a change to the settings: whoever needs them reads them again.
  void forget() {
    record(ref.read(_accountsProvider), inactive: false);
    ref.invalidate(syncYomiSettingsProvider);
  }

  void record(Set<String> accounts, {required bool inactive}) {
    final known = {...?state};
    final next = inactive ? known.union(accounts) : known.difference(accounts);
    if (next.length != known.length) state = next.toList();
  }
}

/// Whether the sync button has to read the settings: the account is known, and
/// its sync was not off last time.
final syncYomiMayBeActiveProvider = Provider<bool>((ref) {
  final capability = ref.watch(
    settledAccountAccessProvider.select((access) => access.capability),
  );
  if (capability == AccountCapability.unknown) return false;
  final inactive = ref.watch(syncYomiInactiveAccountsProvider) ?? const [];
  return !ref.watch(_accountsProvider).any(inactive.contains);
});

Future<SyncYomiSettings?> _legacySettings(Ref ref) async {
  final result = await ref
      .watch(graphQlClientProvider)
      .query$SyncYomiLegacySettings(Options$Query$SyncYomiLegacySettings());
  final exception = result.exception;
  if (exception != null) {
    final errors = exception.graphqlErrors;
    if (errors.isNotEmpty &&
        errors.every((e) => isUndefinedFieldError(e, type: 'SettingsType'))) {
      return null;
    }
    throw OperationMessageException(exception);
  }
  final settings = result.parsedData?.settings;
  return settings == null ? null : SyncYomiSettings.fromLegacy(settings);
}
