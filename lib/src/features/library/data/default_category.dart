import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../constants/enum.dart';
import '../../../global_providers/global_providers.dart';
import '../../../utils/network/graphql_errors.dart';
import '../../account/data/account_providers.dart';
import '../../account/domain/account_access.dart';
import '../../offline/data/offline_repository.dart';
import '../../offline/data/server_reachability.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import '../../settings/presentation/server/widget/credential_popup/login_credentials_popup.dart';
import 'category_repository.dart';

/// Remembers the resolved id per server and user: splitting the library into
/// tabs uses it while the lookup's account round trips run again.
String _lastDefaultCategoryIdKey(Ref ref) =>
    'lastDefaultCategoryId/${ref.read(serverExternalUrlProvider) ?? ''}'
    '/${ref.read(authUsernameProvider) ?? ''}';

/// The id to split the library by until [defaultCategoryIdProvider] resolves.
final lastKnownDefaultCategoryIdProvider = Provider<int?>((ref) {
  if (ref.watch(authTypeKeyProvider) != AuthType.uiLogin) return 0;
  return ref
      .watch(sharedPreferencesProvider)
      .getInt(_lastDefaultCategoryIdKey(ref));
});

final defaultCategoryIdProvider = FutureProvider<int?>((ref) async {
  if (ref.watch(authTypeKeyProvider) != AuthType.uiLogin) return 0;
  final serverUnreachable = ref.watch(serverUnreachableProvider);
  final offline = ref.watch(viewOfflineNowProvider) || serverUnreachable;
  final db = ref.watch(offlineReadDatabaseProvider);
  if (offline && db != null) {
    final categories = await db.allOfflineCategories();
    final defaults = categories.where((category) => category.isDefaultCategory);
    return defaults.length == 1 ? defaults.single.id : null;
  }
  final capabilityFuture = ref.watch(
    accountAccessProvider.selectAsync((access) => access.capability),
  );
  final repository = ref.watch(categoryRepositoryProvider);
  final capability = await capabilityFuture.catchError(
    (Object error, StackTrace stack) {
      if (serverUnreachable || isConnectionError(error)) {
        return AccountCapability.unknown;
      }
      Error.throwWithStackTrace(error, stack);
    },
  );
  final id = switch (capability) {
    AccountCapability.unsupported => 0,
    AccountCapability.supported => await repository.getDefaultCategoryId(),
    _ => null,
  };
  if (id != null && ref.mounted) {
    try {
      await ref
          .read(sharedPreferencesProvider)
          .setInt(_lastDefaultCategoryIdKey(ref), id);
    } catch (_) {
      // Remembering is an optimisation; the lookup result stands.
    }
  }
  return id;
});

final settledDefaultCategoryIdProvider = Provider<int?>((ref) {
  final value = ref.watch(defaultCategoryIdProvider);
  return value.isLoading || value.hasError ? null : value.value;
});

/// The id to split the library by: the resolved one, or the last known one
/// while the lookup runs. Equal ids do not notify, so a lookup confirming the
/// remembered id rebuilds nothing.
final libraryDefaultCategoryIdProvider = Provider<AsyncValue<int?>>((ref) {
  final lookup = ref.watch(defaultCategoryIdProvider);
  if (lookup.hasValue) return AsyncData(lookup.value);
  if (lookup.isLoading) {
    return AsyncData(ref.watch(lastKnownDefaultCategoryIdProvider));
  }
  return lookup;
});
