// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../constants/db_keys.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/mixin/shared_preferences_client_mixin.dart';
import '../../../../../widgets/compact_switch.dart';

part 'hide_status_bar_tile.g.dart';

const _systemUiChannel = MethodChannel('tsumiru/system_ui');
int _applyGeneration = 0;

@riverpod
class HideStatusBarLargePortrait extends _$HideStatusBarLargePortrait
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.hideStatusBarLargePortrait);
}

/// True while any mounted reader controls the system bars.
@Riverpod(keepAlive: true)
class ReaderOwnsSystemUi extends _$ReaderOwnsSystemUi {
  final Set<Object> _owners = Set.identity();

  @override
  bool build() => _owners.isNotEmpty;

  void acquire(Object token, {bool showStatusBar = false}) {
    if (!ref.mounted || !_owners.add(token)) return;
    _applyGeneration++;
    if (_owners.length == 1) state = true;
    if (_isAndroid && showStatusBar) {
      // Edge-to-edge alone can leave an explicit insets hide in effect.
      unawaited(_setAndroidStatusBarHidden(false));
    }
  }

  void release(Object token) {
    if (!ref.mounted) return;
    if (_owners.remove(token) && _owners.isEmpty) state = false;
  }
}

bool get _isAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

bool isStatusBarPolicyPlatform() =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

bool canHideStatusBar(double shortestSide) =>
    isStatusBarPolicyPlatform() && shortestSide >= 600;

/// A tablet or unfolded phone held upright.
bool isLargePortrait(Size size) =>
    size.shortestSide >= 600 && size.height > size.width;

/// Changes status bar visibility while preserving the bottom overlay.
Future<void> applyAppSystemUi({required bool hideStatusBar}) async {
  final generation = ++_applyGeneration;
  if (_isAndroid) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    // A newer policy request or a reader can take over during the platform call.
    if (generation != _applyGeneration) return;
    await _setAndroidStatusBarHidden(hideStatusBar);
    return;
  }
  await SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.manual,
    overlays: hideStatusBar
        ? const [SystemUiOverlay.bottom]
        : SystemUiOverlay.values,
  );
}

Future<void> _setAndroidStatusBarHidden(bool hidden) async {
  try {
    await _systemUiChannel.invokeMethod<void>('setStatusBarHidden', {
      'hidden': hidden,
    });
  } on MissingPluginException {
    // The native channel is absent in widget tests without a mock handler.
  }
}

/// Applies the app's status bar preference while the reader yields control.
class AppSystemUiPolicy extends HookConsumerWidget {
  const AppSystemUiPolicy({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final supported = isStatusBarPolicyPlatform();
    final enabled =
        supported && ref.watch(hideStatusBarLargePortraitProvider).ifNull();
    final size = MediaQuery.sizeOf(context);
    final hide = enabled && isLargePortrait(size);
    final readerOwns = ref.watch(readerOwnsSystemUiProvider);
    // Leave the platform default at startup. After a reader, either state
    // must be applied because the reader controlled the bars.
    final applied = useRef<bool?>(false);
    final hasApplied = useRef(false);
    final probedEdgeToEdge = useRef(false);
    ref.listen(readerOwnsSystemUiProvider, (_, owns) {
      // A reader can acquire and release ownership between two builds.
      if (!owns) applied.value = null;
    });
    useEffect(() {
      if (!supported || readerOwns) return null;
      if (applied.value != hide) {
        unawaited(applyAppSystemUi(hideStatusBar: hide));
        applied.value = hide;
        hasApplied.value = true;
        probedEdgeToEdge.value = true;
      } else if (_isAndroid &&
          enabled &&
          size.shortestSide >= 600 &&
          !probedEdgeToEdge.value) {
        // On Android 14 and below, the taskbar can shrink a near-square
        // foldable's initial window below its width until edge-to-edge runs.
        probedEdgeToEdge.value = true;
        unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      }
      return null;
    });
    useOnAppLifecycleStateChange((_, current) {
      // Flutter can reapply legacy flags from before the app took control.
      if (_isAndroid &&
          current == AppLifecycleState.resumed &&
          hasApplied.value &&
          !ref.read(readerOwnsSystemUiProvider)) {
        unawaited(applyAppSystemUi(hideStatusBar: hide));
      }
    });
    return child;
  }
}

class HideStatusBarTile extends ConsumerWidget {
  const HideStatusBarTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CompactSwitchListTile(
      controlAffinity: ListTileControlAffinity.trailing,
      title: Text(context.l10n.hideStatusBarLargePortrait),
      subtitle: Text(context.l10n.hideStatusBarLargePortraitSubtitle),
      onChanged: (value) =>
          ref.read(hideStatusBarLargePortraitProvider.notifier).update(value),
      value: ref.watch(hideStatusBarLargePortraitProvider).ifNull(),
    );
  }
}
