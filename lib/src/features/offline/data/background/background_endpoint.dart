// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

import '../../../../utils/crash/diagnostics.dart';
import '../../../../utils/network/endpoint_selection.dart';

/// Makes the foreground's choice for this network (see [selectServerEndpoint]):
/// the LAN address when it confirms Suwayomi, the external one otherwise.
/// Falls back to [active] without both addresses. A LAN answer arriving after
/// the external address was chosen is not waited for: a run is short, and
/// the download service re-picks when the server becomes unreachable.
/// Transport selection must not change the verified server identity.
Future<String> pickBackgroundServerBase({
  required String active,
  required String? lanUrl,
  required String? externalUrl,
  required String source,
  Map<String, String>? customHeaders,
  // Test seams, forwarded to selectServerEndpoint.
  Future<bool> Function(String url)? isReachable,
  Future<List<ConnectivityResult>> Function()? networks,
}) async {
  if (lanUrl == null || lanUrl.isEmpty) return active;
  if (externalUrl == null || externalUrl.isEmpty) return active;
  final watch = Stopwatch()..start();
  final race = await selectServerEndpoint(
    externalUrl: externalUrl,
    lanUrl: lanUrl,
    customHeaders: customHeaders,
    probe: isReachable,
    networks: networks,
  );
  final selected = race.selected;
  recordDiagnostic(
    '[${DateTime.now().toIso8601String()}] endpoint: trigger=$source '
    'lan=${race.lanDiagnostic} '
    'probeMs=${watch.elapsedMilliseconds} '
    'selected=${selected == externalUrl ? 'external' : 'lan'}'
    '${selected == active ? '' : ' differs-from-foreground'}\n',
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
