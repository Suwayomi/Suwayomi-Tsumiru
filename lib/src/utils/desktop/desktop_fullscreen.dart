// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:window_manager/window_manager.dart';

import '../platform/platform_runtime.dart';

final ValueNotifier<bool> desktopFullscreenNotifier = ValueNotifier<bool>(
  false,
);

/// Ref-counted by full-bleed routes (e.g. Reader) so chapter transitions don't flash the strip.
final ValueNotifier<int> desktopFullscreenEdgeToEdgeCount = ValueNotifier<int>(
  0,
);

@visibleForTesting
Future<void> Function(bool fullScreen)? debugDesktopFullscreenDriver;

bool _listenerAttached = false;
bool _inFlight = false;
bool? _pendingTarget;

class _DesktopFullscreenListener with WindowListener {
  @override
  void onWindowEnterFullScreen() {
    desktopFullscreenNotifier.value = true;
  }

  @override
  void onWindowLeaveFullScreen() {
    desktopFullscreenNotifier.value = false;
  }
}

final _DesktopFullscreenListener _fullscreenListener =
    _DesktopFullscreenListener();

Future<void> initDesktopFullscreen() async {
  if (!isDesktopPlatform) return;
  if (!_listenerAttached) {
    windowManager.addListener(_fullscreenListener);
    _listenerAttached = true;
  }
  try {
    desktopFullscreenNotifier.value = await windowManager.isFullScreen();
  } catch (_) {
    desktopFullscreenNotifier.value = false;
  }
}

Future<void> setDesktopFullscreen(bool fullScreen) async {
  if (!isDesktopPlatform) return;
  if (desktopFullscreenNotifier.value == fullScreen && !_inFlight) return;
  final previous = desktopFullscreenNotifier.value;
  desktopFullscreenNotifier.value = fullScreen;
  if (_inFlight) {
    _pendingTarget = fullScreen;
    return;
  }
  _inFlight = true;
  var target = fullScreen;
  var rollback = previous;
  try {
    while (true) {
      _pendingTarget = null;
      try {
        final driver = debugDesktopFullscreenDriver;
        if (driver != null) {
          await driver(target);
        } else {
          await windowManager.setFullScreen(target);
        }
        rollback = target;
      } catch (_) {
        desktopFullscreenNotifier.value = rollback;
      }
      final next = _pendingTarget;
      if (next == null || next == rollback) break;
      target = next;
    }
  } finally {
    _inFlight = false;
    _pendingTarget = null;
  }
}

Future<void> toggleDesktopFullscreen() =>
    setDesktopFullscreen(!desktopFullscreenNotifier.value);

@visibleForTesting
void resetDesktopFullscreenForTesting() {
  desktopFullscreenNotifier.value = false;
  desktopFullscreenEdgeToEdgeCount.value = 0;
  debugDesktopFullscreenDriver = null;
  _inFlight = false;
  _pendingTarget = null;
}
