import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/data/account_permission.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/data/graphql/__generated__/account.graphql.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/sign_in/data/sign_in_repository.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/sign_in/data/sign_in_transition.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/sign_in/sign_in_section.dart';
import 'package:tsumiru/src/global_providers/global_providers.dart';
import 'package:tsumiru/src/graphql/__generated__/schema.graphql.dart';
import 'package:tsumiru/src/l10n/generated/app_localizations.dart';
import 'package:tsumiru/src/utils/platform/web_auth_mode.dart';

void main() {
  test(
    'sign-in transitions choose the required follow-up or refuse unsafe modes',
    () {
      final cases = [
        (
          accounts: false,
          from: AuthType.none,
          to: AuthType.uiLogin,
          diff: const SignInDiff(),
          admin: true,
          web: false,
          sameOrigin: false,
          follow: SignInFollowUp.ui,
          refusal: null,
        ),
        (
          accounts: false,
          from: AuthType.uiLogin,
          to: AuthType.none,
          diff: const SignInDiff(),
          admin: true,
          web: false,
          sameOrigin: false,
          follow: SignInFollowUp.none,
          refusal: null,
        ),
        (
          accounts: false,
          from: AuthType.none,
          to: AuthType.uiLogin,
          diff: const SignInDiff(audience: true, password: true),
          admin: true,
          web: false,
          sameOrigin: false,
          follow: SignInFollowUp.reauthenticate,
          refusal: null,
        ),
        for (final mode in [AuthType.basic, AuthType.simpleLogin]) ...[
          (
            accounts: true,
            from: AuthType.uiLogin,
            to: mode,
            diff: const SignInDiff(),
            admin: false,
            web: false,
            sameOrigin: false,
            follow: null,
            refusal: SignInRefusal.adminOnly,
          ),
          (
            accounts: false,
            from: AuthType.none,
            to: mode,
            diff: const SignInDiff(),
            admin: true,
            web: true,
            sameOrigin: false,
            follow: null,
            refusal: SignInRefusal.unsupportedWebMode,
          ),
          for (final sameOrigin in [true, false])
            (
              accounts: true,
              from: AuthType.none,
              to: mode,
              diff: const SignInDiff(),
              admin: true,
              web: true,
              sameOrigin: sameOrigin,
              follow: sameOrigin ? SignInFollowUp.reloadBrowser : null,
              refusal: sameOrigin ? null : SignInRefusal.unsupportedWebMode,
            ),
        ],
      ];
      for (final row in cases) {
        final result = decideSignInTransition(
          accounts: row.accounts,
          currentMode: row.from,
          finalMode: row.to,
          diff: row.diff,
          admin: row.admin,
          web: row.web,
          sameOrigin: row.sameOrigin,
          hasCredentials: true,
        );
        expect(result.followUp, row.follow, reason: '$row');
        expect(result.refusal, row.refusal, reason: '$row');
      }
      for (final diff in const [
        SignInDiff(username: true),
        SignInDiff(password: true),
      ]) {
        final result = decideSignInTransition(
          accounts: true,
          currentMode: AuthType.none,
          finalMode: AuthType.none,
          diff: diff,
          admin: true,
          web: true,
          sameOrigin: true,
          hasCredentials: false,
        );
        expect(result.followUp, SignInFollowUp.keepSession);
        expect(result.refusal, isNull);
      }
      for (final mode in const [
        AuthType.basic,
        AuthType.simpleLogin,
        AuthType.uiLogin,
      ]) {
        final result = decideSignInTransition(
          accounts: true,
          currentMode: AuthType.none,
          finalMode: mode,
          diff: const SignInDiff(),
          admin: true,
          web: true,
          sameOrigin: true,
          hasCredentials: false,
        );
        expect(result.followUp, isNull);
        expect(result.refusal, SignInRefusal.credentialsRequired);
      }
    },
  );

  testWidgets('SignInSection shows admin username and enables mode prompts', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    Future<void> pumpSection({
      required String username,
      required String password,
    }) async {
      final transport = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'data': {
              '__typename': 'Query',
              'settings': {
                '__typename': 'SettingsType',
                'authMode': 'NONE',
                'authUsername': username,
                'authPassword': password,
                'jwtAudience': 'suwayomi-server-api',
                'jwtTokenExpiry': 'PT5M',
                'jwtRefreshExpiry': 'PT1440H',
              },
            },
          }),
          200,
        ),
      );
      final client = GraphQLClient(
        link: HttpLink('http://localhost/graphql', httpClient: transport),
        cache: GraphQLCache(),
      );
      final access = AccountAccess(
        capability: AccountCapability.supported,
        user: Fragment$AccountDto(
          id: 1,
          username: 'admin',
          permissions: const [],
          roles: const [Enum$UserRole.ADMIN],
        ),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            isWebProvider.overrideWithValue(true),
            webSameOriginProvider.overrideWithValue(true),
            settledAccountAccessProvider.overrideWithValue(access),
            signInAccountsCapabilityProvider.overrideWith(
              (ref) async => AccountCapability.supported,
            ),
            signInSettingsRepositoryProvider.overrideWithValue(
              SignInSettingsRepository(
                client,
                permissions: AccountPermissionGuard(() => access),
              ),
            ),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const Scaffold(
              body: SingleChildScrollView(child: SignInSection()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pumpSection(username: 'admin', password: 'tsumiru-test-pass');
    expect(find.text('Admin username'), findsOneWidget);
    expect(find.text('admin'), findsOneWidget);

    await pumpSection(username: '', password: '');
    await tester.tap(find.text('Authentication mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('UI login'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, 'UI login'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Admin username'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Admin password'), findsOneWidget);
  });
}
