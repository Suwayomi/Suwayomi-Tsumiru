import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../../global_providers/global_providers.dart';
import '../../../../../utils/crash/diagnostics.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/misc/graphql_undefined_field.dart';
import '../../../../../utils/network/first_screen_load.dart';
import '../../../../account/data/account_providers.dart';
import '../../../../account/data/graphql/__generated__/account.graphql.dart';
import '../../../../account/domain/account_access.dart';
import '../../../../offline/data/server_reachability.dart';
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
  final settings = await accountOrLegacySettings(
    ref,
    fromUser: (user) => user == null ? null : SyncYomiSettings.fromUser(user),
    legacy: () => _legacySettings(ref),
  );
  // The settings screen may read a change the button's check has not seen.
  if (ref.mounted && ref.read(syncYomiActiveProvider.exists)) {
    ref.read(syncYomiActiveProvider.notifier).report(settings);
  }
  return settings;
});

/// Whether the sync button shows: sync is on and set up.
///
/// It is checked at every launch, as the setting can change elsewhere, once
/// the server answered the start screen. It asks by itself instead of watching
/// [syncYomiSettingsProvider], which fails when the account becomes unknown,
/// for instance on a lost connection: sync is then just not active.
final syncYomiActiveProvider = AsyncNotifierProvider<SyncYomiActive, bool>(
  SyncYomiActive.new,
);

class SyncYomiActive extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async {
    final capability = ref.watch(
      settledAccountAccessProvider.select((access) => access.capability),
    );
    if (capability == AccountCapability.unknown) return false;
    final account = ref.watch(accountRepositoryProvider);
    // A check the server could not be reached for runs again once it is.
    var failed = false;
    ref.listen(serverUnreachableProvider, (_, unreachable) {
      if (failed && !unreachable) ref.invalidateSelf();
    });
    await ref.read(firstScreenLoadProvider).wait();
    if (!ref.mounted) return false;
    try {
      final SyncYomiSettings? settings;
      if (capability == AccountCapability.supported) {
        final user = await account.settings();
        if (user == null) throw StateError('Missing account settings');
        settings = SyncYomiSettings.fromUser(user);
      } else {
        settings = await _legacySettings(ref);
      }
      if (ref.mounted) _log(settings);
      return settings?.canSync ?? false;
    } catch (_) {
      failed = true;
      rethrow;
    }
  }

  /// The settings were read for another reason.
  void report(SyncYomiSettings? settings) {
    final active = settings?.canSync ?? false;
    if (state.value != active) state = AsyncData(active);
  }

  void _log(SyncYomiSettings? settings) {
    final result = switch (settings) {
      null => 'not supported',
      SyncYomiSettings(canSync: true) => 'on',
      SyncYomiSettings(enabled: true) => 'not set up',
      _ => 'off',
    };
    recordDiagnostic(
      '[${DateTime.now().toIso8601String()}] syncyomi: $result\n',
    );
  }
}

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
