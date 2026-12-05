import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../constants/db_keys.dart';
import '../../../constants/endpoints.dart';
import '../../../constants/enum.dart';
import '../../../global_providers/global_providers.dart';
import '../../../graphql/__generated__/schema.graphql.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/platform/web_auth_mode.dart';
import '../../about/data/hosted_web_update.dart';
import '../../about/data/web_update_browser.dart';
import '../../account/data/account_providers.dart';
import '../../account/data/signed_out.dart';
import '../../offline/data/offline_server_identity_repository.dart';
import '../../onboarding/data/onboarding_complete.dart';
import '../../onboarding/data/server_resolver.dart';
import '../../settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import '../../settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import '../../settings/presentation/server/widget/credential_popup/credentials_popup.dart';
import '../../settings/presentation/server/widget/sign_in/graphql/__generated__/sign_in.graphql.dart';
import 'auth_credentials_store.dart';
import 'auth_session_status.dart';
import 'auth_state.dart';
import 'custom_headers_store.dart';

class AuthRecoveryTarget extends Notifier<AuthType?> {
  @override
  AuthType? build() {
    ref.watch(currentServerAddressProvider);
    return null;
  }

  void set(AuthType? mode) => state = mode;
}

final authRecoveryTargetProvider =
    NotifierProvider<AuthRecoveryTarget, AuthType?>(AuthRecoveryTarget.new);

final hostedUiLoginRequiredProvider = Provider<bool>((ref) {
  if (!ref.watch(hostedWebProvider)) return false;
  final probe = ref.watch(hostedWebProbeResultProvider);
  final authType = ref.watch(authTypeKeyProvider) ?? AuthType.none;
  final hasCredentials = ref.watch(hasStoredCredentialsProvider);
  final signedOut = ref.watch(signedOutProvider);
  final needsReauth = ref.watch(needsReauthProvider);
  final recoveryTarget = ref.watch(authRecoveryTargetProvider);
  final isUiServer =
      probe == HostedProbeResult.hostedUiLogin ||
      authType == AuthType.uiLogin ||
      recoveryTarget == AuthType.uiLogin;
  if (!isUiServer) return false;
  return !hasCredentials ||
      signedOut ||
      needsReauth ||
      recoveryTarget == AuthType.uiLogin;
});

final authModeProbeHttpClientProvider = Provider<http.Client Function()>(
  (ref) => http.Client.new,
);

final hostedSessionReloadProvider = Provider<bool Function()>(
  (ref) => reloadHostedSessionOnce,
);

Future<void> applyHostedSignInMode(
  ProviderContainer container,
  HostedProbeResult probeResult,
) async {
  final isOpenOrBasic =
      probeResult == HostedProbeResult.hostedOpen ||
      probeResult == HostedProbeResult.hostedBasic;
  final isUiLogin = probeResult == HostedProbeResult.hostedUiLogin;
  if (!isOpenOrBasic && !isUiLogin) return;
  final credentials = await container.read(authCredentialsStoreProvider.future);
  final basic = await container.read(credentialsProvider.future);
  final prefs = container.read(sharedPreferencesProvider);
  final hasBasic =
      basic != null || prefs.containsKey(DBKeys.basicCredentials.name);
  final hasSimpleCookie = credentials.simpleLoginCookie != null;
  final signedOut = isOpenOrBasic && container.read(signedOutProvider);
  final authType = container.read(authTypeKeyProvider) ?? AuthType.none;
  final resetAuthMode = isOpenOrBasic
      ? authType != AuthType.none
      : authType == AuthType.basic || authType == AuthType.simpleLogin;
  if (!hasBasic && !hasSimpleCookie && !signedOut && !resetAuthMode) {
    return;
  }
  final store = container.read(authCredentialsStoreProvider.notifier);
  if (hasBasic) await store.clearBasicCredentials();
  if (hasSimpleCookie) await store.clearSimpleLoginCookie();
  if (signedOut) await container.read(signedOutProvider.notifier).set(false);
  if (resetAuthMode) {
    container.read(authTypeKeyProvider.notifier).update(AuthType.none);
    container.read(needsReauthProvider.notifier).set(false);
    container.read(authRecoveryTargetProvider.notifier).set(null);
  }
}

class AuthModeReconciler {
  AuthModeReconciler(this.ref);
  final Ref ref;
  bool _reading = false;

  Future<AuthType?> _probeFirstSignInMode() async {
    final base = Endpoints.baseApi(
      baseUrl: ref.read(serverUrlProvider) ?? DBKeys.serverUrl.initial,
      port: ref.read(serverPortProvider),
      addPort: ref.read(serverPortToggleProvider).ifNull(),
      appendApiToUrl: false,
    );
    http.Client? client;
    try {
      client = ref.read(authModeProbeHttpClientProvider)();
      final headers = ref.read(customHttpHeadersProvider).value;
      if (ref.read(isWebProvider)) {
        final probe = await webAuthProbe(
          base,
          client: client,
          extraHeaders: headers,
        );
        return probe.required ? probe.detected : null;
      }
      final probe = await probeServer(
        base,
        client: client,
        extraHeaders: headers,
      );
      if (probe.basicGated) return probe.detectedAuthType;
      if (probe.confirmed && probe.authMode == ProbeAuthMode.authRequired) {
        return probe.detectedAuthType;
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client?.close();
    }
  }

  Future<void> reconcile({bool authFailure = false}) async {
    if (!authFailure ||
        _reading ||
        ref.read(authRecoveryTargetProvider) != null ||
        // No session exists before setup finishes, so there is nothing to recover.
        ref.read(onboardingCompleteProvider) != true) {
      return;
    }
    final hosted = ref.read(hostedWebProvider);
    final hostedProbe = ref.read(hostedWebProbeResultProvider);
    if (hosted &&
        (hostedProbe == HostedProbeResult.hostedOpen ||
            hostedProbe == HostedProbeResult.hostedBasic) &&
        ref.read(hostedSessionReloadProvider)()) {
      return;
    }
    final store = ref.read(authCredentialsStoreProvider.notifier);
    if (store.identityChanging) return;
    _reading = true;
    final current = store.captureSession();
    final mode = ref.read(authTypeKeyProvider) ?? AuthType.none;
    var target = ref.read(authRecoveryTargetProvider) ?? mode;
    try {
      final savedNone =
          (ref.read(authTypeKeyProvider) ?? AuthType.none) == AuthType.none;
      if (savedNone || ref.read(signedOutProvider)) {
        if (hosted) {
          target = AuthType.uiLogin;
        } else {
          target =
              await _probeFirstSignInMode() ??
              (savedNone
                  ? (ref.read(isWebProvider) ? AuthType.uiLogin : AuthType.basic)
                  : mode);
          if (!current()) return;
        }
      }
      final access = ref.read(settledAccountAccessProvider);
      if (access.user != null &&
          access.allows(Enum$UserPermission.MANAGE_SETTINGS)) {
        final credentials = await ref.read(authCredentialsStoreProvider.future);
        final basic = await ref.read(credentialsProvider.future);
        if (!ref.mounted || !current()) return;
        final headers = switch (mode) {
          AuthType.none => <String, String>{},
          AuthType.basic => {'Authorization': ?basic},
          AuthType.simpleLogin =>
            credentials.simpleLoginCookieHeader ?? <String, String>{},
          AuthType.uiLogin =>
            credentials.uiAuthorizationHeader ?? <String, String>{},
        };
        final raw = ref.read(unauthenticatedGraphQlClientProvider);
        final client = GraphQLClient(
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
        final status = await client
            .query$ServerSignInStatus(
              Options$Query$ServerSignInStatus(
                fetchPolicy: FetchPolicy.noCache,
              ),
            )
            .getData((data) => data.settings);
        if (status != null) {
          target = switch (status.authMode) {
            Enum$AuthMode.NONE => AuthType.none,
            Enum$AuthMode.BASIC_AUTH => AuthType.basic,
            Enum$AuthMode.SIMPLE_LOGIN => AuthType.simpleLogin,
            Enum$AuthMode.UI_LOGIN => AuthType.uiLogin,
            Enum$AuthMode.$unknown => target,
          };
        }
      }
    } catch (_) {
      // Protected settings may be unreadable after an external mode change.
    } finally {
      _reading = false;
      if (ref.mounted && current()) {
        ref
            .read(authRecoveryTargetProvider.notifier)
            .set(ref.read(authRecoveryTargetProvider) ?? target);
        ref.read(needsReauthProvider.notifier).set(true);
      }
    }
  }
}

final authModeReconcilerProvider = Provider<AuthModeReconciler>((ref) {
  ref.watch(currentServerAddressProvider);
  return AuthModeReconciler(ref);
});
