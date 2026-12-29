import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gql/ast.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/data/graphql/__generated__/account.graphql.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/offline/data/server_reachability.dart';
import 'package:tsumiru/src/features/settings/presentation/syncyomi/data/syncyomi_settings_provider.dart';
import 'package:tsumiru/src/features/settings/presentation/syncyomi/syncyomi_sync.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/crash/diagnostics.dart';
import 'package:tsumiru/src/utils/network/first_screen_load.dart';

import '../../account/fake_account_repository.dart' show FakeAccountRepository;
import '../data/user_settings_routing_test.dart' show accountSettings;

/// A server whose SyncYomi switch is [enabled].
class _Server extends Link {
  _Server({required this.enabled, this.host = 'https://sync.example'});

  bool enabled;
  String host;
  bool supported = true;
  bool reachable = true;
  final asked = <String>[];

  @override
  Stream<Response> request(Request request, [NextLink? forward]) async* {
    final name = request.operation.document.definitions
        .whereType<OperationDefinitionNode>()
        .single
        .name!
        .value;
    asked.add(name);
    if (!reachable) throw const SocketException('offline');
    if (!supported) {
      yield const Response(
        response: {},
        errors: [
          GraphQLError(
            message:
                'Cannot query field "syncYomiEnabled" on type "SettingsType".',
          ),
        ],
      );
      return;
    }
    yield Response(
      response: const {},
      data: switch (name) {
        'SyncYomiLegacySettings' => {
          '__typename': 'Query',
          'settings': {
            '__typename': 'SettingsType',
            'syncYomiEnabled': enabled,
            'syncYomiHost': host,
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

/// A server with accounts, whose sync is on.
class _Account extends FakeAccountRepository {
  int reads = 0;

  @override
  Future<Fragment$AccountSettingsDto?> settings() async {
    reads++;
    return accountSettings().copyWith(
      syncYomiEnabled: true,
      syncYomiHost: 'https://sync.example',
      syncYomiApiKey: 'key',
    );
  }
}

final _capability = NotifierProvider<_Capability, AccountCapability>(
  _Capability.new,
);

class _Capability extends Notifier<AccountCapability> {
  @override
  AccountCapability build() => AccountCapability.unsupported;
  void set(AccountCapability capability) => state = capability;
}

/// Errors that reach the log.
final class _Failures extends ProviderObserver {
  final errors = <Object>[];

  @override
  void providerDidFail(
    ProviderObserverContext context,
    Object error,
    StackTrace stackTrace,
  ) => errors.add(error);
}

const _question = 'SyncYomiLegacySettings';

void main() {
  late SharedPreferences prefs;
  late _Failures failures;
  late List<String> log;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    failures = _Failures();
    log = [];
    setDiagnosticSink((line) => log.add(line.split('] ').last.trim()));
  });
  tearDown(() => setDiagnosticSink(null));

  ProviderContainer launch(
    _Server server, {
    AccountCapability capability = AccountCapability.unsupported,
    _Account? account,
    bool startScreenLoaded = true,
  }) {
    final container = ProviderContainer(
      retry: (_, _) => null,
      observers: [failures],
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        settledAccountAccessProvider.overrideWith(
          (ref) => AccountAccess(capability: ref.watch(_capability)),
        ),
        if (account != null)
          accountRepositoryProvider.overrideWithValue(account),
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
    container.read(_capability.notifier).set(capability);
    final firstScreen = container.read(firstScreenLoadProvider)
      ..shown(StartScreen.library);
    if (startScreenLoaded) firstScreen.answered(StartScreen.library);
    return container;
  }

  Future<void> showButton(
    WidgetTester tester,
    ProviderContainer container,
  ) async {
    await tester.pumpWidget(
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
    await tester.pumpAndSettle();
  }

  testWidgets('a sync turned on elsewhere shows at the next launch', (
    tester,
  ) async {
    final server = _Server(enabled: false);
    await showButton(tester, launch(server));
    expect(server.asked, [_question]);
    expect(find.byType(IconButton), findsNothing);

    server.enabled = true;
    await showButton(tester, launch(server));
    expect(find.byType(IconButton), findsOneWidget);
    expect(log, ['syncyomi: off', 'syncyomi: on']);
    expect(failures.errors, isEmpty);
  });

  testWidgets('the start screen loads first', (tester) async {
    final server = _Server(enabled: true);
    final container = launch(server, startScreenLoaded: false);
    await showButton(tester, container);
    expect(server.asked, isEmpty);

    container.read(firstScreenLoadProvider).answered(StartScreen.library);
    await tester.pumpAndSettle();
    expect(find.byType(IconButton), findsOneWidget);
  });

  test('a sync that cannot run is not active, and not an error', () async {
    final incomplete = _Server(enabled: true, host: '');
    expect(
      await launch(incomplete).read(syncYomiActiveProvider.future),
      isFalse,
    );
    final old = _Server(enabled: true)..supported = false;
    expect(await launch(old).read(syncYomiActiveProvider.future), isFalse);

    expect(log, ['syncyomi: not set up', 'syncyomi: not supported']);
    expect(failures.errors, isEmpty);
  });

  testWidgets('an unknown account is asked nothing, and is not an error', (
    tester,
  ) async {
    final server = _Server(enabled: true);
    final container = launch(server, capability: AccountCapability.unknown);
    await showButton(tester, container);
    expect(server.asked, isEmpty);
    expect(failures.errors, isEmpty);

    container.read(_capability.notifier).set(AccountCapability.unsupported);
    await tester.pumpAndSettle();
    expect(find.byType(IconButton), findsOneWidget);
  });

  test('an account that becomes unknown again is not an error', () async {
    final account = _Account();
    final container = launch(
      _Server(enabled: false),
      capability: AccountCapability.supported,
      account: account,
    );
    container.listen(syncYomiActiveProvider, (_, _) {});
    expect(await container.read(syncYomiActiveProvider.future), isTrue);

    container.read(_capability.notifier).set(AccountCapability.unknown);
    expect(await container.read(syncYomiActiveProvider.future), isFalse);

    container.read(_capability.notifier).set(AccountCapability.supported);
    expect(await container.read(syncYomiActiveProvider.future), isTrue);
    expect(account.reads, 2);
    expect(failures.errors, isEmpty);
  });

  test('a failed check stays an error, and runs again on reconnect', () async {
    final server = _Server(enabled: true)..reachable = false;
    final container = launch(server);
    container.listen(syncYomiActiveProvider, (_, _) {}, onError: (_, _) {});
    await pumpEventQueue();
    expect(container.read(syncYomiActiveProvider).hasError, isTrue);
    expect(failures.errors, hasLength(1));
    expect(log, isEmpty);

    container.read(serverUnreachableProvider.notifier).set(true);
    server.reachable = true;
    container.read(serverUnreachableProvider.notifier).set(false);
    expect(await container.read(syncYomiActiveProvider.future), isTrue);

    container.read(serverUnreachableProvider.notifier).set(true);
    container.read(serverUnreachableProvider.notifier).set(false);
    await pumpEventQueue();
    expect(server.asked, hasLength(2), reason: 'it succeeded');
  });

  test('the button follows what the settings screen reads', () async {
    final server = _Server(enabled: false);
    final container = launch(server);
    container.listen(syncYomiActiveProvider, (_, _) {});
    expect(await container.read(syncYomiActiveProvider.future), isFalse);

    server.enabled = true;
    await container.read(syncYomiSettingsProvider.future);
    expect(container.read(syncYomiActiveProvider).value, isTrue);

    // What a change made on that screen does
    server.enabled = false;
    container.invalidate(syncYomiSettingsProvider);
    await container.read(syncYomiSettingsProvider.future);
    expect(container.read(syncYomiActiveProvider).value, isFalse);
    expect(failures.errors, isEmpty);
  });
}
