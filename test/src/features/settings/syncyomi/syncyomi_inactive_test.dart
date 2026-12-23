import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/settings/presentation/syncyomi/data/syncyomi_settings_provider.dart';
import 'package:tsumiru/src/features/settings/presentation/syncyomi/syncyomi_sync.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';

/// A server without accounts, whose SyncYomi switch is [enabled].
class _Server extends Link {
  _Server({required this.enabled});

  bool enabled;
  final asked = <String>[];

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    final name = request.operation.document.definitions
        .whereType<OperationDefinitionNode>()
        .single
        .name!
        .value;
    asked.add(name);
    yield Response(
      response: const {},
      data: switch (name) {
        'SyncYomiLegacySettings' => {
          '__typename': 'Query',
          'settings': {
            '__typename': 'SettingsType',
            'syncYomiEnabled': enabled,
            'syncYomiHost': 'https://sync.example',
            'syncYomiApiKey': 'key',
            'syncInterval': 'PT0S',
            'syncDataManga': true,
            'syncDataChapters': true,
            'syncDataCategories': true,
            'syncDataHistory': true,
            'syncDataTracking': true,
          },
        },
        _ => {'__typename': 'Query', 'lastSyncStatus': null},
      },
    );
  }
}

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  ProviderContainer launch(
    _Server server, {
    AccountCapability capability = AccountCapability.unsupported,
  }) {
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        settledAccountAccessProvider.overrideWithValue(
          AccountAccess(capability: capability),
        ),
        graphQlClientProvider.overrideWithValue(
          GraphQLClient(
            link: server,
            cache: GraphQLCache(),
            defaultPolicies: DefaultPolicies(
              query: Policies(fetch: FetchPolicy.noCache),
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<void> showButton(WidgetTester tester, ProviderContainer container) =>
      tester.pumpWidget(
        UncontrolledProviderScope(
          key: ObjectKey(container),
          container: container,
          child: const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(body: SyncYomiSyncButton()),
          ),
        ),
      );

  testWidgets('a sync that is off is asked for once, not at every launch', (
    tester,
  ) async {
    final server = _Server(enabled: false);
    await showButton(tester, launch(server));
    await tester.pumpAndSettle();
    expect(server.asked, ['SyncYomiLegacySettings']);
    expect(find.byType(IconButton), findsNothing);

    server.asked.clear();
    await showButton(tester, launch(server));
    await tester.pumpAndSettle();

    expect(server.asked, isEmpty);
  });

  test('a sync that is on is read at the next launch too', () async {
    final server = _Server(enabled: true);
    await launch(server).read(syncYomiSettingsProvider.future);

    expect(launch(server).read(syncYomiMayBeActiveProvider), isTrue);
  });

  test('the settings screen notices a sync turned on elsewhere', () async {
    final server = _Server(enabled: false);
    await launch(server).read(syncYomiSettingsProvider.future);

    server.enabled = true;
    final container = launch(server);
    expect(container.read(syncYomiMayBeActiveProvider), isFalse);
    // What the settings screen does when it opens
    await container.read(syncYomiSettingsProvider.future);

    expect(container.read(syncYomiMayBeActiveProvider), isTrue);
  });

  test('a change made here is read again', () async {
    final server = _Server(enabled: false);
    final container = launch(server);
    await container.read(syncYomiSettingsProvider.future);
    expect(container.read(syncYomiMayBeActiveProvider), isFalse);

    server.enabled = true;
    container.read(syncYomiInactiveAccountsProvider.notifier).forget();

    expect(container.read(syncYomiMayBeActiveProvider), isTrue);
    final settings = await container.read(syncYomiSettingsProvider.future);
    expect(settings!.canSync, isTrue);
  });

  testWidgets('nothing is asked while the account is unknown', (tester) async {
    final server = _Server(enabled: true);
    final container = launch(server, capability: AccountCapability.unknown);
    await showButton(tester, container);
    await tester.pumpAndSettle();

    expect(server.asked, isEmpty);
  });
}
