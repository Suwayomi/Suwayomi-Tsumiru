// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../constants/app_theme.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../widgets/desktop/desktop_top_bar.dart';
import '../../../../widgets/shell/detail_navigation_shell_screen.dart';
import '../../search/settings_search_registry.dart';
import '../../widgets/app_theme_mode_tile/app_theme_mode_tile.dart';
import '../../widgets/settings_group_card/settings_group_card.dart';
import 'widgets/app_language/app_language_tile.dart';
import 'widgets/app_theme_selector/app_theme_providers.dart';
import 'widgets/app_theme_selector/app_theme_selector.dart';
import 'widgets/eink_mode/eink_mode_settings.dart';
import 'widgets/eink_mode/eink_mode_tile.dart';
import 'widgets/grid_cover_width_slider/grid_cover_width_slider.dart';
import 'widgets/is_true_black/is_true_black_tile.dart';
import 'widgets/manga_thumbnail_backdrop/manga_thumbnail_backdrop_tile.dart';
import 'widgets/navigation_bar/navigation_bar_settings.dart';
import 'widgets/show_recommendations/show_recommendations_tile.dart';
import 'widgets/show_series_rating/show_series_rating_tile.dart';

class AppearanceScreen extends ConsumerWidget {
  const AppearanceScreen({super.key});

  @override
  Widget build(context, ref) {
    final themeMode = ref.watch(appThemeModeProvider);
    final theme = ref.watch(appThemeKeyProvider);
    final einkMode = ref.watch(eInkModeProvider).ifNull();
    final showRecommendations = ref.watch(showRecommendationsProvider);
    final usesDesktopShell = context.usesDesktopShell;
    final showNavigationSide = canChooseNavigationSide();
    final topBar = showsMergedTopBar(context);
    final title = Text(context.l10n.appearance);
    final scaffold = Scaffold(
      appBar: topBar
          ? null
          : AppBar(leading: detailNavigationBackButton(context), title: title),
      body: SettingsHighlightScope(
        child: Center(
          child: ConstrainedBox(
            constraints: settingsPageConstraints(context),
            child: ListView(
              padding: settingsPagePadding(context),
              children: [
                SettingsGroupHeading(
                  label: context.l10n.appThemeTitle,
                  first: true,
                ),
                SettingsGroupCard(
                  children: [
                    const SettingsHighlightTarget(
                      id: 'einkMode',
                      child: EinkModeTile(),
                    ),
                    if (!einkMode)
                      const SettingsHighlightTarget(
                        id: 'appThemeMode',
                        child: AppThemeModeTile(),
                      ),
                    if (!einkMode)
                      const SettingsHighlightTarget(
                        id: 'theme',
                        child: ThemeSelector(),
                      ),
                    if (!einkMode && theme == AppTheme.custom)
                      const SettingsHighlightTarget(
                        id: 'customColor',
                        child: CustomColorTile(),
                      ),
                    if (!einkMode && themeMode != ThemeMode.light)
                      const SettingsHighlightTarget(
                        id: 'pureBlack',
                        child: IsTrueBlackTile(),
                      ),
                  ],
                ),
                SettingsGroupHeading(label: context.l10n.display),
                const SettingsGroupCard(
                  children: [
                    SettingsHighlightTarget(
                      id: 'appLanguage',
                      child: AppLanguageTile(),
                    ),
                    SettingsHighlightTarget(
                      id: 'mangaGridSize',
                      child: GridCoverWidthSlider(),
                    ),
                  ],
                ),
                SettingsGroupHeading(label: context.l10n.seriesPage),
                SettingsGroupCard(
                  children: [
                    if (!einkMode)
                      const SettingsHighlightTarget(
                        id: 'mangaThumbnailBackdrop',
                        child: MangaThumbnailBackdropTile(),
                      ),
                    const SettingsHighlightTarget(
                      id: 'showSeriesRating',
                      child: ShowSeriesRatingTile(),
                    ),
                    const SettingsHighlightTarget(
                      id: 'showRecommendations',
                      child: ShowRecommendationsTile(),
                    ),
                    if (showRecommendations.ifNull(true))
                      const SettingsHighlightTarget(
                        id: 'recommendsInOverflow',
                        child: RecommendsInOverflowTile(),
                      ),
                  ],
                ),
                if (!usesDesktopShell || showNavigationSide) ...[
                  SettingsGroupHeading(label: context.l10n.navigationBar),
                  SettingsGroupCard(
                    children: [
                      if (!usesDesktopShell) ...[
                        const SettingsHighlightTarget(
                          id: 'showNavUpdates',
                          child: ShowNavUpdatesTile(),
                        ),
                        const SettingsHighlightTarget(
                          id: 'showNavHistory',
                          child: ShowNavHistoryTile(),
                        ),
                        const SettingsHighlightTarget(
                          id: 'showNavDownloads',
                          child: ShowNavDownloadsTile(),
                        ),
                        const SettingsHighlightTarget(
                          id: 'alwaysShowNavLabels',
                          child: AlwaysShowNavLabelsTile(),
                        ),
                      ],
                      if (showNavigationSide)
                        const SettingsHighlightTarget(
                          id: 'navigationSide',
                          child: NavigationSideTile(),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    return titleTopBarSlot(
      topBar: topBar,
      leading: detailNavigationBackButton(context),
      title: title,
      child: scaffold,
    );
  }
}
