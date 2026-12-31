import 'dart:async';
import 'dart:convert';

import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../../../../constants/enum.dart';
import '../../../../../../../global_providers/global_providers.dart';
import '../../../../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../../../../routes/router_config.dart';
import '../../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../../utils/network/graphql_errors.dart';
import '../../../../../../../utils/network/server_instance_lock.dart';
import '../../../../../../../utils/platform/web_auth_mode.dart';
import '../../../../../../about/data/web_update_browser.dart';
import '../../../../../../account/data/account_permission.dart';
import '../../../../../../account/data/account_providers.dart';
import '../../../../../../auth/data/auth_coordinator.dart';
import '../../../../../../auth/data/auth_credentials_store.dart';
import '../../../../../../auth/data/auth_recovery_target.dart';
import '../../../../../../auth/data/auth_state.dart';
import '../../../../../../local_server/data/local_server_controller.dart';
import '../../../../../../offline/data/background/background_download_controller_shim.dart';
import '../../../../../../offline/data/offline_server_identity_repository.dart';
import '../../credential_popup/credentials_popup.dart';
import '../../credential_popup/login_credentials_popup.dart';
import '../graphql/__generated__/sign_in.graphql.dart';
import 'sign_in_executor.dart';
import 'sign_in_repository.dart';
import 'sign_in_transition.dart';

AuthType signInMode(Enum$AuthMode mode) => switch (mode) {
  Enum$AuthMode.NONE => AuthType.none,
  Enum$AuthMode.BASIC_AUTH => AuthType.basic,
  Enum$AuthMode.SIMPLE_LOGIN => AuthType.simpleLogin,
  Enum$AuthMode.UI_LOGIN => AuthType.uiLogin,
  Enum$AuthMode.$unknown => throw StateError('Unknown server sign-in mode'),
};

Enum$AuthMode serverSignInMode(AuthType mode) => switch (mode) {
  AuthType.none => Enum$AuthMode.NONE,
  AuthType.basic => Enum$AuthMode.BASIC_AUTH,
  AuthType.simpleLogin => Enum$AuthMode.SIMPLE_LOGIN,
  AuthType.uiLogin => Enum$AuthMode.UI_LOGIN,
};

SignInValues signInValues(Fragment$SignInSettingsDto data) => SignInValues(
  mode: signInMode(data.authMode),
  username: data.authUsername,
  password: data.authPassword,
  audience: data.jwtAudience,
  accessExpiry: data.jwtTokenExpiry,
  refreshExpiry: data.jwtRefreshExpiry,
);

GraphQLClient signInClient(GraphQLClient raw, Map<String, String> headers) =>
    GraphQLClient(
      link: Link.function(
        (request, [forward]) => forward!(
          request.updateContextEntry<HttpLinkHeaders>(
            (entry) =>
                HttpLinkHeaders(headers: {...?entry?.headers, ...headers}),
          ),
        ),
      ).concat(raw.link),
      cache: GraphQLCache(),
      queryRequestTimeout: raw.queryManager.requestTimeout,
    );

class SignInPreflightException implements Exception {
  const SignInPreflightException(this.reason);
  final String reason;
}

class SignInActions {
  SignInActions(this.ref);
  final WidgetRef ref;

  Future<void> preflight({
    required bool accounts,
    required SignInValues before,
    required SignInValues proposed,
  }) async {
    if (!accounts) return;
    final diff = proposed.difference(before);
    if (proposed.mode != AuthType.none &&
        (diff.credentials ||
            (before.mode != AuthType.uiLogin &&
                proposed.mode == AuthType.uiLogin))) {
      if (proposed.username.trim().isEmpty ||
          proposed.password.trim().isEmpty) {
        throw const SignInPreflightException('credentials');
      }
    }
    if ((!diff.username || proposed.username.trim().isEmpty) &&
        !(before.mode != AuthType.uiLogin &&
            proposed.mode == AuthType.uiLogin)) {
      return;
    }
    final access = ref.read(settledAccountAccessProvider);
    if (!access.allows(Enum$UserPermission.MANAGE_USERS)) {
      throw const SignInPreflightException('permission');
    }
    final repository = ref.read(accountRepositoryProvider);
    int? after;
    do {
      final page = await repository.usersForSignInPreflight(
        first: 100,
        after: after,
        search: proposed.username.trim(),
      );
      if (page == null) throw const SignInPreflightException('unknown');
      if (page.nodes.any(
        (user) =>
            user.id != 1 &&
            user.username.toLowerCase() ==
                proposed.username.trim().toLowerCase(),
      )) {
        throw const SignInPreflightException('taken');
      }
      if (!page.pageInfo.hasNextPage) return;
      final next = page.pageInfo.endCursor;
      if (next == null || next == after) {
        throw const SignInPreflightException('unknown');
      }
      after = next;
    } while (true);
  }

  Future<void> save({
    required SignInValues before,
    required SignInValues proposed,
    required bool accounts,
    required bool admin,
    required bool web,
    ProviderContainer? scope,
  }) async {
    // The default Server tab can unmount this widget during the handover.
    final container =
        scope ?? ProviderScope.containerOf(ref.context, listen: false);
    final sameOrigin = container.read(webSameOriginProvider);
    final access = container.read(settledAccountAccessProvider);
    final permissions = AccountPermissionGuard(() => access);
    permissions.require(Enum$UserPermission.MANAGE_SETTINGS);
    final raw = container.read(unauthenticatedGraphQlClientProvider);
    final address = container.read(currentServerAddressProvider);
    final store = container.read(authCredentialsStoreProvider.notifier);
    final old = await container.read(authCredentialsStoreProvider.future);
    final basic = await container.read(credentialsProvider.future);
    final coordinator = container.read(authCoordinatorProvider.notifier);
    final background = container.read(backgroundDownloadControllerProvider);
    final oldMode = container.read(authTypeKeyProvider) ?? AuthType.none;
    final oldHeaders = switch (oldMode) {
      AuthType.none => <String, String>{},
      AuthType.basic => {'Authorization': ?basic},
      AuthType.simpleLogin => old.simpleLoginCookieHeader ?? <String, String>{},
      AuthType.uiLogin => old.uiAuthorizationHeader ?? <String, String>{},
    };
    final oldClient = signInClient(raw, oldHeaders);
    final repository = SignInSettingsRepository(
      oldClient,
      permissions: permissions,
    );
    final diff = proposed.difference(before);
    final patch = Input$PartialSettingsTypeInput.fromJson({
      if (proposed.mode != before.mode)
        'authMode': serverSignInMode(proposed.mode).name,
      if (diff.username) 'authUsername': proposed.username,
      if (diff.password) 'authPassword': proposed.password,
      if (diff.audience) 'jwtAudience': proposed.audience,
      if (diff.accessExpiry) 'jwtTokenExpiry': proposed.accessExpiry,
      if (diff.refreshExpiry) 'jwtRefreshExpiry': proposed.refreshExpiry,
    });
    var reloadBrowser = false;
    var effectiveUsername = before.username;
    UiLoginTokens? tokens;
    String? cookie;
    String? header;

    Future<GraphQLClient> stage(
      SignInValues values, {
      bool retry = false,
    }) async {
      Map<String, String> headers = {};
      switch (values.mode) {
        case AuthType.none:
          break;
        case AuthType.basic:
          header =
              'Basic ${base64.encode(utf8.encode('${values.username}:${values.password}'))}';
          headers = {'Authorization': header!};
        case AuthType.simpleLogin:
          cookie = await coordinator.verifySimpleCredentials(
            serverBaseUrl: coordinator.activeServerBaseUrl(),
            username: values.username,
            password: values.password,
          );
          headers = {'Cookie': cookie!};
        case AuthType.uiLogin:
          final deadline = DateTime.now().add(const Duration(seconds: 15));
          var delay = const Duration(milliseconds: 200);
          while (true) {
            try {
              final remaining = deadline.difference(DateTime.now());
              if (remaining <= Duration.zero) {
                throw TimeoutException('Admin sign-in timed out');
              }
              tokens = await coordinator
                  .verifyUiCredentials(
                    gqlClient: raw,
                    username: values.username,
                    password: values.password,
                  )
                  .timeout(remaining);
              break;
            } catch (_) {
              if (!retry || DateTime.now().add(delay).isAfter(deadline)) {
                rethrow;
              }
              await Future<void>.delayed(delay);
              delay = Duration(
                milliseconds: (delay.inMilliseconds * 2).clamp(200, 2000),
              );
            }
          }
          headers = {'Authorization': 'Bearer ${tokens!.accessToken}'};
      }
      return signInClient(raw, headers);
    }

    // Basic auth hides the server's id, so a check would refuse the rest of
    // the change. Only once the server has switched: until then the lock keeps
    // the new password from reaching another server.
    Future<void> forgetIfNowBasic(AuthType mode) async {
      if (mode != AuthType.basic ||
          container.read(localServerEnabledProvider)) {
        return;
      }
      await forgetRecordedServer(container.read(sharedPreferencesProvider));
    }

    void requestSignIn(AuthType mode) {
      container.read(authRecoveryTargetProvider.notifier).set(mode);
      container.read(needsReauthProvider.notifier).set(true);
    }

    try {
      routeAfterIdentityChange(const ServerSignInRoute().location);
      await background.changeIdentity(() async {
        await SignInExecutor(
          write: () async {
            final result = await repository.write(patch);
            if (result == null) throw const SignInPreflightException('unknown');
            effectiveUsername = result.authUsername;
            return signInValues(result);
          },
          read: () async {
            final Fragment$SignInSettingsDto? data;
            try {
              data = await repository.settings();
            } catch (error) {
              // The old sign-in no longer works: the change went through.
              final cause = error is OperationMessageException
                  ? error.exception
                  : error;
              if (isSignInSessionEnded(cause)) {
                await forgetIfNowBasic(proposed.mode);
              }
              rethrow;
            }
            if (data == null) throw const SignInPreflightException('unknown');
            effectiveUsername = data.authUsername;
            return signInValues(data);
          },
          authenticate: (follow, effective) async {
            await forgetIfNowBasic(effective.mode);
            if (follow == SignInFollowUp.reloadBrowser) {
              reloadBrowser = true;
              return;
            }
            final candidate = await stage(
              effective,
              retry: follow == SignInFollowUp.retryAdmin,
            );
            final data = await SignInSettingsRepository(
              candidate,
              permissions: permissions,
            ).settings();
            if (data == null || signInMode(data.authMode) != effective.mode) {
              throw const SignInPreflightException('unknown');
            }
            if (effective.mode == AuthType.uiLogin) {
              await coordinator.adoptUiLoginTokens(
                gqlClient: raw,
                tokens: tokens!,
                forEpoch: store.serverEpoch,
                address: address,
                username: effective.username,
              );
            } else if (effective.mode == AuthType.simpleLogin) {
              await store.saveSimpleLoginCookie(
                cookie!,
                password: effective.password,
              );
            } else if (effective.mode == AuthType.basic) {
              await container.read(credentialsProvider.notifier).set(header!);
            }
          },
          commit: (mode) async {
            // The browser sends Basic/Simple credentials itself after the reload.
            if (reloadBrowser) mode = AuthType.none;
            container.read(authTypeKeyProvider.notifier).update(mode);
            if (mode != AuthType.uiLogin) await store.clearUiLoginTokens();
            if (mode != AuthType.simpleLogin) {
              await store.clearSimpleLoginCookie();
            }
            if (mode != AuthType.basic) await store.clearBasicCredentials();
            container
                .read(authUsernameProvider.notifier)
                .update(effectiveUsername);
            container.read(authRecoveryTargetProvider.notifier).set(null);
            container.read(needsReauthProvider.notifier).set(false);
          },
          requestSignIn: requestSignIn,
        ).run(
          before: before,
          proposed: proposed,
          decide: (effective) => decideSignInTransition(
            accounts: accounts,
            currentMode: before.mode,
            finalMode: effective.mode,
            diff: effective.difference(before),
            admin: admin,
            web: web,
            sameOrigin: sameOrigin,
            hasCredentials:
                effective.username.trim().isNotEmpty &&
                effective.password.trim().isNotEmpty,
          ),
        );
      });
      if (reloadBrowser) reloadWebBuild();
    } finally {
      container.invalidate(signInSettingsProvider);
    }
  }
}
