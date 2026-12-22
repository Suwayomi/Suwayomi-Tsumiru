// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

/// LAN/external endpoint selection, shared by the foreground resolver and the
/// provider-free background isolates: keep it free of Riverpod and app state.
library;

import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../constants/endpoints.dart';
import 'custom_headers.dart';

/// aboutServer is auth-exempt and confirms Suwayomi even when auth is configured.
const String kAboutProbeQuery = 'query { aboutServer { name version } }';

/// [kAboutProbeQuery] with the server's instance id (see
/// server_instance_pin.dart). A server without the field rejects the whole
/// query, so [probeServer] then asks [kAboutProbeQuery].
const String kAboutIdentityProbeQuery =
    'query { aboutServer { name version instanceId } }';

/// Longest the endpoint selection waits, connectivity check included; past it
/// the external address is used and a LAN probe still running may move the
/// session to the LAN once it answers.
const kEndpointSelectionDeadline = Duration(milliseconds: 1500);

/// How long a confirmed external address waits for the LAN, which is preferred
/// when both answer: a LAN answer typically lands within a few tens of ms.
const kLanGrace = Duration(milliseconds: 400);

/// Longest a single address probe runs, request and body together.
const kEndpointProbeTimeout = Duration(seconds: 2);

/// Part of [kEndpointSelectionDeadline] the connectivity check may take
/// before its state is treated as unknown, which keeps the LAN in the race.
const _connectivityCheckBudget = Duration(milliseconds: 300);

/// The `aboutServer` object of a decoded GraphQL body; null when it is not a
/// Suwayomi answer.
Map<String, dynamic>? readAboutServer(Map<String, dynamic> body) {
  final data = body['data'];
  if (data is! Map<String, dynamic>) return null;
  final about = data['aboutServer'];
  return about is Map<String, dynamic> ? about : null;
}

/// Trims the value and drops one trailing slash; null when blank.
String? normaliseServerUrl(String? value) {
  final trimmed = value?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  return trimmed.endsWith('/')
      ? trimmed.substring(0, trimmed.length - 1)
      : trimmed;
}

/// Outcome of [raceServerUrl].
@immutable
class EndpointRace {
  const EndpointRace({
    required this.selected,
    this.lanReachable,
    this.pendingLan,
    this.lanOtherServer = false,
  });

  final String selected;

  /// The LAN probe's answer when it had one at selection time; null when
  /// there is no LAN address or it had not answered yet.
  final bool? lanReachable;

  /// Set when the external address was selected before the LAN probe
  /// answered: completes with that late answer.
  final Future<bool>? pendingLan;

  /// Set when the LAN address answered as another Suwayomi server than the
  /// pinned one, which [lanReachable] reports as unreachable.
  final bool lanOtherServer;

  /// The `lan=` value of the endpoint diagnostics.
  String get lanDiagnostic => pendingLan != null
      ? 'pending'
      : lanOtherServer
      ? 'other-server'
      : switch (lanReachable) {
          null => 'none',
          true => 'reachable',
          false => 'unreachable',
        };
}

/// Probes both addresses at once, preferring the LAN one: it wins as soon as
/// it confirms, while the external one wins only once it confirms and the LAN
/// has not answered within [lanGrace], once the LAN probe fails, or once
/// [deadline] passes. The external address stays the fallback even when its
/// own probe fails (an SSO proxy, for instance); its probe only lets the
/// selection end before [deadline].
Future<EndpointRace> raceServerUrl({
  required String externalUrl,
  required String? lanUrl,
  required Future<bool> Function(String url) probeLan,
  required Future<bool> Function(String url) probeExternal,
  Duration lanGrace = kLanGrace,
  Duration deadline = kEndpointSelectionDeadline,
}) {
  final lan = normaliseServerUrl(lanUrl);
  if (lan == null) return Future.value(EndpointRace(selected: externalUrl));

  final result = Completer<EndpointRace>();
  Timer? graceTimer;
  Timer? deadlineTimer;
  void settle(EndpointRace race) {
    if (result.isCompleted) return;
    graceTimer?.cancel();
    deadlineTimer?.cancel();
    result.complete(race);
  }

  final lanProbe = _probeOrFalse(() => probeLan(lan));
  unawaited(
    lanProbe.then(
      (confirmed) => settle(
        EndpointRace(
          selected: confirmed ? lan : externalUrl,
          lanReachable: confirmed,
        ),
      ),
    ),
  );
  void selectExternalWhileLanPending() =>
      settle(EndpointRace(selected: externalUrl, pendingLan: lanProbe));
  unawaited(
    _probeOrFalse(() => probeExternal(externalUrl)).then((confirmed) {
      if (confirmed && !result.isCompleted) {
        graceTimer = Timer(lanGrace, selectExternalWhileLanPending);
      }
    }),
  );
  deadlineTimer = Timer(deadline, selectExternalWhileLanPending);
  return result.future;
}

Future<bool> _probeOrFalse(Future<bool> Function() probe) async {
  try {
    return await probe();
  } catch (_) {
    return false;
  }
}

/// Selects the address for this network. On a phone whose networks are all
/// cellular, the LAN cannot answer, so the external address is used without
/// probing; otherwise (Wi-Fi, Ethernet, a VPN, an unknown state, or any
/// non-phone platform) both addresses race in [raceServerUrl].
///
/// With [expectedInstanceId], the server's pinned instance id, the LAN address
/// must answer that same id (see server_instance_pin.dart).
///
/// [probe] replaces both address probes and [networks] the connectivity
/// check, for tests.
Future<EndpointRace> selectServerEndpoint({
  required String externalUrl,
  required String? lanUrl,
  Map<String, String>? customHeaders,
  String? expectedInstanceId,
  Future<bool> Function(String url)? probe,
  Future<List<ConnectivityResult>> Function()? networks,
  // Replaces the LAN probe alone, for tests.
  Future<ServerProbe> Function(String url)? probeLanServer,
}) async {
  if (normaliseServerUrl(lanUrl) == null) {
    return EndpointRace(selected: externalUrl);
  }
  final elapsed = Stopwatch()..start();
  if (_connectivityIsReliable &&
      !lanMayBeReachable(
        await (networks ?? () => _currentNetworks(_connectivityCheckBudget))(),
      )) {
    return EndpointRace(selected: externalUrl, lanReachable: false);
  }
  // Closing this client aborts the external probe once the race is decided.
  final externalClient = probe == null ? http.Client() : null;
  var lanOtherServer = false;
  Future<bool> probeLan(String url) async {
    final answer =
        await (probeLanServer ??
            (url) => probeServer(url, customHeaders: customHeaders))(url);
    final matches = answer.matches(expectedInstanceId);
    lanOtherServer = answer.confirmed && !matches;
    return matches;
  }

  try {
    final race = await raceServerUrl(
      externalUrl: externalUrl,
      lanUrl: lanUrl,
      probeLan: probe ?? probeLan,
      probeExternal:
          probe ??
          (url) => serverUrlIsReachable(
            url,
            client: externalClient,
            customHeaders: customHeaders,
          ),
      deadline: kEndpointSelectionDeadline - elapsed.elapsed,
    );
    return lanOtherServer && race.lanReachable == false
        ? EndpointRace(
            selected: race.selected,
            lanReachable: false,
            lanOtherServer: true,
          )
        : race;
  } finally {
    externalClient?.close();
  }
}

/// What an address answered to the aboutServer probe.
@immutable
class ServerProbe {
  const ServerProbe({required this.confirmed, this.instanceId});

  static const failed = ServerProbe(confirmed: false);

  /// The address answered as Suwayomi, or with a Basic challenge.
  final bool confirmed;

  /// The server's instance id; null on a server without the field or behind
  /// Basic auth.
  final String? instanceId;

  /// Whether this answer can be the server pinned as [expected]: any Suwayomi
  /// while nothing is pinned, otherwise only one answering the same id. A
  /// server that answers no id cannot be the pinned one, which answered it.
  bool matches(String? expected) =>
      confirmed && (expected == null || instanceId == expected);
}

/// Probes [url] with [kAboutIdentityProbeQuery], falling back to
/// [kAboutProbeQuery] on a server that does not know `instanceId`.
/// [timeout] bounds the whole probe, fallback included.
Future<ServerProbe> probeServer(
  String url, {
  http.Client? client,
  Map<String, String>? customHeaders,
  Duration timeout = kEndpointProbeTimeout,
}) async {
  final httpClient = client ?? http.Client();
  Future<http.Response> ask(String query) async {
    // aboutServer is auth-exempt, so an expired shared session still proves the server.
    final request =
        http.Request(
            'POST',
            Uri.parse(Endpoints.baseApi(baseUrl: url, isGraphQl: true)),
          )
          ..followRedirects = false
          ..headers.addAll(
            applyCustomHeaders({
              'Content-Type': 'application/json',
            }, customHeaders),
          )
          ..body = jsonEncode({'query': query});
    return http.Response.fromStream(await httpClient.send(request));
  }

  ServerProbe read(http.Response response) {
    final confirmed = lanProbeConfirmsServer(
      statusCode: response.statusCode,
      wwwAuthenticate: response.headers['www-authenticate'],
      body: response.body,
    );
    if (!confirmed) return ServerProbe.failed;
    final about = _decodeAbout(response.body);
    final id = about?['instanceId'];
    return ServerProbe(
      confirmed: true,
      instanceId: id is String && id.isNotEmpty ? id : null,
    );
  }

  try {
    return await () async {
      final answer = await ask(kAboutIdentityProbeQuery);
      if (!_rejectsInstanceId(answer.body)) return read(answer);
      return read(await ask(kAboutProbeQuery));
    }().timeout(timeout);
  } catch (_) {
    return ServerProbe.failed;
  } finally {
    if (client == null) {
      httpClient.close();
    }
  }
}

Map<String, dynamic>? _decodeAbout(String body) {
  try {
    final decoded = jsonDecode(body);
    return decoded is Map<String, dynamic> ? readAboutServer(decoded) : null;
  } catch (_) {
    return null;
  }
}

/// A GraphQL answer without aboutServer whose errors name `instanceId`: a
/// server older than the field.
bool _rejectsInstanceId(String body) {
  try {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic> || readAboutServer(decoded) != null) {
      return false;
    }
    final errors = decoded['errors'];
    return errors is List &&
        errors.any(
          (error) =>
              error is Map && '${error['message']}'.contains('instanceId'),
        );
  } catch (_) {
    return false;
  }
}

/// True only when [url] answers as a Suwayomi server: another device holding
/// the same private address on a foreign network must not be selected.
/// [timeout] bounds the whole probe, request and body together.
Future<bool> serverUrlIsReachable(
  String url, {
  http.Client? client,
  Map<String, String>? customHeaders,
  Duration timeout = kEndpointProbeTimeout,
}) async {
  final httpClient = client ?? http.Client();
  try {
    // aboutServer is auth-exempt, so an expired shared session still proves the server.
    final request =
        http.Request(
            'POST',
            Uri.parse(Endpoints.baseApi(baseUrl: url, isGraphQl: true)),
          )
          ..followRedirects = false
          ..headers.addAll(
            applyCustomHeaders({
              'Content-Type': 'application/json',
            }, customHeaders),
          )
          ..body = jsonEncode({'query': kAboutProbeQuery});
    return await () async {
      final response = await httpClient.send(request);
      final body = await response.stream.bytesToString();
      return lanProbeConfirmsServer(
        statusCode: response.statusCode,
        wwwAuthenticate: response.headers['www-authenticate'],
        body: body,
      );
    }().timeout(timeout);
  } catch (_) {
    return false;
  } finally {
    if (client == null) {
      httpClient.close();
    }
  }
}

/// A Basic challenge also counts: Basic auth hides the identity of the whole server.
@visibleForTesting
bool lanProbeConfirmsServer({
  required int statusCode,
  required String? wwwAuthenticate,
  required String body,
}) {
  if ((statusCode == 401 || statusCode == 404) &&
      (wwwAuthenticate?.toLowerCase().startsWith('basic') ?? false)) {
    return true;
  }
  try {
    final decoded = jsonDecode(body);
    return decoded is Map<String, dynamic> && readAboutServer(decoded) != null;
  } catch (_) {
    return false;
  }
}

/// False only when every network is cellular (or there is none): a private
/// LAN address cannot answer then, and probing it waits out the timeout.
/// A VPN, such as Tailscale, or any other local transport keeps the probe;
/// an unknown state probes too.
@visibleForTesting
bool lanMayBeReachable(List<ConnectivityResult> networks) =>
    networks.isEmpty ||
    networks.any(
      (network) =>
          network != ConnectivityResult.mobile &&
          network != ConnectivityResult.none,
    );

Future<List<ConnectivityResult>> _currentNetworks(Duration timeout) async {
  try {
    return await Connectivity().checkConnectivity().timeout(timeout);
  } catch (_) {
    // Missing plugins, D-Bus or a slow answer leave the state unknown, which keeps the probe.
    return const [];
  }
}

/// Only phones report cellular reliably; the Linux portal reports metered Wi-Fi as mobile.
bool get _connectivityIsReliable =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);
