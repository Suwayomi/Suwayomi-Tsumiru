// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:graphql/client.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:queue/queue.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/db_keys.dart';
import '../constants/endpoints.dart';
import '../constants/enum.dart';
import '../constants/timeout_constants.dart';
import '../features/auth/data/auth_coordinator.dart';
import '../features/auth/data/auth_credentials_store.dart';
import '../features/auth/data/auth_recovery_target.dart';
import '../features/auth/data/auth_session_status.dart';
import '../features/auth/data/auth_state.dart';
import '../features/auth/data/custom_headers_store.dart';
import '../features/auth/data/jwt_utils.dart';
import '../features/auth/data/suwayomi_auth_link.dart';
import '../features/local_server/data/local_server_controller.dart';
import '../features/offline/data/server_reachability.dart';
import '../features/settings/presentation/general/timeout_settings/timeout_settings_section.dart';
import '../features/settings/presentation/server/widget/client/server_port_tile/server_port_tile.dart';
import '../features/settings/presentation/server/widget/client/server_url_tile/server_url_tile.dart';
import '../features/settings/presentation/server/widget/credential_popup/credentials_popup.dart';
import '../utils/crash/diagnostics.dart';
import '../utils/extensions/custom_extensions.dart';
import '../utils/graphql/legacy_user_fields_link.dart';
import '../utils/logger/logger_link.dart';
import '../utils/mixin/shared_preferences_client_mixin.dart';
import '../utils/network/first_endpoint_selection.dart';
import '../utils/network/graphql_errors.dart';
import '../utils/network/releasable_websocket_link.dart';
import '../utils/network/socket_reconnect_policy.dart';
import '../utils/network/subscription_socket_pause.dart';
import '../utils/network/timeout_http_client.dart';

part 'global_providers.g.dart';

/// Longest wait for the startup endpoint selection: its own deadline
/// (kEndpointSelectionDeadline, connectivity check included) plus a switch.
const kFirstSelectionBudget = Duration(seconds: 2);

/// Replay only reads after handover: a mutation may already have reached the server.
bool _isGraphQlRead(http.BaseRequest request) {
  if (request is! http.Request) return false;
  try {
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    final document = body['query'] as String?;
    if (document == null) return false;
    return !RegExp(r'^\s*(mutation|subscription)\b').hasMatch(document);
  } catch (_) {
    return false;
  }
}

/// The GraphQL URL of the active address, read when a request is sent.
Uri _activeGraphQlEndpoint(
  Ref ref, {
  required int? port,
  required bool addPort,
}) => Uri.parse(
  Endpoints.baseApi(
    baseUrl: ref.read(serverUrlProvider) ?? DBKeys.serverUrl.initial,
    port: port,
    addPort: addPort,
    isGraphQl: true,
  ),
);

/// Resolves a request to the active address when it is sent, so a switch
/// between the LAN and external addresses only moves later requests.
Future<Uri?> _resolveActiveGraphQlEndpoint(
  Ref ref, {
  required int? port,
  required bool addPort,
}) async {
  if (!ref.mounted) return null;
  // Until the first selection settles the saved address may be a LAN one
  // this network cannot reach; waiting (1.5 s selection at most) beats a
  // request stuck on its 8 s connect timeout. The app announces the
  // selection before its resolver exists, so a token refresh due at launch
  // waits too; nothing else creates the resolver for a mere request.
  final firstSelection = ref.read(firstEndpointSelectionProvider).pending;
  if (firstSelection != null) {
    try {
      await firstSelection.timeout(kFirstSelectionBudget, onTimeout: () {});
    } catch (_) {}
  }
  return ref.mounted
      ? _activeGraphQlEndpoint(ref, port: port, addPort: addPort)
      : null;
}

final unauthenticatedGraphQlClientProvider = Provider<GraphQLClient>((ref) {
  final timeoutMs =
      ref.watch(serverRequestTimeoutProvider) ??
      DBKeys.serverRequestTimeout.initial as int;
  // Like the main client, a LAN/external switch does not rebuild this one:
  // rebuilding closed its HTTP client and cut requests in flight, such as a
  // sign-in or a session adoption. Only the configured addresses rebuild it.
  ref.watch(localServerActiveUrlProvider);
  ref.watch(serverExternalUrlProvider);
  ref.watch(serverLanUrlProvider);
  final port = ref.watch(serverPortProvider);
  final addPort = ref.watch(serverPortToggleProvider).ifNull();
  final client = TimeoutHttpClient(
    Duration(milliseconds: timeoutMs),
    resolveUrl: (_) =>
        _resolveActiveGraphQlEndpoint(ref, port: port, addPort: addPort),
  );
  ref.onDispose(client.close);
  return GraphQLClient(
    link: HttpLink(
      _activeGraphQlEndpoint(ref, port: port, addPort: addPort).toString(),
      httpClient: client,
      httpResponseDecoder: tsumiruHttpResponseDecoder,
      defaultHeaders: applyCustomHeaders(
        {},
        ref.watch(customHttpHeadersProvider).value,
      ),
    ),
    queryRequestTimeout: Duration(milliseconds: timeoutMs + 2000),
    cache: GraphQLCache(),
    defaultPolicies: DefaultPolicies(
      query: Policies(fetch: FetchPolicy.noCache),
    ),
  );
});

bool _localServerNotReady(Ref ref) =>
    ref.read(localServerEnabledProvider) &&
    !ref.read(localServerStateProvider).isRunning;

Link _sessionLink(bool Function() isCurrentSession) => Link.function((
  request, [
  forward,
]) async* {
  if (!isCurrentSession()) throw StateError('Authentication session changed');
  await for (final response in forward!(request)) {
    if (!isCurrentSession()) throw StateError('Authentication session changed');
    yield response;
  }
});

final _legacyUserFieldsDetectionProvider =
    Provider.autoDispose<LegacyUserFieldsDetection>((ref) {
      // The server, not the address it is reached through, decides its fields.
      ref.watch(localServerActiveUrlProvider);
      ref.watch(serverExternalUrlProvider);
      ref.watch(serverLanUrlProvider);
      ref.watch(serverPortProvider);
      ref.watch(serverPortToggleProvider);
      return LegacyUserFieldsDetection();
    });

@Riverpod(keepAlive: true)
GraphQLClient graphQlClient(Ref ref) {
  final isCurrentSession = watchAuthSession(ref);
  final authType = ref.watch(authTypeKeyProvider) ?? DBKeys.authType.initial;
  // Watch credentials to drop cached results on change; read their value per request.
  ref.watch(credentialsProvider);

  final timeoutMs =
      ref.watch(serverRequestTimeoutProvider) ??
      DBKeys.serverRequestTimeout.initial as int;
  final autoRetry = ref.watch(autoRefreshOnTimeoutProvider).ifNull();
  final retryDelayMs =
      ref.watch(autoRefreshRetryDelayProvider) ??
      DBKeys.autoRefreshRetryDelay.initial as int;

  // Client aborts leave server fetches running, so each retry gets the full timeout.
  final effectiveTimeoutMs = timeoutMs;
  final retryCount = autoRetry ? TimeoutConstants.autoRefreshMaxRetries : 0;

  final customHeaders = ref.watch(customHttpHeadersProvider).value ?? const {};

  // Switching between the LAN and external address of the same server must
  // not rebuild this client: every provider using it would refetch, and the
  // screens would fall back to loading. Requests read the active address when
  // they are sent instead; only a change of configured addresses rebuilds.
  ref.watch(localServerActiveUrlProvider);
  ref.watch(serverExternalUrlProvider);
  ref.watch(serverLanUrlProvider);
  final port = ref.watch(serverPortProvider);
  final addPort = ref.watch(serverPortToggleProvider).ifNull();
  Uri activeEndpoint() =>
      _activeGraphQlEndpoint(ref, port: port, addPort: addPort);

  Link link = HttpLink(
    activeEndpoint().toString(),
    followRedirects: true,
    httpResponseDecoder: tsumiruHttpResponseDecoder,
    defaultHeaders: applyCustomHeaders({
      'Content-Type': 'application/json; charset=utf-8',
    }, customHeaders),
    httpClient: TimeoutHttpClient(
      Duration(milliseconds: effectiveTimeoutMs),
      retries: retryCount,
      retryDelay: Duration(milliseconds: retryDelayMs),
      isCurrentSession: isCurrentSession,
      resolveUrl: (_) =>
          _resolveActiveGraphQlEndpoint(ref, port: port, addPort: addPort),
      retryHeaders: authType != AuthType.uiLogin
          ? null
          : (headers) async {
              const key = 'authorization';
              final carriesToken = headers.entries.any(
                (e) =>
                    e.key.toLowerCase() == key && e.value.startsWith('Bearer '),
              );
              if (!carriesToken) return headers;
              final token = await ref
                  .read(authCoordinatorProvider.notifier)
                  .usableUiAccessToken(
                    gqlClient: () =>
                        ref.read(unauthenticatedGraphQlClientProvider),
                    trigger: 'request-retry',
                  );
              return {
                for (final e in headers.entries)
                  if (e.key.toLowerCase() != key) e.key: e.value,
                if (token != null) 'Authorization': 'Bearer $token',
              };
            },
      onConnectionFailure: (request) async {
        if (!_isGraphQlRead(request)) return null;
        try {
          await ref.read(serverEndpointResolverProvider.notifier).refresh();
        } catch (_) {
          // The request must fail with its own connection error, which drives
          // the offline fallback and the unreachable banner, not the probe's.
          return null;
        }
        return activeEndpoint();
      },
    ),
  );

  // TimeoutHttpClient owns retries; do not add RetryLink retries.

  // Await credentials per request because secure storage resolves asynchronously.
  if (authType == AuthType.basic) {
    final AuthLink authLink = AuthLink(
      getToken: () async {
        if (_localServerNotReady(ref)) return null;
        final stored = await ref.read(credentialsProvider.future);
        return stored.isNotBlank ? stored : null;
      },
    );
    link = authLink.concat(link);
  }

  if (authType == AuthType.simpleLogin || authType == AuthType.uiLogin) {
    final suwayomiAuthLink = SuwayomiAuthLink(
      isCurrentSession: isCurrentSession,
      authType: () => authType,
      getHeaders: () async {
        if (_localServerNotReady(ref)) return null;
        final Map<String, String>? base;
        if (authType == AuthType.uiLogin) {
          final token = await ref
              .read(authCoordinatorProvider.notifier)
              .usableUiAccessToken(
                gqlClient: () => ref.read(unauthenticatedGraphQlClientProvider),
                trigger: 'request-ahead',
              );
          base = token == null ? null : {'Authorization': 'Bearer $token'};
        } else {
          // Await settings even if a request precedes the eager preload.
          final snapshot = await ref.read(authCredentialsStoreProvider.future);
          base = snapshot.simpleLoginCookieHeader;
        }
        final custom = ref.read(customHttpHeadersProvider).value ?? const {};
        if (base == null) {
          return custom.isEmpty ? null : Map<String, String>.from(custom);
        }
        return applyCustomHeaders(Map<String, String>.from(base), custom);
      },
      refreshAccessToken: (sentCookie) async {
        if (_localServerNotReady(ref)) {
          return RefreshOutcome.transientFailure(
            StateError('Local server is not running'),
          );
        }
        if (authType == AuthType.simpleLogin) {
          return ref
              .read(authCoordinatorProvider.notifier)
              .renewSimpleSession(failedCookie: sentCookie);
        }
        // Refresh through an unauthenticated client to avoid recursive auth; the coordinator deduplicates.
        final rawClient = GraphQLClient(
          link: HttpLink(
            Endpoints.baseApi(
              baseUrl: ref.read(serverUrlProvider) ?? DBKeys.serverUrl.initial,
              port: ref.read(serverPortProvider),
              addPort: ref.read(serverPortToggleProvider).ifNull(),
              isGraphQl: true,
            ),
            httpResponseDecoder: tsumiruHttpResponseDecoder,
            defaultHeaders: applyCustomHeaders(
              const {},
              ref.read(customHttpHeadersProvider).value,
            ),
          ),
          queryRequestTimeout: Duration(milliseconds: timeoutMs + 2000),
          cache: GraphQLCache(),
        );
        return await ref
            .read(authCoordinatorProvider.notifier)
            .refreshUiAccessToken(gqlClient: rawClient, trigger: 'auth-link');
      },
      onNeedsReauth: () {
        if (_localServerNotReady(ref)) return;
        if (ref.read(hasStoredCredentialsProvider)) {
          ref.read(needsReauthProvider.notifier).set(true);
        }
      },
    );
    link = suwayomiAuthLink.concat(link);
  }

  // Defer reachability updates because responses may arrive during provider builds.
  final reachabilityLink = Link.function((request, [forward]) {
    return forward!(request)
        .map((response) {
          if (response.errors?.any(
                (e) => isAuthenticationRequired(
                  OperationException(graphqlErrors: [e]),
                ),
              ) ==
              true) {
            Future(() {
              if (ref.mounted && isCurrentSession() && !_localServerNotReady(ref)) {
                ref
                    .read(authModeReconcilerProvider)
                    .reconcile(authFailure: true);
              }
            });
          }
          if (response.errors == null || response.errors!.isEmpty) {
            Future(() {
              try {
                ref
                    .read(serverUnreachableProvider.notifier)
                    .set(
                      false,
                      reason: 'op=${request.operation.operationName}',
                    );
              } catch (_) {}
            });
          }
          return response;
        })
        .handleError((Object error) {
          if (isAuthenticationRequired(error) || isBasicGatedNotFound(error)) {
            Future(() {
              if (ref.mounted && isCurrentSession()) {
                ref
                    .read(authModeReconcilerProvider)
                    .reconcile(authFailure: true);
              }
            });
          }
          if (isConnectionError(error)) {
            Future(() {
              try {
                ref
                    .read(serverUnreachableProvider.notifier)
                    .set(
                      true,
                      reason:
                          'op=${request.operation.operationName} '
                          'error=${error.runtimeType}: $error',
                    );
              } catch (_) {}
            });
          }
          throw error;
        });
  });
  link = reachabilityLink.concat(link);

  final loggerLink = LoggerLink().concat(
    LegacyUserFieldsLink(
      detection: ref.watch(_legacyUserFieldsDetectionProvider),
    ),
  );
  return GraphQLClient(
    link: _sessionLink(isCurrentSession).concat(loggerLink).concat(link),
    defaultPolicies: DefaultPolicies(
      query: Policies(fetch: FetchPolicy.noCache),
    ),
    // Cover the HTTP retry window plus 2s so GraphQL's own timeout cannot preempt it.
    queryRequestTimeout: Duration(
      milliseconds:
          timeoutMs * (retryCount + 1) + retryDelayMs * retryCount + 2000,
    ),
    // noCache makes a persisted store write-only; keep it in memory.
    cache: GraphQLCache(store: InMemoryStore()),
  );
}

/// The server binds socket identity at connect; refresh first and omit expired tokens on failure.
Future<Map<String, dynamic>> uiLoginSocketPayload({
  required bool Function() isCurrentSession,
  required Future<void> Function() refreshIfDue,
  required Future<String?> Function() readToken,
}) async {
  if (!isCurrentSession()) {
    _wsAuthLog('connect-init aborted=session-changed-before');
    throw StateError('Authentication session changed');
  }
  try {
    await refreshIfDue();
  } catch (e) {
    _wsAuthLog(
      'connect-refresh threw cause=${e.runtimeType}: '
      '${e.toString().split('\n').first}',
    );
  }
  final token = await readToken();
  if (!isCurrentSession()) {
    _wsAuthLog('connect-init aborted=session-changed-after');
    throw StateError('Authentication session changed');
  }
  final live = socketTokenIsLive(token);
  _wsAuthLog(
    'connect-init ${describeSocketToken(token)}'
    '${live || token == null || token.isEmpty ? '' : ' withheld=expired'}',
  );
  return live
      ? <String, dynamic>{'Authorization': token!}
      : <String, dynamic>{};
}

/// Log token expiry, never the token itself.
@visibleForTesting
String describeSocketToken(String? token, {DateTime? now}) {
  if (token == null || token.isEmpty) return 'token=none';
  final exp = decodeJwtExp(token);
  if (exp == null) return 'exp=unknown';
  return 'expIn=${exp.difference(now ?? DateTime.now().toUtc()).inSeconds}s';
}

/// Tokens without a readable expiry count as live.
@visibleForTesting
bool socketTokenIsLive(String? token, {DateTime? now}) {
  if (token == null || token.isEmpty) return false;
  final exp = decodeJwtExp(token);
  return exp == null || exp.isAfter(now ?? DateTime.now().toUtc());
}

enum SocketOpenAction { keep, reconnect, awaitLiveToken }

/// Time for connection_init to reach the server once the socket is open.
const _socketInitMargin = Duration(seconds: 5);

/// What an opened ui_login socket needs. The server checks the token of
/// connection_init when it arrives: one that expired while the attempt
/// waited binds the socket as a visitor. A live token in hand reconnects at
/// once; without one, the socket waits for the next refresh.
@visibleForTesting
SocketOpenAction socketOpenAction({
  required String? sentToken,
  required String? currentToken,
  DateTime? now,
}) {
  final arrival = (now ?? DateTime.now().toUtc()).add(_socketInitMargin);
  if (sentToken == null ||
      sentToken.isEmpty ||
      socketTokenIsLive(sentToken, now: arrival)) {
    return SocketOpenAction.keep;
  }
  return socketTokenIsLive(currentToken, now: arrival)
      ? SocketOpenAction.reconnect
      : SocketOpenAction.awaitLiveToken;
}

void _wsAuthLog(String event) =>
    recordDiagnostic('[${DateTime.now().toIso8601String()}] ws-auth: $event\n');

/// Pauses or resumes the subscription socket while keeping its client and
/// subscriptions, across client rebuilds; see `SubscriptionSocketIdle`.
final subscriptionSocketPauseProvider = Provider<SubscriptionSocketPause>((
  ref,
) {
  final pause = SubscriptionSocketPause(
    onHeld: () => recordDiagnostic(
      '[${DateTime.now().toIso8601String()}] ws: held reason=paused\n',
    ),
  );
  ref.onDispose(pause.dispose);
  return pause;
});

@Riverpod(keepAlive: true)
GraphQLClient graphQlSubscriptionClient(Ref ref) {
  final isCurrentSession = watchAuthSession(ref);
  final authType = ref.watch(authTypeKeyProvider) ?? DBKeys.authType.initial;
  final credentials = ref.watch(credentialsProvider).value;
  // Watch only the handshake cookie; per-connect tokens must not rebuild live subscriptions.
  final socketCookie = ref.watch(
    authCredentialsStoreProvider.select((s) => s.value?.simpleLoginCookie),
  );
  final wsUrl = Endpoints.baseApi(
    baseUrl: ref.watch(serverUrlProvider) ?? DBKeys.serverUrl.initial,
    port: ref.watch(serverPortProvider),
    addPort: ref.watch(serverPortToggleProvider).ifNull(),
    isGraphQl: true,
    isWebsocket: true,
  );

  // Socket auth: ui_login uses connection_init {Authorization: <bare token>}; basic/simple use upgrade headers.
  dynamic initialPayload;
  Map<String, String>? handshakeHeaders;
  var boundAsVisitor = false;
  // The refused subscriptions have ended: only a rebuilt client sends them
  // again, even if this one reconnects meanwhile.
  var refused = false;
  // The token in the pending attempt's connection_init.
  String? sentToken;
  void Function() onSocketOpened = () {};
  void Function() onSubscriptionUnauthorized = () {};
  if (authType == AuthType.uiLogin) {
    // Async settings can dispose this socket during refresh; check ref.mounted before accessing ref.
    initialPayload = () => uiLoginSocketPayload(
      isCurrentSession: isCurrentSession,
      refreshIfDue: () async {
        if (!ref.mounted) {
          _wsAuthLog('connect-refresh skipped=provider-disposed');
          return;
        }
        // Socket connects are not awaited by handover, so refresh may safely wait outside its zone.
        final coordinator = ref.read(authCoordinatorProvider.notifier);
        final gql = ref.read(unauthenticatedGraphQlClientProvider);
        final outcome = await ref
            .read(authCredentialsStoreProvider.notifier)
            .outsideIdentityChange(
              () => coordinator.refreshUiAccessTokenIfDue(
                gqlClient: gql,
                trigger: 'socket-connect',
              ),
            );
        _wsAuthLog(
          'connect-refresh outcome=${switch (outcome) {
            null => 'not-due',
            RefreshSuccess() => 'success',
            RefreshAuthFailure() => 'auth-failure',
            RefreshTransientFailure(:final error) => 'transient cause=${describeDiagnosticError(error)}',
          }}',
        );
      },
      readToken: () async {
        if (!ref.mounted || _localServerNotReady(ref)) {
          _wsAuthLog('connect-token skipped=provider-disposed');
          return null;
        }
        final token = (await ref.read(
          authCredentialsStoreProvider.future,
        )).uiAccessToken;
        boundAsVisitor = refused || !socketTokenIsLive(token);
        sentToken = token;
        return token;
      },
    );
    String? currentToken() =>
        ref.read(authCredentialsStoreProvider).value?.uiAccessToken;
    // The payload is built before the socket connects, and an attempt can
    // hang for minutes, e.g. while Android holds a backgrounded app off the
    // network. The server checks the token when connection_init arrives, so
    // one that expired meanwhile binds the socket as a visitor and every
    // subscription on it fails with Unauthorized.
    onSocketOpened = () {
      // A socket of a client already replaced, e.g. by an endpoint switch,
      // can still open: it no longer has a token to compare.
      if (!ref.mounted || boundAsVisitor) return;
      switch (socketOpenAction(
        sentToken: sentToken,
        currentToken: currentToken(),
      )) {
        case SocketOpenAction.keep:
          return;
        case SocketOpenAction.awaitLiveToken:
          // The visitor-bind listener reconnects once a live token arrives.
          boundAsVisitor = true;
          _wsAuthLog('bound-as-visitor reason=expired-before-open');
        case SocketOpenAction.reconnect:
          boundAsVisitor = true;
          _wsAuthLog('reconnect reason=expired-before-open');
          Future(() {
            if (ref.mounted) ref.invalidateSelf();
          });
      }
    };
    // The server bound the socket as a visitor although its token looked live
    // here, e.g. with clocks apart. The refused token is never sent again: a
    // newer one reconnects at once, otherwise the visitor-bind listener does
    // when the next refresh brings one.
    onSubscriptionUnauthorized = () {
      // Every subscription on the socket is refused; the first one decides.
      if (!ref.mounted || refused) return;
      refused = boundAsVisitor = true;
      final token = currentToken();
      if (token == sentToken || !socketTokenIsLive(token)) {
        _wsAuthLog('bound-as-visitor reason=subscription-unauthorized');
        return;
      }
      _wsAuthLog('reconnect reason=subscription-unauthorized');
      Future(() {
        if (ref.mounted) ref.invalidateSelf();
      });
    };
    // A visitor-bound socket needs reconnection when a live token arrives; other refreshes need none.
    ref.listen(
      authCredentialsStoreProvider.select((s) => s.value?.uiAccessToken),
      (_, token) {
        if (!boundAsVisitor || !socketTokenIsLive(token)) return;
        boundAsVisitor = false;
        _wsAuthLog('reconnect reason=visitor-bind');
        ref.invalidateSelf();
      },
    );
  } else if (authType == AuthType.simpleLogin && !_localServerNotReady(ref)) {
    final cookie = socketCookie;
    handshakeHeaders = (cookie == null || cookie.isEmpty)
        ? null
        : {'Cookie': cookie};
  } else if (authType == AuthType.basic &&
      credentials.isNotBlank &&
      !_localServerNotReady(ref)) {
    handshakeHeaders = {'Authorization': credentials!};
  }
  // Reverse-proxy access headers must also authorize the WebSocket upgrade.
  final customWsHeaders =
      ref.watch(customHttpHeadersProvider).value ?? const {};
  if (customWsHeaders.isNotEmpty) {
    handshakeHeaders = applyCustomHeaders(
      Map<String, String>.from(handshakeHeaders ?? const {}),
      customWsHeaders,
    );
  }

  final reconnects = SocketReconnectPolicy();
  final payloadForConnect = initialPayload;
  final socketPause = ref.read(subscriptionSocketPauseProvider);
  late final ReleasableWebSocketLink wsLink;
  wsLink = ReleasableWebSocketLink(
    wsUrl,
    subProtocol: GraphQLProtocol.graphqlTransportWs,
    onRefused: (_) => _wsAuthLog('request-refused reason=client-released'),
    config: OpenAwareSocketClientConfig(
      // An attempt that hangs and then fails never opened its socket, so
      // it backs off instead of counting as a connection that lasted.
      onOpened: () {
        reconnects.opened();
        Future(() {
          if (ref.mounted && isCurrentSession()) {
            ref
                .read(serverUnreachableProvider.notifier)
                .set(false, reason: 'socket-opened');
          }
        });
        onSocketOpened();
      },
      // Pauses and resumes the socket without rebuilding this client.
      toggleConnection: socketPause.toggles,
      // Built for every connection attempt, whatever the auth mode; a null
      // payload stays null, so connection_init is unchanged.
      initialPayload: () async {
        // A paused socket does not reconnect, even from a pending retry.
        await socketPause.whenResumed();
        // Set by now: the first attempt starts inside the client's
        // constructor.
        final socket = wsLink.getSocketClient;
        if (socket != null) socketPause.track(socket, socket.connectionState);
        final payload = payloadForConnect is Function
            ? await payloadForConnect()
            : payloadForConnect;
        reconnects.attempted();
        return payload;
      },
      headers: handshakeHeaders,
      // graphql-transport-ws pings after this much silence; it must stay
      // below the server's idle timeout or the server closes idle sockets.
      inactivityTimeout: kSocketKeepAlive,
      onConnectionLost: (code, reason) async {
        // After a network drop the server can still hold the old session,
        // whose subscription ids this client would resend; it then refuses
        // them with 4409 until that session times out. A rebuilt client
        // subscribes with fresh ids.
        if (code == 4409) {
          _wsAuthLog('reconnect reason=duplicate-subscription');
          Future(() {
            if (ref.mounted) ref.invalidateSelf();
          });
        }
        return reconnects.nextDelay();
      },
    ),
  );
  // Close replaced sockets to avoid leaking connections; a subscription
  // reaching the released link afterwards must not reopen one.
  ref.onDispose(() {
    socketPause.detach();
    unawaited(wsLink.release().catchError((_) {}));
  });
  // A socket backing off without a network reconnects as soon as one is
  // back, instead of waiting out up to two minutes.
  try {
    final networkBack = Connectivity().onConnectivityChanged.listen(
      (result) {
        if (!reconnects.waitingOutBackoff ||
            !result.any((r) => r != ConnectivityResult.none)) {
          return;
        }
        _wsAuthLog('reconnect reason=network-back');
        Future(() {
          if (ref.mounted) ref.invalidateSelf();
        });
      },
      // Connectivity plugins or D-Bus may be unavailable.
      onError: (_) {},
      cancelOnError: false,
    );
    ref.onDispose(networkBack.cancel);
  } catch (_) {}

  final loggerLink = LoggerLink().concat(
    LegacyUserFieldsLink(
      detection: ref.watch(_legacyUserFieldsDetectionProvider),
      // Stable servers reject introspection queries over the socket.
      probe: (request) => ref.read(graphQlClientProvider).link.request(request),
    ),
  );
  final socketAuthLink = Link.function(
    (request, [forward]) => forward!(request).handleError((Object error) {
      if (isSubscriptionUnauthorized(error)) onSubscriptionUnauthorized();
      throw error;
    }),
  );
  final timeoutMs =
      ref.watch(serverRequestTimeoutProvider) ??
      DBKeys.serverRequestTimeout.initial as int;
  return GraphQLClient(
    link: _sessionLink(
      isCurrentSession,
    ).concat(loggerLink).concat(socketAuthLink).concat(wsLink),
    defaultPolicies: DefaultPolicies(
      query: Policies(fetch: FetchPolicy.noCache),
    ),
    // Cover the same retry window as the HTTP query client.
    queryRequestTimeout: Duration(milliseconds: timeoutMs + 2000),
    cache: GraphQLCache(store: InMemoryStore()),
  );
}

@riverpod
class AuthTypeKey extends _$AuthTypeKey
    with SharedPreferenceEnumClientMixin<AuthType> {
  @override
  AuthType? build() {
    final local = ref.watch(localServerEnabledProvider);
    return initialize(
      local ? DBKeys.localServerAuthType : DBKeys.authType,
      enumList: AuthType.values,
    );
  }
}

@riverpod
class L10n extends _$L10n with SharedPreferenceClientMixin<Locale> {
  Map<String, String> toJson(Locale locale) => {
    if (locale.countryCode.isNotBlank) "countryCode": locale.countryCode!,
    if (locale.languageCode.isNotBlank) "languageCode": locale.languageCode,
    if (locale.scriptCode.isNotBlank) "scriptCode": locale.scriptCode!,
  };
  Locale? fromJson(dynamic json) =>
      json is! Map<String, dynamic> || (json["languageCode"] == null)
      ? null
      : Locale.fromSubtags(
          languageCode: json["languageCode"]!.toString(),
          scriptCode: json["scriptCode"]?.toString(),
          countryCode: json["countryCode"]?.toString(),
        );
  @override
  Locale? build() =>
      initialize(DBKeys.l10n, fromJson: fromJson, toJson: toJson);
}

@riverpod
SharedPreferences sharedPreferences(Ref ref) => throw UnimplementedError();

@riverpod
Queue rateLimitQueue(Ref ref, [String? query]) {
  final queue = Queue(parallel: 3, delay: const Duration(milliseconds: 500));
  ref.onDispose(() {
    queue.cancel();
  });
  return queue;
}
