// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import '../../../../utils/crash/diagnostics.dart';
import '../../../../utils/network/endpoint_selection.dart';
import '../../../../utils/network/server_instance_lock.dart';
import '../../../../utils/network/server_instance_pin.dart';

StreamSubscription<List<ConnectivityResult>>? _networkChanges;

/// Has this isolate's lock check the addresses again once the network
/// changes, as the foreground's does: a download may outlast the network it
/// started on. Lasts as long as the isolate.
void followNetworkChanges({
  @visibleForTesting Stream<List<ConnectivityResult>>? changes,
}) {
  // Connectivity plugins may be unavailable.
  try {
    _networkChanges ??= (changes ?? Connectivity().onConnectivityChanged)
        .listen(
          (_) => ServerInstanceLock.instance.networkChanged(),
          onError: (_) {},
          cancelOnError: false,
        );
  } catch (_) {}
}

/// Makes the foreground's choice for this network (see [selectServerEndpoint]):
/// the LAN address when it confirms Suwayomi, the external one otherwise.
/// Falls back to [fallback], the identity address, without both addresses.
/// A LAN answer arriving after the external address was chosen is not waited
/// for: a run is short, and the download service re-picks when the server
/// becomes unreachable.
/// Transport selection must not change the verified server identity.
Future<String> pickBackgroundServerBase({
  required String fallback,
  required String? lanUrl,
  required String? externalUrl,
  required String source,
  Map<String, String>? customHeaders,
  // Test seams, forwarded to selectServerEndpoint.
  Future<bool> Function(String url)? isReachable,
  Future<List<ConnectivityResult>> Function()? networks,
  Future<ServerProbe> Function(String url)? probeLanServer,
  Future<String?> Function(String externalUrl)? readPin,
}) async {
  // Every request of the run goes through this lock, a single address too.
  final lock = ServerInstanceLock.instance
    ..adoptHeaders(customHeaders)
    ..networkChanged();
  if (lanUrl == null || lanUrl.isEmpty) return fallback;
  if (externalUrl == null || externalUrl.isEmpty) return fallback;
  final watch = Stopwatch()..start();
  final race = await selectServerEndpoint(
    externalUrl: externalUrl,
    lanUrl: lanUrl,
    customHeaders: customHeaders,
    // The foreground pins it once it has verified the server.
    expectedInstanceId: isReachable != null
        ? null
        : await (readPin ?? readPinnedServerInstanceId)(externalUrl),
    onProbe: lock.recorder(),
    probe: isReachable,
    networks: networks,
    probeLanServer: probeLanServer,
  );
  final selected = race.selected;
  recordDiagnostic(
    '[${DateTime.now().toIso8601String()}] endpoint: trigger=$source '
    'lan=${race.lanDiagnostic} '
    'probeMs=${watch.elapsedMilliseconds} '
    // The work order holds the identity address, not the foreground's
    // active one, so no comparison with the foreground is logged.
    'selected=${selected == externalUrl ? 'external' : 'lan'}\n',
  );
  return selected;
}

/// Uses [next] for verification and its auth refresh; retains it only on success.
Future<bool> switchServerBaseIfVerified({
  required String Function() base,
  required void Function(String) setBase,
  required String next,
  required Future<bool> Function() verify,
}) async {
  final previous = base();
  setBase(next);
  var verified = false;
  try {
    verified = await verify();
  } finally {
    if (!verified) setBase(previous);
  }
  return verified;
}
