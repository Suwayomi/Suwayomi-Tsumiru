// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel _channel = MethodChannel('tsumiru/eink');

/// Native device identifiers, or null when not on Android or on channel error.
Future<Map<String, String>?> einkDeviceInfo() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return null;
  try {
    final info = await _channel.invokeMapMethod<String, String>('deviceInfo');
    return info == null ? null : Map<String, String>.of(info);
  } catch (_) {
    return null;
  }
}

String einkDeviceString(Map<String, String>? info) =>
    info == null ? '' : '${info['brand'] ?? ''}/${info['model'] ?? ''}';
