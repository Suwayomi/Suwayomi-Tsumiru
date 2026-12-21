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
import 'package:tsumiru/src/features/about/data/hosted_web_update.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/data/graphql/__generated__/account.graphql.dart';
import 'package:tsumiru/src/features/account/data/server_account_capability.dart';
import 'package:tsumiru/src/features/account/data/signed_out.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/auth/data/auth_credentials_store.dart';
import 'package:tsumiru/src/features/auth/data/auth_recovery_target.dart';
import 'package:tsumiru/src/features/auth/data/auth_state.dart';
import 'package:tsumiru/src/features/auth/presentation/reauth_banner.dart';
import 'package:tsumiru/src/features/onboarding/data/onboarding_complete.dart';
import 'package:tsumiru/src/features/onboarding/data/server_resolver.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/credential_popup/credentials_popup.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/routes/router_config.dart';
import 'package:tsumiru/src/utils/network/graphql_errors.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('an auth failure keeps saved credentials and requests UI sign-in even when the server reports no login', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      DBKeys.authType.name: AuthType.uiLogin.index,
      DBKeys.onboardingComplete.name: true,
    });
    final client = GraphQLClient(
      cache: GraphQLCache(),
      link: HttpLink(
        'http://localhost/graphql',
        httpClient: MockClient(
          (_) async => http.Response(
            '{"data":{"__typename":"Query","settings":{"__typename":"SettingsType","authMode":"NONE","jwtAudience":"server"}}}',
            200,
          ),
        ),
        httpResponseDecoder: tsumiruHttpResponseDecoder,
      ),
    );
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        unauthenticatedGraphQlClientProvider.overrideWithValue(client),
        settledAccountAccessProvider.overrideWithValue(
          AccountAccess(
            capability: AccountCapability.supported,
            user: Fragment$AccountDto(
              id: 2,
              username: 'reader',
              roles: const [],
              permissions: const [],
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authCredentialsStoreProvider.future);
    await container.read(credentialsProvider.future);
    final store = container.read(authCredentialsStoreProvider.notifier);
    await store.saveUiLoginTokens(accessToken: 'old', refreshToken: 'refresh');
    store.activateSession();
    final epoch = store.sessionEpoch;
    await container.read(authModeReconcilerProvider).reconcile();
    expect(container.read(authRecoveryTargetProvider), isNull);
    await container
        .read(authModeReconcilerProvider)
        .reconcile(authFailure: true);
    expect(container.read(authRecoveryTargetProvider), AuthType.uiLogin);
    expect(container.read(needsReauthProvider), isTrue);
    expect(container.read(authTypeKeyProvider), AuthType.uiLogin);
    expect(store.uiLoginTokens()?.accessToken, 'old');
    expect(store.sessionEpoch, epoch);
    container.read(authRecoveryTargetProvider.notifier).set(AuthType.uiLogin);
    await container
        .read(authModeReconcilerProvider)
        .reconcile(authFailure: true);
    expect(container.read(authRecoveryTargetProvider), AuthType.uiLogin);
  });

  test('auth failure before setup finishes stays silent', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      DBKeys.authType.name: AuthType.uiLogin.index,
    });
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(onboardingCompleteProvider), isFalse);
    await container
        .read(authModeReconcilerProvider)
        .reconcile(authFailure: true);
    expect(container.read(needsReauthProvider), isFalse);
    expect(container.read(authRecoveryTargetProvider), isNull);
  });

  testWidgets('skipped onboarding shows first-sign-in banner and dialog', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      DBKeys.onboardingComplete.name: true,
    });
    final probe = MockClient((request) async {
      if (request.method == 'GET') return http.Response('', 200);
      if (request.body.contains('downloadStatus')) {
        return http.Response(
          '{"errors":[{"message":"Unauthorized"}],"data":null}',
          200,
        );
      }
      return http.Response(
        '{"data":{"aboutServer":{"name":"Suwayomi-Server","version":"2.1"}}}',
        200,
      );
    });
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        authModeProbeHttpClientProvider.overrideWithValue(() => probe),
        settledAccountAccessProvider.overrideWithValue(
          AccountAccess(capability: AccountCapability.unknown),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: rootNavigatorKey,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const Scaffold(
            body: ReauthBannerHost(child: Text('library')),
          ),
        ),
      ),
    );
    await tester.pump();
    await container
        .read(authModeReconcilerProvider)
        .reconcile(authFailure: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('This server needs a login'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('Session expired. Sign in again.'), findsNothing);
    final dropdown = tester.widget<DropdownButtonFormField<AuthType>>(
      find.byType(DropdownButtonFormField<AuthType>),
    );
    expect(dropdown.initialValue, AuthType.uiLogin);
    expect(find.text('UI login'), findsOneWidget);
  });

  testWidgets('signed out shows first-sign-in banner and dialog', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      DBKeys.authType.name: AuthType.uiLogin.index,
      DBKeys.onboardingComplete.name: true,
    });
    final probe = MockClient((request) async {
      if (request.method == 'GET') return http.Response('', 200);
      if (request.body.contains('downloadStatus')) {
        return http.Response(
          '{"errors":[{"message":"Unauthorized"}],"data":null}',
          200,
        );
      }
      return http.Response(
        '{"data":{"aboutServer":{"name":"Suwayomi-Server","version":"2.1"}}}',
        200,
      );
    });
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        authModeProbeHttpClientProvider.overrideWithValue(() => probe),
        settledAccountAccessProvider.overrideWithValue(
          AccountAccess(
            capability: AccountCapability.supported,
            user: Fragment$AccountDto(
              id: 2,
              username: 'reader',
              roles: const [],
              permissions: const [],
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authCredentialsStoreProvider.future);
    await container.read(credentialsProvider.future);
    await container.read(signedOutProvider.notifier).set(true);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: rootNavigatorKey,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const Scaffold(
            body: ReauthBannerHost(child: Text('library')),
          ),
        ),
      ),
    );
    await tester.pump();
    await container
        .read(authModeReconcilerProvider)
        .reconcile(authFailure: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('This server needs a login'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('Session expired. Sign in again.'), findsNothing);
    final dropdown = tester.widget<DropdownButtonFormField<AuthType>>(
      find.byType(DropdownButtonFormField<AuthType>),
    );
    expect(dropdown.initialValue, AuthType.uiLogin);
  });

  testWidgets('an auth failure while signed out shows the first sign-in prompt instead of session expired', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      DBKeys.authType.name: AuthType.uiLogin.index,
      DBKeys.onboardingComplete.name: true,
    });
    final probe = MockClient((request) async {
      if (request.method == 'GET') return http.Response('', 200);
      if (request.body.contains('downloadStatus')) {
        return http.Response(
          '{"errors":[{"message":"Unauthorized"}],"data":null}',
          200,
        );
      }
      return http.Response(
        '{"data":{"aboutServer":{"name":"Suwayomi-Server","version":"2.1"}}}',
        200,
      );
    });
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        authModeProbeHttpClientProvider.overrideWithValue(() => probe),
        settledAccountAccessProvider.overrideWithValue(
          AccountAccess(capability: AccountCapability.unknown),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(signedOutProvider.notifier).set(true);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: rootNavigatorKey,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const Scaffold(
            body: ReauthBannerHost(child: Text('library')),
          ),
        ),
      ),
    );
    await tester.pump();
    await container
        .read(authModeReconcilerProvider)
        .reconcile(authFailure: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('This server needs a login'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.text('Session expired. Sign in again.'), findsNothing);
    final dropdown = tester.widget<DropdownButtonFormField<AuthType>>(
      find.byType(DropdownButtonFormField<AuthType>),
    );
    expect(dropdown.initialValue, AuthType.uiLogin);
  });

  testWidgets('expired session shows expired-session banner and dialog', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      DBKeys.authType.name: AuthType.uiLogin.index,
      DBKeys.onboardingComplete.name: true,
    });
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(
          await SharedPreferences.getInstance(),
        ),
        authModeProbeHttpClientProvider.overrideWithValue(() {
          throw StateError('probe must not run for a stored session');
        }),
        settledAccountAccessProvider.overrideWithValue(
          AccountAccess(
            capability: AccountCapability.supported,
            user: Fragment$AccountDto(
              id: 2,
              username: 'reader',
              roles: const [],
              permissions: const [],
            ),
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await container.read(authCredentialsStoreProvider.future);
    await container.read(credentialsProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          navigatorKey: rootNavigatorKey,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const Scaffold(
            body: ReauthBannerHost(child: Text('library')),
          ),
        ),
      ),
    );
    await tester.pump();
    await container
        .read(authModeReconcilerProvider)
        .reconcile(authFailure: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Session expired. Sign in again.'), findsOneWidget);
    expect(find.text('Re-authenticate'), findsOneWidget);
    expect(find.text('This server needs a login'), findsNothing);
    final dropdown = tester.widget<DropdownButtonFormField<AuthType>>(
      find.byType(DropdownButtonFormField<AuthType>),
    );
    expect(dropdown.initialValue, AuthType.uiLogin);
  });

  testWidgets('hosted mode syncs sign-in mode and shows login page', (
    tester,
  ) async {
    Future<ProviderContainer> make(Map<String, Object> initial) async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues(initial);
      return ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(
            await SharedPreferences.getInstance(),
          ),
          hostedWebProvider.overrideWithValue(true),
          hostedWebProbeResultProvider.overrideWith(
            () => HostedWebProbeResult(HostedProbeResult.hostedUiLogin),
          ),
          settledAccountAccessProvider.overrideWithValue(
            AccountAccess(capability: AccountCapability.unknown),
          ),
          accountProbeHttpClientProvider.overrideWithValue(
            () => MockClient(
              (_) async => http.Response('{"data":{"__typename":"Query"}}', 200),
            ),
          ),
        ],
      );
    }

    await tester.runAsync(() async {
      for (final (probe, stored, expected) in [
        (HostedProbeResult.hostedUiLogin, AuthType.basic, AuthType.none),
        (HostedProbeResult.hostedUiLogin, AuthType.uiLogin, AuthType.uiLogin),
        (HostedProbeResult.hostedOpen, AuthType.uiLogin, AuthType.none),
        (HostedProbeResult.hostedBasic, AuthType.simpleLogin, AuthType.none),
      ]) {
        final c = await make({DBKeys.authType.name: stored.index});
        await c.read(authCredentialsStoreProvider.future);
        await c.read(credentialsProvider.future);
        await c.read(credentialsProvider.notifier).set('Basic stale');
        final store = c.read(authCredentialsStoreProvider.notifier);
        await store.saveSimpleLoginCookie('JSESSIONID=stale');
        await store.saveUiLoginTokens(accessToken: 'at', refreshToken: 'rt');
        await applyHostedSignInMode(c, probe);
        expect(c.read(authTypeKeyProvider), expected);
        expect(await c.read(credentialsProvider.future), isNull);
        final saved = await c.read(authCredentialsStoreProvider.future);
        expect(saved.simpleLoginCookie, isNull);
        expect(saved.uiAccessToken, 'at');
        c.dispose();
      }
    });

    final c = await make({DBKeys.onboardingComplete.name: true});
    addTearDown(c.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: c,
        child: MaterialApp.router(
          routerConfig: c.read(routerConfigProvider),
          builder: (_, child) => ReauthBannerHost(child: child!),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
        ),
      ),
    );
    await tester.pump();
    await c.read(authModeReconcilerProvider).reconcile(authFailure: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Log in'), findsOneWidget);
    expect(find.text('This server needs a login'), findsNothing);
    expect(find.text('Session expired. Sign in again.'), findsNothing);
    expect(find.text('Credentials'), findsNothing);
  });
}
