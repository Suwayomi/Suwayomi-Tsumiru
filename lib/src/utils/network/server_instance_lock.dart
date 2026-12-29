// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

/// Holds every request to the configured server until its address has
/// answered the recorded instance id (see server_instance_pin.dart).
///
/// Provider-free: the foreground and the background isolates each have one,
/// applied to all their HTTP and WebSocket traffic by
/// server_instance_overrides_io.dart. The web app has none: the browser owns
/// its connections.
library;

import 'dart:async';
import 'dart:io' show IOException;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../constants/db_keys.dart';
import '../../constants/endpoints.dart';
import '../crash/diagnostics.dart';
import 'endpoint_selection.dart';
import 'server_instance_pin.dart';

/// How long an address stays verified. A network change ends it sooner; this
/// covers changes nothing reported, such as while the phone slept.
const kInstanceVerifiedFor = Duration(minutes: 5);

/// How long a refusal, or an answer that settled nothing, is kept before the
/// address is asked again.
const kInstanceRecheckAfter = Duration(seconds: 30);

/// Longest an address may take to answer the check, connection included. Over
/// plain HTTP, where nothing is sent without an answer, the request timeout set
/// by the user applies instead.
const kInstanceCheckTimeout = Duration(seconds: 10);

/// How long an address over plain HTTP that did not prove itself is kept
/// refused, once it answered or timed out: only long enough for the requests
/// that waited, since it may be the user's own server restarting.
const kInstanceUnprovenRecheckAfter = Duration(seconds: 1);

/// What is left of a check once the network changes. Not zero: Android
/// reports the current network at launch, just as the first check runs.
const _checkAgeAfterNetworkChange = Duration(seconds: 3);

enum ServerInstanceVerdict {
  /// The recorded instance answered.
  same,

  /// Another Suwayomi answered, or the same one stripped of its id.
  otherServer,

  /// Something that is not Suwayomi answered over plain HTTP.
  notAServer,

  /// The answer over plain HTTP settles nothing: a gateway error, an access
  /// proxy, a timeout. The recorded server answers its id without a sign-in,
  /// so nothing is sent until it does.
  unproven,

  /// The same over HTTPS, where the certificate ties the address to its owner.
  /// Requests go ahead, as they did before the check existed.
  unknown;

  bool get refused => this != same && this != unknown;
}

/// A request that was not sent because its address is not the recorded server.
/// A [http.ClientException], so the app treats the server as unreachable.
class ServerInstanceRefusedException extends http.ClientException {
  ServerInstanceRefusedException(this.verdict, Uri uri)
    : super(switch (verdict) {
        ServerInstanceVerdict.otherServer =>
          'Another Suwayomi server answers at this address',
        ServerInstanceVerdict.unproven =>
          'This address did not answer which server it is',
        _ => 'This address does not answer as a Suwayomi server',
      }, uri);

  final ServerInstanceVerdict verdict;
}

@visibleForTesting
ServerInstanceVerdict judgeServerProbe(
  ServerProbe probe, {
  required String expected,
  required bool secure,
}) {
  if (probe.confirmed) {
    return probe.matches(expected)
        ? ServerInstanceVerdict.same
        : ServerInstanceVerdict.otherServer;
  }
  final status = probe.statusCode;
  // A certificate already ties an HTTPS address to its owner, so an odd
  // answer there is the user's own proxy. In plain HTTP it may be a captive
  // portal or whatever holds the address on this network.
  if (secure) return ServerInstanceVerdict.unknown;
  return status == null ||
          status >= 500 ||
          const {401, 403, 407, 429}.contains(status)
      ? ServerInstanceVerdict.unproven
      : ServerInstanceVerdict.notAServer;
}

typedef _Guarded = ({String base, String expected});

class _Check {
  _Check(this.expected, this.verdict, this.at)
    : validFor = switch (verdict) {
        ServerInstanceVerdict.same => kInstanceVerifiedFor,
        ServerInstanceVerdict.unproven => kInstanceUnprovenRecheckAfter,
        _ => kInstanceRecheckAfter,
      };

  final String expected;
  final ServerInstanceVerdict verdict;
  final DateTime at;
  Duration validFor;

  bool isValid(DateTime now) {
    final age = now.difference(at);
    return !age.isNegative && age < validFor;
  }

  void limitTo(Duration age) {
    if (validFor > age) validFor = age;
  }
}

class ServerInstanceLock {
  ServerInstanceLock({@visibleForTesting DateTime Function()? now})
    : _now = now ?? DateTime.now;

  static final instance = ServerInstanceLock();

  final DateTime Function() _now;
  SharedPreferences? _preferences;
  Future<Map<String, String>> Function()? _headersSource;
  Map<String, String> _adoptedHeaders = const {};

  /// Counts the network changes, to tell an answer asked before one.
  int _network = 0;

  final _checks = <String, _Check>{};
  final _running = <String, Future<ServerInstanceVerdict>>{};
  final _changes = StreamController<void>.broadcast();
  final _networkChanges = StreamController<void>.broadcast();

  /// Fires when an address gets a different verdict.
  Stream<void> get changes => _changes.stream;

  /// Fires on [networkChanged].
  Stream<void> get networkChanges => _networkChanges.stream;

  /// The foreground's preferences and custom headers. A background isolate
  /// loads its own preferences and calls [adoptHeaders].
  void configure({
    SharedPreferences? preferences,
    Future<Map<String, String>> Function()? headers,
  }) {
    _preferences = preferences ?? _preferences;
    _headersSource = headers ?? _headersSource;
  }

  /// Custom headers of a background run; the foreground's own source wins.
  void adoptHeaders(Map<String, String>? headers) =>
      _adoptedHeaders = headers ?? const {};

  /// The addresses may lead elsewhere now: they are checked again.
  void networkChanged() {
    _network++;
    for (final check in _checks.values) {
      check.limitTo(_checkAgeAfterNetworkChange);
    }
    _networkChanges.add(null);
  }

  /// Asks again on the next request, for a user retry.
  void recheckRefused() {
    for (final check in _checks.values) {
      if (check.verdict != ServerInstanceVerdict.same) {
        check.limitTo(Duration.zero);
      }
    }
  }

  /// Drops every verdict, once the recorded server was forgotten.
  void reset() {
    _checks.clear();
    _changes.add(null);
  }

  /// Whether another Suwayomi was last seen at [baseUrl].
  bool otherServerAt(String baseUrl) =>
      _lastVerdict(baseUrl) == ServerInstanceVerdict.otherServer;

  /// Whether the recorded server was last seen at [baseUrl].
  bool recordedServerAt(String baseUrl) =>
      _lastVerdict(baseUrl) == ServerInstanceVerdict.same;

  ServerInstanceVerdict? _lastVerdict(String baseUrl) {
    final url = Uri.tryParse(baseUrl);
    final preferences = _preferences;
    if (url == null || preferences == null) return null;
    final guarded = _guarded(preferences, url);
    final check = _checks[guarded?.base];
    return check?.expected == guarded?.expected ? check?.verdict : null;
  }

  /// Keeps an answer the endpoint selection already got from [baseUrl], so
  /// the next request does not ask again. A failed probe only ends the claim
  /// that another server is there.
  void record(String baseUrl, ServerProbe probe) =>
      _record(baseUrl, probe, _network);

  /// [record] for probes about to start: a network change before they answer
  /// makes their answers expire as soon as those already kept.
  void Function(String baseUrl, ServerProbe probe) recorder() {
    final network = _network;
    return (baseUrl, probe) => _record(baseUrl, probe, network);
  }

  void _record(String baseUrl, ServerProbe probe, int network) {
    final url = Uri.tryParse(baseUrl);
    final preferences = _preferences;
    if (url == null || preferences == null) return;
    final guarded = _guarded(preferences, url);
    if (guarded == null) return;
    if (!probe.confirmed) return _dropOtherServer(guarded.base);
    _store(
      guarded,
      judgeServerProbe(
        probe,
        expected: guarded.expected,
        secure: url.isScheme('https'),
      ),
      _now(),
      network,
    );
  }

  /// Completes once a request to [url] may be sent, and throws when it must
  /// not: [ServerInstanceRefusedException], or the address's own connection
  /// error. Addresses that are not the configured server are never held.
  ///
  /// [client] sends the check, without going through this lock.
  Future<void> admit(Uri url, http.Client Function() client) async {
    if (isServerProbe) return;
    final preferences = await _loadPreferences();
    if (preferences == null) return;
    final guarded = _guarded(preferences, url);
    if (guarded == null) return;
    final verdict = await _verdict(guarded, client);
    if (verdict.refused) throw ServerInstanceRefusedException(verdict, url);
  }

  Future<ServerInstanceVerdict> _verdict(
    _Guarded guarded,
    http.Client Function() client,
  ) async {
    while (true) {
      final known = _checks[guarded.base];
      if (known != null &&
          known.expected == guarded.expected &&
          known.isValid(_now())) {
        return known.verdict;
      }
      final running = _running[guarded.base];
      if (running == null) {
        final check = _check(guarded, client());
        _running[guarded.base] = check;
        try {
          return await check;
        } finally {
          _running.remove(guarded.base);
        }
      }
      try {
        await running;
      } on IOException {
        // The address cannot be reached, by this request either.
        rethrow;
      } catch (_) {
        // The client that asked was closed meanwhile: ask with this one.
      }
    }
  }

  Future<ServerInstanceVerdict> _check(
    _Guarded guarded,
    http.Client client,
  ) async {
    final startedAt = _now();
    final network = _network;
    final secure = guarded.base.startsWith('https:');
    ServerInstanceVerdict verdict;
    try {
      final probe = await askServer(
        guarded.base,
        client: client,
        customHeaders: await _headers(),
      ).timeout(secure ? kInstanceCheckTimeout : _plainHttpTimeout());
      verdict = judgeServerProbe(
        probe,
        expected: guarded.expected,
        secure: secure,
      );
    } on TimeoutException {
      verdict = judgeServerProbe(
        ServerProbe.failed,
        expected: guarded.expected,
        secure: secure,
      );
    } catch (_) {
      _dropOtherServer(guarded.base);
      rethrow;
    }
    recordDiagnostic(
      '[${DateTime.now().toIso8601String()}] server-instance: '
      'verdict=${verdict.name} '
      'ms=${_now().difference(startedAt).inMilliseconds}\n',
    );
    _store(guarded, verdict, startedAt, network);
    return verdict;
  }

  Duration _plainHttpTimeout() => Duration(
    milliseconds:
        _preferences?.getInt(DBKeys.serverRequestTimeout.name) ??
        DBKeys.serverRequestTimeout.initial as int,
  );

  /// Keeps [verdict], asked at [at] on the network counted [network].
  void _store(
    _Guarded guarded,
    ServerInstanceVerdict verdict,
    DateTime at,
    int network,
  ) {
    final previous = _checks[guarded.base]?.verdict;
    final networkChanged = network != _network;
    // Short validities count from the answer: a slow one would otherwise
    // expire before the requests that waited for it could use it.
    final fromAnswer =
        networkChanged || verdict == ServerInstanceVerdict.unproven;
    final check = _Check(guarded.expected, verdict, fromAnswer ? _now() : at);
    if (networkChanged) check.limitTo(_checkAgeAfterNetworkChange);
    _checks[guarded.base] = check;
    if (previous != verdict) _changes.add(null);
  }

  /// The other server seen at [base] no longer answers, such as once the
  /// device is offline. The next request asks again.
  void _dropOtherServer(String base) {
    if (_checks[base]?.verdict != ServerInstanceVerdict.otherServer) return;
    _checks.remove(base);
    _changes.add(null);
  }

  Future<Map<String, String>> _headers() async {
    final source = _headersSource;
    if (source == null) return _adoptedHeaders;
    try {
      return await source();
    } catch (_) {
      return const {};
    }
  }

  Future<SharedPreferences?> _loadPreferences() async {
    if (_preferences != null) return _preferences;
    try {
      final preferences = await SharedPreferences.getInstance();
      await preferences.reload();
      return _preferences = preferences;
    } catch (_) {
      return null;
    }
  }
}

/// Forgets the recorded server and what its addresses answered: the next one
/// verified is recorded instead.
Future<void> forgetRecordedServer(SharedPreferences preferences) {
  final forgotten = forgetServerInstance(preferences);
  ServerInstanceLock.instance.reset();
  return forgotten;
}

/// The configured address [url] belongs to and the instance recorded for it;
/// null when it is another host or nothing is recorded. The app's own local
/// server is never held: the record is the remote server's, which may have
/// been set at the same loopback address.
_Guarded? _guarded(SharedPreferences preferences, Uri url) {
  if (const {'127.0.0.1', 'localhost', '::1'}.contains(url.host) &&
      (preferences.getBool(DBKeys.localServerEnabled.name) ?? false)) {
    return null;
  }
  final external =
      preferences.getString(DBKeys.serverExternalUrl.name) ??
      preferences.getString(DBKeys.serverUrl.name) ??
      DBKeys.serverUrl.initial as String;
  final expected = pinnedServerInstanceId(preferences, external);
  if (expected == null) return null;
  for (final address in [
    external,
    preferences.getString(DBKeys.serverLanUrl.name),
  ]) {
    final configured = normaliseServerUrl(address);
    if (configured == null) continue;
    final base = Endpoints.baseApi(
      baseUrl: configured,
      port:
          preferences.getInt(DBKeys.serverPort.name) ??
          DBKeys.serverPort.initial as int,
      addPort:
          preferences.getBool(DBKeys.serverPortToggle.name) ??
          DBKeys.serverPortToggle.initial as bool,
      appendApiToUrl: false,
    );
    final server = Uri.parse(base);
    if (url.scheme == server.scheme &&
        url.host == server.host &&
        url.port == server.port &&
        (server.path.isEmpty ||
            server.path == '/' ||
            url.path == server.path ||
            url.path.startsWith('${server.path}/'))) {
      return (base: base, expected: expected);
    }
  }
  return null;
}
