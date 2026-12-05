// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../constants/db_keys.dart';
import '../../../constants/endpoints.dart';
import '../../../constants/enum.dart';
import '../../../global_providers/global_providers.dart';
import '../../../routes/router_config.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/misc/toast/toast.dart';
import '../../../utils/motion/reduce_motion.dart';
import '../../account/data/account_actions.dart';
import '../../account/data/account_providers.dart';
import '../../account/data/server_account_capability.dart';
import '../../account/domain/account_access.dart';
import '../../account/presentation/account_code_dialog.dart';
import '../../offline/data/background/background_download_controller_shim.dart';
import '../../settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import '../../settings/presentation/server/widget/credential_popup/login_credentials_popup.dart';
import '../../settings/presentation/server/widget/sign_in/graphql/__generated__/sign_in.graphql.dart';
import '../data/auth_coordinator.dart';
import '../data/auth_credentials_store.dart';
import '../data/auth_recovery_target.dart';
import '../data/auth_state.dart';
import '../data/secure_credentials_provider.dart';

Future<void> performSignIn(
  WidgetRef ref, {
  required AuthType authType,
  required String serverBaseUrl,
  required String username,
  required String password,
  VoidCallback? onAuthenticated,
}) {
  resetCredentialWriteFailure();
  return ref.read(backgroundDownloadControllerProvider).changeIdentity(() async {
    final store = ref.read(authCredentialsStoreProvider.notifier);

    final coordinator = ref.read(authCoordinatorProvider.notifier);
    switch (authType) {
      case AuthType.basic:
        await coordinator.loginBasic(
          serverBaseUrl: serverBaseUrl,
          username: username,
          password: password,
        );
      case AuthType.simpleLogin:
        await coordinator.loginSimple(
          serverBaseUrl: serverBaseUrl,
          username: username,
          password: password,
        );
      case AuthType.uiLogin:
        await coordinator.loginUi(
          gqlClient: ref.read(unauthenticatedGraphQlClientProvider),
          username: username,
          password: password,
          serverBaseUrl: serverBaseUrl,
        );
      case AuthType.none:
        final status = await ref
            .read(unauthenticatedGraphQlClientProvider)
            .query$ServerSignInStatus(
              Options$Query$ServerSignInStatus(
                fetchPolicy: FetchPolicy.noCache,
              ),
            )
            .getData((data) => data.settings);
        if (status == null) {
          throw StateError('Could not verify anonymous access');
    }
    }
    if (authType != AuthType.none) onAuthenticated?.call();
    if (authType != AuthType.uiLogin) await store.clearUiLoginTokens();
    if (authType != AuthType.simpleLogin) await store.clearSimpleLoginCookie();
    if (authType != AuthType.basic) await store.clearBasicCredentials();
    ref.read(authUsernameProvider.notifier).update(username);
    ref.read(authTypeKeyProvider.notifier).update(authType);
    ref.read(authRecoveryTargetProvider.notifier).set(null);
    ref.read(needsReauthProvider.notifier).set(false);
    // Sign-in remains active in memory even when it cannot be saved for next launch.
    if (credentialWriteFailedThisRun) {
      final context = rootNavigatorKey.currentContext;
      if (context != null && context.mounted) {
        ref.read(toastProvider)?.show(context.l10n.authCredentialsNotSaved);
      }
    }
  });
}

String resolveSignInBaseUrl(WidgetRef ref, {bool watch = false}) =>
    Endpoints.baseApi(
      baseUrl:
          (watch
              ? ref.watch(serverUrlProvider)
              : ref.read(serverUrlProvider)) ??
          DBKeys.serverUrl.initial,
      port: watch
          ? ref.watch(serverPortProvider)
          : ref.read(serverPortProvider),
      addPort:
          (watch
                  ? ref.watch(serverPortToggleProvider)
                  : ref.read(serverPortToggleProvider))
              .ifNull(),
      appendApiToUrl: false,
    );

Future<TestConnectionFailureKind?> submitSignIn(
  WidgetRef ref, {
  required AuthType authType,
  required String serverBaseUrl,
  required String username,
  required String password,
  VoidCallback? onAuthenticated,
}) async {
  try {
    await performSignIn(
      ref,
      authType: authType,
      serverBaseUrl: serverBaseUrl,
      username: username,
      password: password,
      onAuthenticated: onAuthenticated,
    );
    return null;
  } catch (e) {
    return classifyAuthError(e).kind;
  }
}

bool useShowAccountCodes(
  WidgetRef ref, {
  required String baseUrl,
  required AuthType authType,
}) {
  final serverAccountCapability = useServerAccountCapability(
    ref,
    baseUrl,
    authType,
  );
  return authType == AuthType.uiLogin &&
      (ref.watch(authTypeKeyProvider) != AuthType.uiLogin ||
          ref.watch(settledAccountAccessProvider).capability !=
              AccountCapability.unsupported) &&
      serverAccountCapability != AccountCapability.unsupported;
}

Future<bool> openAccountCodeDialog(
  BuildContext context,
  WidgetRef ref,
  AccountCodeMode mode,
) async {
  final redeem = ref.read(accountActionsProvider).redeemCode;
  var completed = false;
  await showDialog<void>(
    context: context,
    builder: (_) => AccountCodeDialog(
      mode: mode,
      onSubmit: ({required code, username, required password}) async {
        await redeem(code: code, username: username, password: password);
        completed = true;
      },
    ),
    animationStyle: context.motionStyle,
  );
  return completed;
}
