// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../routes/router_config.dart';
import '../../utils/desktop/desktop_fullscreen.dart';
import '../../utils/platform/platform_runtime.dart';
import '../deferred_listenable_builder.dart';
import 'desktop_title_bar.dart';
import 'desktop_top_bar.dart';
import 'linux_window_frame.dart';

/// Native title strip appears only without a displayed merged bar; reserve its height above content.
class DesktopWindowScaffold extends ConsumerStatefulWidget {
  const DesktopWindowScaffold({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<DesktopWindowScaffold> createState() =>
      _DesktopWindowScaffoldState();
}

class _DesktopWindowScaffoldState extends ConsumerState<DesktopWindowScaffold> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (!isDesktopPlatform || isMacOSRuntime) return false;
    if (event is! KeyDownEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.f11) return false;
    final keys = HardwareKeyboard.instance;
    if (keys.isControlPressed ||
        keys.isAltPressed ||
        keys.isMetaPressed ||
        keys.isShiftPressed) {
      return false;
    }
    unawaited(toggleDesktopFullscreen());
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (!isDesktopPlatform) return widget.child;
    final mergedBarVisible = ref.watch(mergedTopBarRegistryProvider) > 0;
    // Keep Router mounted: re-parsing route info loses non-JSON extras on resize.
    final showTitleBar = !(showsMergedTopBar(context) && mergedBarVisible);
    final routes = ref.watch(routerConfigProvider);
    final content = Column(
      children: [
        if (showTitleBar)
          DeferredListenableBuilder(
            listenable: Listenable.merge([
              routes.routerDelegate,
              desktopFullscreenNotifier,
              desktopFullscreenEdgeToEdgeCount,
            ]),
            builder: (context, _) {
              if (desktopFullscreenNotifier.value &&
                  desktopFullscreenEdgeToEdgeCount.value > 0) {
                return const SizedBox.shrink();
              }
              return DesktopTitleBar(hideBrand: _isOnboarding(routes));
            },
          )
        else
          const SizedBox.shrink(),
        Expanded(child: widget.child),
      ],
    );
    return !kIsWeb && defaultTargetPlatform == TargetPlatform.linux
        ? LinuxWindowFrame(child: content)
        : content;
  }
}

bool _isOnboarding(GoRouter routes) {
  try {
    final configuration = routes.routerDelegate.currentConfiguration;
    if (configuration.isEmpty) return false;
    return configuration.matches.last.matchedLocation ==
        const OnboardingRoute().location;
  } catch (_) {
    return false;
  }
}
