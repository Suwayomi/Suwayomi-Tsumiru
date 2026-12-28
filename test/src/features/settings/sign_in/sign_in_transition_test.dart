import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/constants/enum.dart';
import 'package:tsumiru/src/features/account/data/account_providers.dart';
import 'package:tsumiru/src/features/account/domain/account_access.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/sign_in/data/sign_in_repository.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/sign_in/data/sign_in_transition.dart';
import 'package:tsumiru/src/features/settings/presentation/server/widget/sign_in/graphql/__generated__/sign_in.graphql.dart';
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
          from: AuthType.simpleLogin,
          to: AuthType.simpleLogin,
          diff: const SignInDiff(password: true),
          admin: true,
          web: false,
          sameOrigin: false,
          follow: SignInFollowUp.simple,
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
      for (final row in [
        for (final d in const [
          SignInDiff(username: true),
          SignInDiff(password: true),
        ])
          (
            to: AuthType.none,
            diff: d,
            creds: false,
            follow: SignInFollowUp.keepSession,
            refusal: null,
          ),
        for (final m in const [
          AuthType.basic,
          AuthType.simpleLogin,
          AuthType.uiLogin,
        ])
          (
            to: m,
            diff: const SignInDiff(),
            creds: false,
            follow: null,
            refusal: SignInRefusal.credentialsRequired,
          ),
        (
          to: AuthType.uiLogin,
          diff: const SignInDiff(username: true, password: true),
          creds: true,
          follow: null,
          refusal: SignInRefusal.separateSaves,
        ),
      ]) {
        final r = decideSignInTransition(
          accounts: true,
          currentMode: AuthType.none,
          finalMode: row.to,
          diff: row.diff,
          admin: true,
          web: true,
          sameOrigin: true,
          hasCredentials: row.creds,
        );
        expect(r.followUp, row.follow);
        expect(r.refusal, row.refusal);
      }
    },
  );

  testWidgets('picking a mode without credentials asks for them', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        isWebProvider.overrideWithValue(true),
        webSameOriginProvider.overrideWithValue(true),
        settledAccountAccessProvider.overrideWithValue(AccountAccess(capability: AccountCapability.unsupported)),
        signInAccountsCapabilityProvider.overrideWith((_) async => AccountCapability.supported),
        signInSettingsProvider.overrideWith((_) async => Fragment$SignInSettingsDto(
          authMode: Enum$AuthMode.NONE, authUsername: '', authPassword: '',
          jwtAudience: 'suwayomi-server-api', jwtTokenExpiry: 'PT5M', jwtRefreshExpiry: 'PT1440H',
        )),
      ],
      child: const MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: SingleChildScrollView(child: SignInSection())),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Authentication mode'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('UI login'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AlertDialog, 'UI login'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a username and password first.'), findsOneWidget);
  });
}
