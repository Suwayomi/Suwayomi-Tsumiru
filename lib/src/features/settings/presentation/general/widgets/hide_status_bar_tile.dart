// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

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

  void acquire(Object token) {
    if (!ref.mounted) return;
    if (_owners.add(token) && _owners.length == 1) state = true;
  }

  void release(Object token) {
    if (!ref.mounted) return;
    if (_owners.remove(token) && _owners.isEmpty) state = false;
  }
}

bool canHideStatusBar() =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// A tablet or unfolded phone held upright.
bool isLargePortrait(Size size) =>
    size.shortestSide >= 600 && size.height > size.width;

/// Changes status bar visibility while preserving the bottom overlay.
void applyAppSystemUi({required bool hideStatusBar}) {
  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.manual,
    overlays: hideStatusBar
        ? const [SystemUiOverlay.bottom]
        : SystemUiOverlay.values,
  );
}

/// Applies the app's status bar preference while the reader yields control.
class AppSystemUiPolicy extends HookConsumerWidget {
  const AppSystemUiPolicy({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final supported = canHideStatusBar();
    final hide =
        supported &&
        ref.watch(hideStatusBarLargePortraitProvider).ifNull() &&
        isLargePortrait(MediaQuery.sizeOf(context));
    final readerOwns = ref.watch(readerOwnsSystemUiProvider);
    // Leave the platform default at startup. After a reader, either state
    // must be applied because the reader controlled the bars.
    final applied = useRef<bool?>(false);
    ref.listen(readerOwnsSystemUiProvider, (_, owns) {
      // A reader can acquire and release ownership between two builds.
      if (!owns) applied.value = null;
    });
    useEffect(() {
      if (supported && !readerOwns && applied.value != hide) {
        applyAppSystemUi(hideStatusBar: hide);
        applied.value = hide;
      }
      return null;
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
