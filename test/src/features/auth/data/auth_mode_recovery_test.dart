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
  test('masked NONE recovery preserves the current credentials', () async {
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

  testWidgets('server switch probes the new server for first sign-in', (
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

  testWidgets('hosted mode clears stale Basic/Simple creds and reloads once on mid-session Unauthorized', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      DBKeys.authType.name: AuthType.basic.index,
      DBKeys.onboardingComplete.name: true,
    });
    var reloads = 0;
    final prefs = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        hostedWebProvider.overrideWithValue(true),
        hostedWebProbeResultProvider.overrideWith(
          () => HostedWebProbeResult(HostedProbeResult.hostedOpen),
        ),
        hostedSessionReloadProvider.overrideWithValue(() => ++reloads <= 2),
        settledAccountAccessProvider.overrideWithValue(
          AccountAccess(capability: AccountCapability.unknown),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.runAsync(() async {
      await container.read(authCredentialsStoreProvider.future);
      await container.read(credentialsProvider.future);
      await container.read(credentialsProvider.notifier).set('Basic stale');
      await container
          .read(authCredentialsStoreProvider.notifier)
          .saveSimpleLoginCookie('JSESSIONID=stale');
      await container
          .read(authCredentialsStoreProvider.notifier)
          .saveUiLoginTokens(accessToken: 'at', refreshToken: 'rt');

      await applyHostedSignInMode(container, HostedProbeResult.hostedUiLogin);
      expect(container.read(authTypeKeyProvider), AuthType.none);
      expect(await container.read(credentialsProvider.future), isNull);
      expect(
        (await container.read(authCredentialsStoreProvider.future))
            .simpleLoginCookie,
        isNull,
      );
      expect(
        (await container.read(authCredentialsStoreProvider.future))
            .uiAccessToken,
        'at',
      );

      container.read(authTypeKeyProvider.notifier).update(AuthType.uiLogin);
      await applyHostedSignInMode(container, HostedProbeResult.hostedUiLogin);
      expect(container.read(authTypeKeyProvider), AuthType.uiLogin);
      expect(
        (await container.read(authCredentialsStoreProvider.future))
            .uiAccessToken,
        'at',
      );

      await container.read(credentialsProvider.notifier).set('Basic stale');
      await container
          .read(authCredentialsStoreProvider.notifier)
          .saveSimpleLoginCookie('JSESSIONID=stale');
      await applyHostedSignInMode(container, HostedProbeResult.hostedOpen);
      expect(container.read(authTypeKeyProvider), AuthType.none);
      expect(await container.read(credentialsProvider.future), isNull);
      expect(
        (await container.read(authCredentialsStoreProvider.future))
            .simpleLoginCookie,
        isNull,
      );

      await applyHostedSignInMode(container, HostedProbeResult.hostedOpen);
      expect(container.read(authTypeKeyProvider), AuthType.none);
    });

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
    expect(reloads, 1);
    expect(find.text('This server needs a login'), findsNothing);
    expect(find.text('Session expired. Sign in again.'), findsNothing);

    container
        .read(hostedWebProbeResultProvider.notifier)
        .update(HostedProbeResult.hostedBasic);
    await container
        .read(authModeReconcilerProvider)
        .reconcile(authFailure: true);
    await tester.pump();
    expect(reloads, 2);
    expect(find.text('This server needs a login'), findsNothing);
    expect(find.text('Session expired. Sign in again.'), findsNothing);

    await container
        .read(authModeReconcilerProvider)
        .reconcile(authFailure: true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(reloads, 3);
    expect(find.text('This server needs a login'), findsOneWidget);
    expect(find.text('Session expired. Sign in again.'), findsNothing);
  });
}
