// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/window_manager.dart';

import 'desktop_fullscreen.dart';
import 'window_geometry.dart';
import 'window_geometry_store.dart';

/// Debounce resize saves: Linux emits continuous onWindowResize, never onWindowResized.
class WindowGeometryListener with WindowListener {
  WindowGeometryListener(this._prefs, {this.onBeforeClose});
  final SharedPreferences _prefs;
  final Future<void> Function()? onBeforeClose;
  Timer? _debounce;
  bool _persisting = false;
  Future<void>? _inFlight;
  bool _closing = false;

  void _scheduleSave() {
    if (_closing) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _persist);
  }

  Future<void> _persist() {
    // Serialize: interleaved isMaximized/getSize reads corrupt the saved bounds.
    if (_persisting) {
      _scheduleSave();
      return _inFlight ?? Future.value();
    }
    _persisting = true;
    _inFlight = _persistNow().whenComplete(() => _persisting = false);
    return _inFlight!;
  }

  Future<void> _persistNow() async {
    if (desktopFullscreenNotifier.value) return;
    try {
      if (await windowManager.isFullScreen()) return;
    } catch (_) {}
    final maximized = await windowManager.isMaximized();
    if (shouldPersistSize(isMaximized: maximized)) {
      final size = await windowManager.getSize();
      await saveWindowGeometry(
        _prefs,
        WindowGeometry(size: size, maximized: false),
      );
    } else {
      final existing = loadWindowGeometry(_prefs);
      await saveWindowGeometry(
        _prefs,
        WindowGeometry(size: existing.size, maximized: true),
      );
    }
  }

  @override
  void onWindowResize() => _scheduleSave();
  @override
  void onWindowResized() => _scheduleSave(); // macOS/Windows end-of-resize
  @override
  void onWindowMaximize() => _scheduleSave();
  @override
  void onWindowUnmaximize() => _scheduleSave();
  @override
  void onWindowLeaveFullScreen() => _scheduleSave();

  @override
  Future<void> onWindowClose() async {
    if (_closing) return;
    _closing = true;
    _debounce?.cancel();
    try {
      await _flush().timeout(const Duration(seconds: 2));
    } catch (_) {
    }
    if (onBeforeClose != null) {
      try {
        await onBeforeClose!().timeout(const Duration(seconds: 8));
      } catch (_) {}
    }
    if (Platform.isWindows) {
      // window_manager#478: destroy() stalls for seconds on Windows.
      await windowManager.setPreventClose(false);
      await windowManager.close();
    } else {
      await windowManager.destroy();
    }
  }

  Future<void> _flush() async {
    final running = _inFlight;
    if (running != null) {
      try {
        await running;
      } catch (_) {
      }
    }
    await _persistNow();
  }
}

void attachWindowGeometryListener(
  SharedPreferences prefs, {
  Future<void> Function()? onBeforeClose,
}) {
  windowManager.addListener(
    WindowGeometryListener(prefs, onBeforeClose: onBeforeClose),
  );
}
