// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../constants/db_keys.dart';
import '../../../../constants/enum.dart';
import '../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../routes/router_config.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/misc/app_utils.dart';
import '../../../../utils/misc/toast/toast.dart';
import '../../../../utils/motion/reduce_motion.dart';
import '../../../../widgets/compact_switch.dart';
import '../../../../widgets/desktop/desktop_top_bar.dart';
import '../../../../widgets/emoticons.dart';
import '../../../../widgets/input_popup/domain/settings_prop_type.dart';
import '../../../../widgets/input_popup/settings_prop_tile.dart';
import '../../../../widgets/popup_widgets/radio_list_popup.dart';
import '../../../../widgets/shell/detail_navigation_shell_screen.dart';
import '../../../account/data/account_providers.dart';
import '../../../library/data/default_category.dart';
import '../../../library/domain/category/category_model.dart';
import '../../../library/presentation/category/controller/edit_category_controller.dart';
import '../../../library/presentation/library/controller/category_library_options.dart';
import '../../../library/presentation/library/controller/library_controller.dart';
import '../../../manga_book/presentation/manga_details/controller/manga_details_controller.dart';
import '../../controller/server_controller.dart';
import '../../data/user_settings.dart';
import '../../domain/settings/settings.dart';
import '../../search/settings_search_registry.dart';
import '../../widgets/settings_group_card/settings_group_card.dart';
import '../../widgets/webui_switch_tile.dart';
import 'data/library_settings_repository.dart';
import 'widgets/refresh_chapters_from_source_tile/refresh_chapters_from_source_tile.dart';
import 'widgets/show_update_progress_banner/show_update_progress_banner.dart';
import 'widgets/show_updates_badge/show_updates_badge.dart';
import 'widgets/skip_updating_entries_popup.dart';
import 'widgets/update_categories_dialog.dart';

class LibrarySettingsScreen extends ConsumerWidget {
  const LibrarySettingsScreen({super.key});

  @override
  Widget build(context, ref) {
    final repository = ref.watch(librarySettingsRepositoryProvider);
    final serverSettings = ref.watch(settingsProvider);
    final personalSettings = ref.watch(personalSettingsProvider);
    final access = ref.watch(settledAccountAccessProvider);
    final canManage = access.allows(Enum$UserPermission.MANAGE_SETTINGS);
    final personalState = ref.watch(personalSettingsStateProvider);
    final canEditPersonal = personalState == PersonalSettingsState.ready;
    final categories =
        ref.watch(categoryControllerProvider).value ?? const <CategoryDto>[];

    final topBar = showsMergedTopBar(context);
    final title = Text(context.l10n.library);
    final content = ListTileTheme(
      data: ListTileThemeData(
        subtitleTextStyle: TextStyle(
          color: context.theme.colorScheme.onSurfaceVariant,
        ),
      ),
      child: Scaffold(
        appBar: topBar
            ? null
            : AppBar(
                leading: detailNavigationBackButton(context),
                title: title,
              ),
        body: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(userSettingsProvider);
            ref.invalidate(settingsProvider);
            await ref.read(settingsProvider.future);
          },
          child: serverSettings.showUiWhenData(context, (data) {
            final LibrarySettingsDto? librarySettingsDto = canEditPersonal
                ? personalSettings.value
                : data;
            if (librarySettingsDto == null) {
              return Emoticons(
                title: context.l10n.noPropFound(context.l10n.settings),
              );
            }
            final skipUpdatingEntriesList = [
              if (librarySettingsDto.excludeCompleted)
                context.l10n.withCompletedStatus,
              if (librarySettingsDto.excludeNotStarted)
                context.l10n.thatHaventBeenStarted,
              if (librarySettingsDto.excludeUnreadChapters)
                context.l10n.withUnreadChapter,
            ];
            final defaultCategory =
                ref.watch(libraryDefaultCategoryProvider) ??
                DBKeys.libraryDefaultCategory.initial as int;
            final specialCategoryId = ref.watch(
              settledDefaultCategoryIdProvider,
            );
            final assignableCategories = categories
                .where((c) => c.id != specialCategoryId)
                .toList();
            final defaultCategoryMatch = categories.where(
              (c) => c.id == defaultCategory,
            );
            final defaultCatLabel =
                categories
                    .where((c) => c.id == specialCategoryId)
                    .firstOrNull
                    ?.name ??
                context.l10n.defaultCategoryOption;
            final defaultCategoryLabel = defaultCategory == 0
                ? defaultCatLabel
                : defaultCategory == -1 || defaultCategoryMatch.isEmpty
                ? context.l10n.alwaysAsk
                : defaultCategoryMatch.first.name;
            void onAutomaticUpdateIntervalUpdate(int value) async {
              final result = await AppUtils.guard(
                () => repository.updateGlobalUpdateInterval(value.toDouble()),
                ref.read(toastProvider),
              );
              if (result != null && context.mounted) {
                ref.read(settingsProvider.notifier).updateState(result);
              }
            }

            return SettingsHighlightScope(
              child: Center(
                child: ConstrainedBox(
                  constraints: settingsPageConstraints(context),
                  child: ListView(
                    padding: settingsPagePadding(context),
                    children: [
                      SettingsGroupHeading(
                        label: context.l10n.categories,
                        first: true,
                      ),
                      SettingsGroupCard(
                        children: [
                          SettingsHighlightTarget(
                            id: 'categories',
                            child: ListTile(
                              title: Text(context.l10n.categories),
                              onTap: () =>
                                  const EditCategoriesRoute().push(context),
                            ),
                          ),
                          WebUiSwitchTile(
                            setting: 'removeMangaFromCategories',
                            title: context.l10n.removeMangaFromCategories,
                          ),
                          SettingsHighlightTarget(
                            id: 'defaultCategory',
                            child: ListTile(
                              title: Text(context.l10n.defaultCategoryOnAdd),
                              subtitle: Text(defaultCategoryLabel),
                              onTap: specialCategoryId == null
                                  ? null
                                  : () => showDialog<void>(
                                      context: context,
                                      builder: (context) => RadioListPopup<int>(
                                        title:
                                            context.l10n.defaultCategoryOnAdd,
                                        optionList: [
                                          -1,
                                          0,
                                          ...assignableCategories
                                              .where((c) => c.id != 0)
                                              .map((c) => c.id),
                                        ],
                                        value: defaultCategory,
                                        getOptionTitle: (v) => v == 0
                                            ? defaultCatLabel
                                            : v == -1
                                            ? context.l10n.alwaysAsk
                                            : categories
                                                  .firstWhere((c) => c.id == v)
                                                  .name,
                                        onChange: (v) {
                                          ref
                                              .read(
                                                libraryDefaultCategoryProvider
                                                    .notifier,
                                              )
                                              .update(v);
                                          Navigator.pop(context);
                                        },
                                      ),
                                      animationStyle: context.motionStyle,
                                    ),
                            ),
                          ),
                          SettingsHighlightTarget(
                            id: 'perCategorySortAndFilters',
                            child: SwitchListTile(
                              title: Text(
                                context.l10n.perCategorySortAndFilters,
                              ),
                              value: ref.watch(
                                libraryPerCategorySettingsProvider,
                              ) ?? false,
                              onChanged: ref.read(
                                libraryPerCategorySettingsProvider.notifier,
                              ).update,
                            ),
                          ),
                        ],
                      ),
                      SettingsGroupHeading(label: context.l10n.globalUpdate),
                      SettingsGroupCard(
                        children: [
                          SettingsHighlightTarget(
                            id: 'automaticUpdate',
                            child: SettingsPropTile(
                              title: context.l10n.automaticUpdate,
                              subtitle: !canManage
                                  ? context
                                        .l10n
                                        .manageSettingsPermissionRequired
                                  : librarySettingsDto
                                        .globalUpdateInterval
                                        .isNotZero
                                  ? context.l10n.nHours(
                                      librarySettingsDto.globalUpdateInterval
                                          .toInt(),
                                    )
                                  : null,
                              trailing: CompactSwitch(
                                value: librarySettingsDto
                                    .globalUpdateInterval
                                    .isNotZero,
                                onChanged: !canManage
                                    ? null
                                    : (value) =>
                                          onAutomaticUpdateIntervalUpdate(
                                            value ? 12 : 0,
                                          ),
                              ),
                              onTap: !canManage
                                  ? null
                                  : AppUtils.returnIf(
                                      librarySettingsDto
                                          .globalUpdateInterval
                                          .isZero,
                                      () => onAutomaticUpdateIntervalUpdate(12),
                                    ),
                              type: SettingsPropType.numberPicker(
                                min: 1,
                                max: 10000000,
                                value: librarySettingsDto.globalUpdateInterval
                                    .toInt(),
                                onChanged: !canManage
                                    ? null
                                    : (value) =>
                                          repository.updateGlobalUpdateInterval(
                                            value.toDouble(),
                                          ),
                              ),
                            ),
                          ),
                          SettingsHighlightTarget(
                            id: 'updateCategories',
                            child: ListTile(
                              title: Text(context.l10n.updateCategories),
                              subtitle: Text(
                                libraryUpdateCategoriesSummary(
                                  context,
                                  categories,
                                ),
                              ),
                              onTap: () => showDialog<void>(
                                context: context,
                                builder: (_) => const UpdateCategoriesDialog(),
                                animationStyle: context.motionStyle,
                              ),
                            ),
                          ),
                          SettingsHighlightTarget(
                            id: 'automaticallyRefreshMetadata',
                            child: SettingsPropTile(
                              title: context.l10n.automaticallyRefreshMetadata,
                              trailing: const Icon(FluentIcons.image_24_regular),
                              subtitle:
                                  personalState ==
                                      PersonalSettingsState.unavailable
                                  ? context.l10n.accountSettingsUnavailable
                                  : context
                                        .l10n
                                        .automaticallyRefreshMetadataSubtitle,
                              type: SettingsPropType.switchTile(
                                value: librarySettingsDto.updateMangas,
                                onChanged: !canEditPersonal
                                    ? null
                                    : (value) async {
                                        final result = await AppUtils.guard(
                                          () => repository.updateMangaMetaData(
                                            value,
                                          ),
                                          ref.read(toastProvider),
                                        );
                                        if (result != null && context.mounted) {
                                          ref
                                              .read(settingsProvider.notifier)
                                              .updateState(result);
                                        }
                                      },
                              ),
                            ),
                          ),
                          SettingsHighlightTarget(
                            id: 'skipUpdatingEntries',
                            child: ListTile(
                              title: Text(context.l10n.skipUpdatingEntries),
                              subtitle: Text(
                                skipUpdatingEntriesList.isNotBlank
                                    ? skipUpdatingEntriesList.join(", ")
                                    : context.l10n.none,
                              ),
                              onTap: !canEditPersonal
                                  ? null
                                  : () => showDialog(
                                      context: context,
                                      builder: (context) =>
                                          const SkipUpdatingEntriesPopup(),
                                      animationStyle: context.motionStyle,
                                    ),
                            ),
                          ),
                          const ShowUpdateProgressBannerTile(),
                          const ShowUpdatesBadgeTile(),
                        ],
                      ),
                      SettingsGroupHeading(
                        label: context.l10n.settingsSectionBehavior,
                      ),
                      Builder(
                        builder: (context) {
                          final swipeLeft =
                              ref.watch(chapterSwipeToLeftProvider) ??
                              DBKeys.chapterSwipeToLeft.initial
                                  as ChapterSwipeAction;
                          final swipeRight =
                              ref.watch(chapterSwipeToRightProvider) ??
                              DBKeys.chapterSwipeToRight.initial
                                  as ChapterSwipeAction;
                          void pickSwipe({
                            required String title,
                            required ChapterSwipeAction value,
                            required ValueChanged<ChapterSwipeAction> onChange,
                          }) => showDialog<void>(
                            context: context,
                            builder: (context) =>
                                RadioListPopup<ChapterSwipeAction>(
                                  title: title,
                                  optionList: ChapterSwipeAction.values,
                                  value: value,
                                  getOptionTitle: (v) => v.toLocale(context),
                                  onChange: (v) {
                                    onChange(v);
                                    Navigator.pop(context);
                                  },
                                ),
                            animationStyle: context.motionStyle,
                          );
                          return SettingsGroupCard(
                            children: [
                              WebUiSwitchTile(
                                setting: 'ignoreFilters',
                                title: context.l10n.ignoreFilters,
                              ),
                              WebUiSwitchTile(
                                setting: 'fuzzySearch',
                                title: context.l10n.fuzzySearch,
                              ),
                              SettingsHighlightTarget(
                                id: 'chapterSwipeToLeft',
                                child: ListTile(
                                  title: Text(context.l10n.chapterSwipeToLeft),
                                  subtitle: Text(swipeLeft.toLocale(context)),
                                  onTap: () => pickSwipe(
                                    title: context.l10n.chapterSwipeToLeft,
                                    value: swipeLeft,
                                    onChange: (v) => ref
                                        .read(
                                          chapterSwipeToLeftProvider.notifier,
                                        )
                                        .update(v),
                                  ),
                                ),
                              ),
                              SettingsHighlightTarget(
                                id: 'chapterSwipeToRight',
                                child: ListTile(
                                  title: Text(context.l10n.chapterSwipeToRight),
                                  subtitle: Text(swipeRight.toLocale(context)),
                                  onTap: () => pickSwipe(
                                    title: context.l10n.chapterSwipeToRight,
                                    value: swipeRight,
                                    onChange: (v) => ref
                                        .read(
                                          chapterSwipeToRightProvider.notifier,
                                        )
                                        .update(v),
                                  ),
                                ),
                              ),
                              const SettingsHighlightTarget(
                                id: 'refreshChaptersFromSource',
                                child: RefreshChaptersFromSourceTile(),
                              ),
                            ],
                          );
                        },
                      ),
                      SettingsGroupHeading(label: context.l10n.advanced),
                      SettingsGroupCard(
                        children: [
                          SettingsHighlightTarget(
                            id: 'cleanupDatabase',
                            child: ListTile(
                              title: Text(context.l10n.cleanupDatabase),
                              onTap: () async {
                                final confirmed = await showDialog<bool>(
                                  context: context,
                                  animationStyle: context.motionStyle,
                                  builder: (context) => AlertDialog(
                                    title: Text(context.l10n.cleanupDatabase),
                                    content: Text(
                                      context.l10n.cleanupDatabaseConfirm,
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(context, false),
                                        child: Text(context.l10n.cancel),
                                      ),
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(context, true),
                                        child: Text(context.l10n.ok),
                                      ),
                                    ],
                                  ),
                                );
                                if (confirmed != true || !context.mounted) {
                                  return;
                                }
                                await AppUtils.guard(
                                  repository.cleanupDatabase,
                                  ref.read(toastProvider),
                                );
                              },
                            ),
                          ),
                          SettingsHighlightTarget(
                            id: 'duplicatedEntries',
                            child: ListTile(
                              title: Text(context.l10n.duplicatedEntries),
                              onTap: () =>
                                  context.windowSizeClass >=
                                      WindowSizeClass.expanded
                                  ? const SettingsLibraryDuplicatesRoute().push(
                                      context,
                                    )
                                  : const LibraryDuplicatesRoute().push(
                                      context,
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        ),
      ),
    );
    return titleTopBarSlot(
      topBar: topBar,
      leading: detailNavigationBackButton(context),
      title: title,
      child: content,
    );
  }
}
