// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter/foundation.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../../constants/db_keys.dart';
import '../../../../../../constants/enum.dart';
import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../utils/mixin/shared_preferences_client_mixin.dart';
import '../../../../../../utils/motion/reduce_motion.dart';
import '../../../../../../widgets/compact_switch.dart';
import '../../../../../../widgets/popup_widgets/radio_list_popup.dart';

part 'navigation_bar_settings.g.dart';

@riverpod
class ShowNavUpdates extends _$ShowNavUpdates
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.showNavUpdates);
}

@riverpod
class ShowNavHistory extends _$ShowNavHistory
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.showNavHistory);
}

@riverpod
class ShowNavDownloads extends _$ShowNavDownloads
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.showNavDownloads);
}

@riverpod
class AlwaysShowNavLabels extends _$AlwaysShowNavLabels
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.alwaysShowNavLabels);
}

@Riverpod(name: 'navigationSideProvider')
class NavigationSidePreference extends _$NavigationSidePreference
    with SharedPreferenceEnumClientMixin<NavigationSide> {
  @override
  NavigationSide? build() =>
      initialize(DBKeys.navigationSide, enumList: NavigationSide.values);
}

bool canChooseNavigationSide() =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

/// Changes the shell row's layout while preserving its children and their locale direction.
TextDirection? navigationRowDirection(NavigationSide side) => switch (side) {
  NavigationSide.system => null,
  NavigationSide.left => TextDirection.ltr,
  NavigationSide.right => TextDirection.rtl,
};

TextDirection? effectiveNavigationRowDirection(NavigationSide side) =>
    canChooseNavigationSide() ? navigationRowDirection(side) : null;

bool isNavigationOnRight(BuildContext context, NavigationSide side) =>
    (effectiveNavigationRowDirection(side) ?? Directionality.of(context)) ==
    TextDirection.rtl;

const _maxOptionalPhoneNavTabs = 2;

int _enabledOptionalNavTabCount(WidgetRef ref) {
  final updates = ref.watch(showNavUpdatesProvider).ifNull(true) ? 1 : 0;
  final history = ref.watch(showNavHistoryProvider).ifNull() ? 1 : 0;
  final downloads = ref.watch(showNavDownloadsProvider).ifNull(true) ? 1 : 0;
  return updates + history + downloads;
}

class _NavBarTabToggleTile extends ConsumerWidget {
  const _NavBarTabToggleTile({
    required this.title,
    required this.value,
    required this.onUpdate,
  });

  final String title;
  final bool value;
  final ValueChanged<bool> onUpdate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeCount = _enabledOptionalNavTabCount(ref);
    final blocked = !value && activeCount >= _maxOptionalPhoneNavTabs;
    return CompactSwitchListTile(
      controlAffinity: ListTileControlAffinity.trailing,
      title: Text(title),
      subtitle: blocked ? Text(context.l10n.navBarMaxTabsHint) : null,
      onChanged: blocked ? null : onUpdate,
      value: value,
    );
  }
}

class ShowNavUpdatesTile extends ConsumerWidget {
  const ShowNavUpdatesTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _NavBarTabToggleTile(
      title: context.l10n.showUpdatesInNav,
      value: ref.watch(showNavUpdatesProvider).ifNull(true),
      onUpdate: ref.read(showNavUpdatesProvider.notifier).update,
    );
  }
}

class ShowNavHistoryTile extends ConsumerWidget {
  const ShowNavHistoryTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _NavBarTabToggleTile(
      title: context.l10n.showHistoryInNav,
      value: ref.watch(showNavHistoryProvider).ifNull(),
      onUpdate: ref.read(showNavHistoryProvider.notifier).update,
    );
  }
}

class ShowNavDownloadsTile extends ConsumerWidget {
  const ShowNavDownloadsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return _NavBarTabToggleTile(
      title: context.l10n.showDownloadsInNav,
      value: ref.watch(showNavDownloadsProvider).ifNull(true),
      onUpdate: ref.read(showNavDownloadsProvider.notifier).update,
    );
  }
}

class AlwaysShowNavLabelsTile extends ConsumerWidget {
  const AlwaysShowNavLabelsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CompactSwitchListTile(
      controlAffinity: ListTileControlAffinity.trailing,
      title: Text(context.l10n.alwaysShowNavLabels),
      onChanged: ref.read(alwaysShowNavLabelsProvider.notifier).update,
      value: ref.watch(alwaysShowNavLabelsProvider).ifNull(true),
    );
  }
}

class NavigationSideTile extends ConsumerWidget {
  const NavigationSideTile({super.key});

  String _label(BuildContext context, NavigationSide side) => switch (side) {
    NavigationSide.system => context.l10n.navigationSideDefault,
    NavigationSide.left => context.l10n.navigationSideLeft,
    NavigationSide.right => context.l10n.navigationSideRight,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final side = ref.watch(navigationSideProvider) ?? NavigationSide.system;
    return ListTile(
      title: Text(context.l10n.navigationSide),
      subtitle: Text(_label(context, side)),
      onTap: () => showDialog(
        context: context,
        animationStyle: context.motionStyle,
        builder: (context) => RadioListPopup<NavigationSide>(
          title: context.l10n.navigationSide,
          optionList: NavigationSide.values,
          value: side,
          getOptionTitle: (side) => _label(context, side),
          onChange: (side) {
            ref.read(navigationSideProvider.notifier).update(side);
            Navigator.pop(context);
          },
        ),
      ),
    );
  }
}
