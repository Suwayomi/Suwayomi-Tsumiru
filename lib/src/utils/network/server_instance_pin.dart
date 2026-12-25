// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

/// The Suwayomi instance the app is connected to, by its server-side id.
///
/// A server's `aboutServer.instanceId` (Suwayomi-Server PR #2593) is a random
/// id kept in its data directory and readable without signing in. Once the
/// app has verified its server, it records that id with the external address.
/// The LAN selection and [ServerInstanceLock] then only accept an address
/// answering the same id, so another Suwayomi holding the same address (a
/// friend's server on the same private subnet) is not sent the credentials.
/// Servers without the field record nothing and keep the previous behaviour.
///
/// Records are keyed by instance id. The app handles one server at a time, so
/// there is at most one.
///
/// Plain [SharedPreferences], so the background isolates can read it.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'endpoint_selection.dart';

const kServerInstancesKey = 'server.instances';

/// The id recorded for [externalUrl]; null when none is, or it was recorded
/// for another external address.
String? pinnedServerInstanceId(
  SharedPreferences preferences,
  String? externalUrl,
) {
  final address = normaliseServerUrl(externalUrl);
  final raw = preferences.getString(kServerInstancesKey);
  if (address == null || raw == null) return null;
  try {
    final instances = jsonDecode(raw);
    if (instances is! Map<String, dynamic>) return null;
    for (final MapEntry(key: id, value: record) in instances.entries) {
      if (id.isNotEmpty && record is Map && record['address'] == address) {
        return id;
      }
    }
    return null;
  } on FormatException {
    return null;
  }
}

/// Records [instanceId] as the server at [externalUrl], replacing any earlier
/// record.
Future<void> pinServerInstanceId(
  SharedPreferences preferences,
  String? externalUrl,
  String instanceId,
) async {
  final address = normaliseServerUrl(externalUrl);
  if (address == null || instanceId.isEmpty) return;
  if (pinnedServerInstanceId(preferences, address) == instanceId) return;
  await preferences.setString(
    kServerInstancesKey,
    jsonEncode({
      instanceId: {'address': address},
    }),
  );
}

/// Forgets the recorded server: the next one verified is recorded instead.
Future<void> forgetServerInstance(SharedPreferences preferences) =>
    preferences.remove(kServerInstancesKey);

/// [pinnedServerInstanceId] for a background isolate, whose preferences cache
/// may predate the foreground's last record. Null when they cannot be read.
Future<String?> readPinnedServerInstanceId(String? externalUrl) async {
  try {
    final preferences = await SharedPreferences.getInstance();
    await preferences.reload();
    return pinnedServerInstanceId(preferences, externalUrl);
  } catch (_) {
    return null;
  }
}
