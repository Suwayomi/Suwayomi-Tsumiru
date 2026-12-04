// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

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

/// Triggers a native e-ink full refresh, returning false off Android or on error.
Future<bool> einkFullRefresh() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
  try {
    return await _channel.invokeMethod<bool>('fullRefresh') ?? false;
  } catch (_) {
    return false;
  }
}

/// Waits until no Flutter frames draw for [quiet], capped at [cap].
Future<void> waitForQuietFrames({
  Duration quiet = const Duration(milliseconds: 250),
  Duration cap = const Duration(milliseconds: 1500),
  Listenable? cancel,
}) {
  final completer = Completer<void>();
  var done = false;
  Timer? quietTimer;
  Timer? capTimer;

  void finish() {
    if (done) return;
    done = true;
    quietTimer?.cancel();
    capTimer?.cancel();
    cancel?.removeListener(finish);
    completer.complete();
  }

  void armQuiet() {
    quietTimer?.cancel();
    quietTimer = Timer(quiet, finish);
  }

  void onFrame(Duration _) {
    if (done) return;
    armQuiet();
    SchedulerBinding.instance.addPostFrameCallback(onFrame);
  }

  cancel?.addListener(finish);
  capTimer = Timer(cap, finish);
  armQuiet();
  SchedulerBinding.instance.addPostFrameCallback(onFrame);
  return completer.future;
}

final einkNativeRefreshProvider = FutureProvider<bool>((ref) async {
  final info = await einkDeviceInfo();
  final refresh = info?['refresh'];
  return refresh != null && refresh.isNotEmpty && refresh != 'none';
});

String einkDeviceString(Map<String, String>? info) =>
    info == null ? '' : '${info['brand'] ?? ''}/${info['model'] ?? ''}';
