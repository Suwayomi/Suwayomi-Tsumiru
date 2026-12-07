// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../constants/db_keys.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/mixin/shared_preferences_client_mixin.dart';
import '../../../../../widgets/compact_switch.dart';

part 'navigation_on_right_tile.g.dart';

@riverpod
class NavigationOnRight extends _$NavigationOnRight
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.navigationOnRight);
}

bool canPutNavigationOnRight() =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Override the row's layout direction without moving its children in the tree.
/// When the setting is off, the row follows the locale's direction.
TextDirection? navigationRowDirection(bool onRight) =>
    onRight ? TextDirection.rtl : null;

class NavigationOnRightTile extends ConsumerWidget {
  const NavigationOnRightTile({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CompactSwitchListTile(
      controlAffinity: ListTileControlAffinity.trailing,
      title: Text(context.l10n.navigationOnRight),
      subtitle: Text(context.l10n.navigationOnRightSubtitle),
      onChanged: (value) =>
          ref.read(navigationOnRightProvider.notifier).update(value),
      value: ref.watch(navigationOnRightProvider).ifNull(),
    );
  }
}
