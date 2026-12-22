// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

/// The server instance id a LAN address must answer before the app uses it.
///
/// A server's `aboutServer.instanceId` (Suwayomi-Server PR #2593) is a
/// random id kept in its data directory. Once the app has verified its server,
/// it pins that id under the external address. A LAN probe then only selects
/// an address answering the same id, so another Suwayomi holding the same
/// private address on a foreign network (a friend's server on the same
/// subnet) is not sent the credentials. Servers without the field pin nothing
/// and keep the previous behaviour.
///
/// Plain [SharedPreferences], so the background isolates can read it.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'endpoint_selection.dart';

const kServerInstancePinKey = 'server.instancePin';

/// The id pinned for [externalUrl]; null when none is, or it was pinned for
/// another external address.
String? pinnedServerInstanceId(
  SharedPreferences preferences,
  String? externalUrl,
) {
  final address = normaliseServerUrl(externalUrl);
  final raw = preferences.getString(kServerInstancePinKey);
  if (address == null || raw == null) return null;
  try {
    final pin = jsonDecode(raw);
    if (pin is! Map<String, dynamic> || pin['address'] != address) return null;
    final id = pin['id'];
    return id is String && id.isNotEmpty ? id : null;
  } on FormatException {
    return null;
  }
}

/// Pins [instanceId] for [externalUrl], replacing any earlier pin.
Future<void> pinServerInstanceId(
  SharedPreferences preferences,
  String? externalUrl,
  String instanceId,
) async {
  final address = normaliseServerUrl(externalUrl);
  if (address == null || instanceId.isEmpty) return;
  if (pinnedServerInstanceId(preferences, address) == instanceId) return;
  await preferences.setString(
    kServerInstancePinKey,
    jsonEncode({'address': address, 'id': instanceId}),
  );
}

/// [pinnedServerInstanceId] for a background isolate, whose preferences cache
/// may predate the foreground's last pin. Null when they cannot be read.
Future<String?> readPinnedServerInstanceId(String? externalUrl) async {
  try {
    final preferences = await SharedPreferences.getInstance();
    await preferences.reload();
    return pinnedServerInstanceId(preferences, externalUrl);
  } catch (_) {
    return null;
  }
}
