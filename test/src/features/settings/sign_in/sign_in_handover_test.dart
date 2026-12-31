import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/db_keys.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/auth/data/auth_recovery_target.dart';
import 'package:tsumiru/src/features/auth/data/auth_state.dart';
import 'package:tsumiru/src/features/auth/data/custom_headers_store.dart';
import 'package:tsumiru/src/features/auth/data/pending_tracker_oauth_store.dart';
import 'package:tsumiru/src/features/auth/data/pending_tracker_oauth_store_stub.dart'
    as pending;
import 'package:tsumiru/src/features/settings/presentation/server/widget/credential_popup/credentials_popup.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/sign_in/data/sign_in_actions.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/sign_in/data/sign_in_executor.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/utils/network/graphql_errors.dart';
import 'package:tsumiru/src/utils/network/server_instance_pin.dart';

void main() {
  testWidgets('sign-in handover survives the settings page closing', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      DBKeys.authType.name: AuthType.none.index,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    const before = SignInValues(
      mode: AuthType.none,
      username: 'admin',
      password: 'secret',
      audience: 'server',
      accessExpiry: 'PT5M',
      refreshExpiry: 'PT1440H',
    );
    final proposed = before.copyWith(mode: AuthType.uiLogin);
    var mode = 'NONE';
    final transport = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final query = body['query'] as String;
      final operation = RegExp(
        r'(?:query|mutation) (\w+)',
      ).firstMatch(query)!.group(1)!;
      if (operation == 'SetSignInSettings') {
        mode = 'UI_LOGIN';
        await tester.pumpWidget(const SizedBox());
      }
      if (operation == 'AccountCapability') {
        return http.Response(
          jsonEncode({
            'errors': [
              {
                'message':
                    "Validation error (FieldUndefined@[user]) : Field 'user' in type 'Query' is undefined",
              },
            ],
          }),
          200,
        );
      }
      if (operation != 'SetSignInSettings' && operation != 'Login') {
        expect(request.headers['authorization'], 'Bearer access');
      }
      final settings = {
        '__typename': 'SettingsType',
        'authMode': mode,
        'authUsername': 'admin',
        'authPassword': 'secret',
        'jwtAudience': 'server',
        'jwtTokenExpiry': 'PT5M',
        'jwtRefreshExpiry': 'PT1440H',
      };
      final data = switch (operation) {
        'SetSignInSettings' => {
          'setSettings': {
            '__typename': 'SetSettingsPayload',
            'settings': settings,
          },
        },
        'SignInSettings' => {'settings': settings},
        'Login' => {
          'login': {
            '__typename': 'LoginPayload',
            'accessToken': 'access',
            'refreshToken': 'refresh',
          },
        },
        'OfflineServerIdentity' => {
          'metas': {
            '__typename': 'GlobalMetaNodeList',
            'nodes': [
              {
                '__typename': 'GlobalMetaType',
                'key': 'tsumiru_server_instance_id',
                'value': 'catalogue',
              },
            ],
          },
        },
        _ => throw StateError(operation),
      };
      return http.Response(
        jsonEncode({
          'data': {
            '__typename': query.startsWith('mutation') ? 'Mutation' : 'Query',
            ...data,
          },
        }),
        200,
      );
    });
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        pendingTrackerOAuthStoreProvider.overrideWithValue(
          pending.createPendingTrackerOAuthStore(),
        ),
        unauthenticatedGraphQlClientProvider.overrideWithValue(
          GraphQLClient(
            link: HttpLink('http://localhost/graphql', httpClient: transport),
            cache: GraphQLCache(),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.runAsync(() async {
      await container.read(authCredentialsStoreProvider.future);
      await container.read(credentialsProvider.future);
      await container.read(customHttpHeadersProvider.future);
    });
    final store = container.read(authCredentialsStoreProvider.notifier);
    store.activateSession();
    late WidgetRef actionRef;
    late BuildContext settingsContext;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (_, ref, _) {
            if (!ref
                .watch(settledAccountAccessProvider)
                .allows(Enum$UserPermission.MANAGE_SETTINGS)) {
              return const SizedBox();
            }
            return Consumer(
              builder: (_, ref, _) {
                actionRef = ref;
                settingsContext = ref.context;
                return const SizedBox();
              },
            );
          },
        ),
      ),
    );
    Object? failure;
    await tester.runAsync(() async {
      try {
        await SignInActions(actionRef).save(
          before: before,
          proposed: proposed,
          accounts: false,
          admin: true,
          web: true,
        );
      } catch (error) {
        failure = error;
      }
    });
    expect(settingsContext.mounted, isFalse);
    expect(mode, 'UI_LOGIN');
    expect(failure, isNull);
    expect(container.read(authTypeKeyProvider), AuthType.uiLogin);
    expect(preferences.getInt(DBKeys.authType.name), AuthType.uiLogin.index);
    expect(store.uiLoginTokens()?.accessToken, 'access');
    expect(store.uiLoginTokens()?.refreshToken, 'refresh');
    expect(container.read(needsReauthProvider), isFalse);
    expect(container.read(authRecoveryTargetProvider), isNull);
  });

  /// Switches the server to Basic while [answer] replies to each operation, and
  /// says which instance id was recorded when each was sent.
  Future<
    ({
      Map<String, String?> recordedAt,
      ProviderContainer container,
      String? recorded,
    })
  >
  switchToBasic(
    WidgetTester tester,
    http.Response Function(String operation) answer,
  ) async {
    const url = 'http://192.168.1.10:4567';
    SharedPreferences.setMockInitialValues({
      DBKeys.authType.name: AuthType.none.index,
      DBKeys.serverExternalUrl.name: url,
      DBKeys.serverPortToggle.name: false,
    });
    FlutterSecureStorage.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await pinServerInstanceId(preferences, url, 'server-a');
    const before = SignInValues(
      mode: AuthType.none,
      username: 'admin',
      password: 'secret',
      audience: 'server',
      accessExpiry: 'PT5M',
      refreshExpiry: 'PT1440H',
    );
    final recordedAt = <String, String?>{};
    final transport = MockClient((request) async {
      var operation = RegExp(
        r'(?:query|mutation) (\w+)',
      ).firstMatch(request.body)!.group(1)!;
      if (request.headers.containsKey('authorization')) operation += '+Basic';
      recordedAt[operation] = pinnedServerInstanceId(preferences, url);
      return answer(operation);
    });
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        pendingTrackerOAuthStoreProvider.overrideWithValue(
          pending.createPendingTrackerOAuthStore(),
        ),
        settledAccountAccessProvider.overrideWithValue(
          AccountAccess(capability: AccountCapability.unsupported),
        ),
        unauthenticatedGraphQlClientProvider.overrideWithValue(
          GraphQLClient(
            link: HttpLink(
              'http://localhost/graphql',
              httpClient: transport,
              httpResponseDecoder: tsumiruHttpResponseDecoder,
            ),
            cache: GraphQLCache(),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    late WidgetRef actionRef;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (_, ref, _) {
            actionRef = ref;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.runAsync(() async {
      await container.read(authCredentialsStoreProvider.future);
      await container.read(credentialsProvider.future);
      final saved = SignInActions(actionRef).save(
        before: before,
        proposed: before.copyWith(mode: AuthType.basic),
        accounts: false,
        admin: true,
        web: false,
      );
      await saved.then<void>((_) {}, onError: (_) {});
    });
    return (
      recordedAt: recordedAt,
      container: container,
      recorded: pinnedServerInstanceId(preferences, url),
    );
  }

  http.Response basicSettings({required bool write}) {
    final settings = {
      '__typename': 'SettingsType',
      'authMode': 'BASIC_AUTH',
      'authUsername': 'admin',
      'authPassword': 'secret',
      'jwtAudience': 'server',
      'jwtTokenExpiry': 'PT5M',
      'jwtRefreshExpiry': 'PT1440H',
    };
    return http.Response(
      jsonEncode({
        'data': {
          '__typename': write ? 'Mutation' : 'Query',
          if (write)
            'setSettings': {
              '__typename': 'SetSettingsPayload',
              'settings': settings,
            }
          else
            'settings': settings,
        },
      }),
      200,
    );
  }

  testWidgets('the server is forgotten once it has switched to Basic', (
    tester,
  ) async {
    final result = await switchToBasic(
      tester,
      (operation) => basicSettings(write: operation == 'SetSignInSettings'),
    );
    // Until then, the lock keeps the new password from another server.
    expect(result.recordedAt, {
      'SetSignInSettings': 'server-a',
      'SignInSettings+Basic': null,
    });
    expect(result.recorded, isNull);
    expect(result.container.read(authTypeKeyProvider), AuthType.basic);
  });

  testWidgets('a switch to Basic whose answer was lost forgets it too', (
    tester,
  ) async {
    final result = await switchToBasic(
      tester,
      (operation) => operation == 'SetSignInSettings'
          ? throw http.ClientException('Connection reset')
          : http.Response('Unauthorized', 401),
    );
    expect(result.recordedAt['SignInSettings'], 'server-a');
    expect(result.recorded, isNull);
    expect(result.container.read(authRecoveryTargetProvider), AuthType.basic);
  });

  for (final (name, answer) in [
    (
      'refused by the server',
      () => http.Response('{"errors":[{"message":"no"}]}', 200),
    ),
    ('that never arrived', () => throw http.ClientException('No network')),
  ]) {
    testWidgets('a switch to Basic $name keeps it', (tester) async {
      final result = await switchToBasic(tester, (_) => answer());
      expect(result.recorded, 'server-a');
      expect(result.container.read(authTypeKeyProvider), AuthType.none);
    });
  }
}
