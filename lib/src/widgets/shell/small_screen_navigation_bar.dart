// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../constants/navigation_bar_data.dart';
import '../../features/browse_center/presentation/extension/controller/extension_update_badge.dart';
import '../../features/manga_book/presentation/updates/controller/updates_new_chapter_badge.dart';
import '../../features/offline/data/offline_nav_status.dart';
import '../../features/settings/presentation/appearance/widgets/navigation_bar/navigation_bar_settings.dart';
import '../../utils/extensions/custom_extensions.dart';
import '../../utils/theme/brand.dart';
import 'nav_badges.dart';
import 'nav_motion_icon.dart';

class SmallScreenNavigationBar extends ConsumerWidget {
  const SmallScreenNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
  });

  final int selectedIndex;
  final void Function(int) onDestinationSelected;

  NavigationDestination getNavigationDestination(
    BuildContext context,
    NavigationBarData data,
    bool selected,
    bool downloadsPaused,
    int extensionUpdates,
    int newChapters,
  ) {
    final icon = NavMotionIcon(data, selected: selected);
    return NavigationDestination(
      icon: badgedNavIcon(
        icon,
        data,
        downloadsPaused,
        extensionUpdates,
        newChapters,
      ),
      label: data.label(context),
      tooltip: data.label(context),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloadsPaused = ref.watch(downloadsPausedBadgeProvider);
    final extensionUpdates =
        ref.watch(extensionUpdateBadgeCountProvider).value ?? 0;
    final newChapters = ref.watch(updatesNewChapterBadgeProvider);
    final showUpdates = ref.watch(showNavUpdatesProvider).ifNull(true);
    final showHistory = ref.watch(showNavHistoryProvider).ifNull();
    final showDownloads = ref.watch(showNavDownloadsProvider).ifNull(true);
    final alwaysShowLabels =
        ref.watch(alwaysShowNavLabelsProvider).ifNull(true);
    final navList = NavigationBarData.visibleNavList(
      context,
      showUpdates: showUpdates,
      showHistory: showHistory,
      showDownloads: showDownloads,
    );
    final matched = navList.indexWhere((d) => d.branchIndex == selectedIndex);
    final activeIndex = matched >= 0 ? matched : navList.length - 1;
    final bar = NavigationBar(
      selectedIndex: activeIndex,
      labelBehavior: alwaysShowLabels
          ? NavigationDestinationLabelBehavior.alwaysShow
          : NavigationDestinationLabelBehavior.onlyShowSelected,
      onDestinationSelected: (i) =>
          onDestinationSelected(navList[i].branchIndex),
      destinations: [
        for (var i = 0; i < navList.length; i++)
          getNavigationDestination(
            context,
            navList[i],
            i == activeIndex,
            downloadsPaused,
            extensionUpdates,
            newChapters,
          ),
      ],
    );
    if (!BrandColors.of(context).flat) return bar;
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Theme.of(context).colorScheme.outline),
        ),
      ),
      child: bar,
    );
  }
}
