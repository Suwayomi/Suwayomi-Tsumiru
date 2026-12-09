// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../constants/enum.dart';
import '../../constants/navigation_bar_data.dart';
import '../../features/browse_center/presentation/extension/controller/extension_update_badge.dart';
import '../../features/manga_book/presentation/updates/controller/updates_new_chapter_badge.dart';
import '../../features/offline/data/offline_nav_status.dart';
import '../../features/settings/presentation/appearance/widgets/navigation_bar/navigation_bar_settings.dart';
import '../../routes/router_config.dart';
import '../../utils/extensions/custom_extensions.dart';
import '../../utils/theme/brand.dart';
import '../tsumiru_logo.dart';
import 'desktop_sidebar.dart';
import 'nav_badges.dart';
import 'nav_motion_icon.dart';

class BigScreenNavigationBar extends ConsumerWidget {
  const BigScreenNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    this.inSideColumn = false,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;

  /// Fits the rail into a compact window's side inset below the status bar.
  final bool inSideColumn;

  NavigationRailDestination getNavigationRailDestination(
    BuildContext context,
    NavigationBarData data,
    bool selected,
    bool downloadsPaused,
    int extensionUpdates,
    int newChapters,
  ) {
    final icon = NavMotionIcon(data, selected: selected);
    final label = Text(
      data.label(context),
      maxLines: inSideColumn ? 1 : null,
      softWrap: inSideColumn ? false : null,
    );
    return NavigationRailDestination(
      icon: badgedNavIcon(
        icon,
        data,
        downloadsPaused,
        extensionUpdates,
        newChapters,
      ),
      label: inSideColumn
          ? FittedBox(fit: BoxFit.scaleDown, child: label)
          : label,
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (context.usesDesktopShell) {
      return DesktopSidebar(
        selectedIndex: selectedIndex,
        onDestinationSelected: onDestinationSelected,
      );
    }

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
    final activeIndex = matched >= 0 ? matched : null;
    // Landscape phones omit the header to leave room for destinations.
    final isPhone = !context.usesDesktopShell;

    const logoIcon = TsumiruLogo(size: 48);

    final leadingIcon = IconButton(
      onPressed: () => const AboutRoute().push(context),
      icon: logoIcon,
    );

    final flat = BrandColors.of(context).flat;
    // NavigationRail cannot scroll itself; allow short windows to scroll destinations.
    final rail = LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight),
          child: IntrinsicHeight(
            child: NavigationRail(
              useIndicator: true,
              elevation: inSideColumn || flat ? null : 5,
              backgroundColor: inSideColumn ? Colors.transparent : null,
              groupAlignment: inSideColumn ? 1 : null,
              extended: false,
              labelType: alwaysShowLabels
                  ? NavigationRailLabelType.all
                  : NavigationRailLabelType.selected,
              leading: isPhone ? null : leadingIcon,
              destinations: [
                for (var i = 0; i < navList.length; i++)
                  getNavigationRailDestination(
                    context,
                    navList[i],
                    i == activeIndex,
                    downloadsPaused,
                    extensionUpdates,
                    newChapters,
                  ),
              ],
              selectedIndex: activeIndex,
              onDestinationSelected: (i) =>
                  onDestinationSelected(navList[i].branchIndex),
            ),
          ),
        ),
      ),
    );
    if (inSideColumn || !flat) return rail;
    final side = ref.watch(navigationSideProvider) ?? NavigationSide.system;
    final railOnRight = isNavigationOnRight(context, side);
    final divider = BorderSide(color: Theme.of(context).colorScheme.outline);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: railOnRight ? Border(left: divider) : Border(right: divider),
      ),
      child: rail,
    );
  }
}
