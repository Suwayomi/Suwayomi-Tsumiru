// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../utils/extensions/custom_extensions.dart';

/// Which approved motion a destination icon plays on selection changes.
enum NavMotion { library, updates, history, browse, downloads, more }

class NavigationBarData {
  final String Function(BuildContext context) label;
  final IconData icon;
  final IconData activeIcon;
  final NavMotion motion;
  final int branchIndex;

  static final tabletNavList = [
    NavigationBarData(
      icon: FluentIcons.library_24_regular,
      activeIcon: FluentIcons.library_24_filled,
      motion: NavMotion.library,
      branchIndex: 0,
      label: (context) => context.l10n.library,
    ),
    NavigationBarData(
      icon: FluentIcons.news_24_regular,
      activeIcon: FluentIcons.news_24_filled,
      motion: NavMotion.updates,
      branchIndex: 1,
      label: (context) => context.l10n.updates,
    ),
    NavigationBarData(
      icon: FluentIcons.history_24_regular,
      activeIcon: FluentIcons.history_24_filled,
      motion: NavMotion.history,
      branchIndex: 2,
      label: (context) => context.l10n.history,
    ),
    NavigationBarData(
      icon: FluentIcons.compass_northwest_24_regular,
      activeIcon: FluentIcons.compass_northwest_24_filled,
      motion: NavMotion.browse,
      branchIndex: 3,
      label: (context) => context.l10n.browse,
    ),
    NavigationBarData(
      icon: FluentIcons.arrow_download_24_regular,
      activeIcon: FluentIcons.arrow_download_24_filled,
      motion: NavMotion.downloads,
      branchIndex: 4,
      label: (context) => context.l10n.downloads,
    ),
    NavigationBarData(
      icon: FluentIcons.more_horizontal_24_regular,
      activeIcon: FluentIcons.more_horizontal_24_filled,
      motion: NavMotion.more,
      branchIndex: 5,
      label: (context) => context.l10n.more,
    ),
  ];

  // Branch order must match the shell so navigation indices need no translation.
  static final desktopNavList = [
    NavigationBarData(
      icon: FluentIcons.library_24_regular,
      activeIcon: FluentIcons.library_24_filled,
      motion: NavMotion.library,
      branchIndex: 0,
      label: (context) => context.l10n.library,
    ),
    NavigationBarData(
      icon: FluentIcons.news_24_regular,
      activeIcon: FluentIcons.news_24_filled,
      motion: NavMotion.updates,
      branchIndex: 1,
      label: (context) => context.l10n.updates,
    ),
    NavigationBarData(
      icon: FluentIcons.history_24_regular,
      activeIcon: FluentIcons.history_24_filled,
      motion: NavMotion.history,
      branchIndex: 2,
      label: (context) => context.l10n.history,
    ),
    NavigationBarData(
      icon: FluentIcons.compass_northwest_24_regular,
      activeIcon: FluentIcons.compass_northwest_24_filled,
      motion: NavMotion.browse,
      branchIndex: 3,
      label: (context) => context.l10n.browse,
    ),
    NavigationBarData(
      icon: FluentIcons.arrow_download_24_regular,
      activeIcon: FluentIcons.arrow_download_24_filled,
      motion: NavMotion.downloads,
      branchIndex: 4,
      label: (context) => context.l10n.downloads,
    ),
  ];

  static bool isHistoryInCompactNav({
    required bool showUpdates,
    required bool showHistory,
    required bool showDownloads,
  }) => showHistory && !(showUpdates && showDownloads);

  static List<NavigationBarData> visibleNavList(
    BuildContext context, {
    required bool showUpdates,
    bool showHistory = false,
    required bool showDownloads,
  }) {
    final compact = context.windowSizeClass < WindowSizeClass.medium;
    final includeHistory =
        !compact ||
        isHistoryInCompactNav(
          showUpdates: showUpdates,
          showHistory: showHistory,
          showDownloads: showDownloads,
        );
    return [
      for (final item in tabletNavList)
        if ((showUpdates || item.motion != NavMotion.updates) &&
            (includeHistory || item.motion != NavMotion.history) &&
            (showDownloads || item.motion != NavMotion.downloads))
          item,
    ];
  }

  NavigationBarData({
    required this.label,
    required this.icon,
    required this.activeIcon,
    required this.motion,
    required this.branchIndex,
  });
}
