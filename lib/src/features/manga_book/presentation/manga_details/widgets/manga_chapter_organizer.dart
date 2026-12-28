// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../constants/app_sizes.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/misc/toast/toast.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../../../widgets/popup_widgets/confirm_action.dart';
import '../../../../../widgets/touch_tab_pager.dart';
import '../controller/manga_details_controller.dart'
    show ChapterResetNeedsConnection, mangaChapterFilterMenuProvider;
import 'manga_chapter_display.dart';
import 'manga_chapter_filter.dart';
import 'manga_chapter_sort.dart';

Future<void> showMangaChapterOrganizer(
  BuildContext context, {
  required int mangaId,
  int initialTabIndex = 0,
}) {
  return showModalBottomSheet<void>(
    context: context,
    shape:
        context.theme.bottomSheetTheme.shape ??
        RoundedRectangleBorder(borderRadius: KBorderRadius.rT16.radius),
    clipBehavior: Clip.hardEdge,
    builder: (_) => MangaChapterOrganizer(
      mangaId: mangaId,
      initialTabIndex: initialTabIndex,
    ),
    sheetAnimationStyle: context.motionStyle,
  );
}

class MangaChapterOrganizer extends StatelessWidget {
  const MangaChapterOrganizer({
    super.key,
    required this.mangaId,
    this.initialTabIndex = 0,
  });
  static const sortTabIndex = 1;
  final int mangaId;
  final int initialTabIndex;
  @override
  Widget build(BuildContext context) {
    final tabTheme = TabBarTheme.of(context);
    final dividerColor =
        tabTheme.dividerColor ?? context.theme.colorScheme.outlineVariant;
    final dividerHeight = tabTheme.dividerHeight ?? 1;
    final tabBar = TabBar(
      dividerHeight: 0,
      labelPadding: const EdgeInsets.symmetric(horizontal: 8),
      // Fill alignment so the underline aligns under each tab (the global
      // theme's center alignment is for the scrollable category tabs).
      tabAlignment: TabAlignment.fill,
      tabs: [
        Tab(text: context.l10n.filter),
        Tab(text: context.l10n.sort),
        Tab(text: context.l10n.display),
      ],
    );
    return DefaultTabController(
      length: 3,
      initialIndex: initialTabIndex,
      animationDuration: context.reduceMotion
          ? Duration.zero
          : kTabScrollDuration,
      child: Scaffold(
        appBar: PreferredSize(
          preferredSize: tabBar.preferredSize,
          child: Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: dividerHeight,
                child: ColoredBox(color: dividerColor),
              ),
              Row(
                children: [
                  Expanded(child: tabBar),
                  _MangaChapterMenuButton(mangaId: mangaId),
                ],
              ),
            ],
          ),
        ),
        body: TouchTabPager(
          children: [
            MangaChapterFilter(mangaId: mangaId),
            MangaChapterSort(mangaId: mangaId),
            const MangaChapterDisplay(),
          ],
        ),
      ),
    );
  }
}

enum _MangaChapterMenuAction { setAsDefault, reset }

class _MangaChapterMenuButton extends ConsumerWidget {
  const _MangaChapterMenuButton({required this.mangaId});
  final int mangaId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopupMenuButton<_MangaChapterMenuAction>(
      tooltip: context.l10n.more,
      icon: const Icon(FluentIcons.more_vertical_24_regular),
      popUpAnimationStyle: context.motionStyle,
      onSelected: (action) async {
        final toast = ref.read(toastProvider);
        switch (action) {
          case _MangaChapterMenuAction.setAsDefault:
            final confirmed = await confirmAction(
              context,
              title: context.l10n.setAsDefault,
              message: context.l10n.setAsDefaultMessage,
              action: context.l10n.setAsDefault,
            );
            if (!confirmed || !context.mounted) return;
            ref
                .read(mangaChapterFilterMenuProvider(mangaId: mangaId).notifier)
                .setAsDefault();
          case _MangaChapterMenuAction.reset:
            final confirmed = await confirmAction(
              context,
              title: context.l10n.reset,
              message: context.l10n.clearSeriesFilterMessage,
              action: context.l10n.reset,
            );
            if (!confirmed || !context.mounted) return;
            final unreachable = context.l10n.serverUnreachableTitle;
            final result = await ref
                .read(mangaChapterFilterMenuProvider(mangaId: mangaId).notifier)
                .reset();
            if (result.error is ChapterResetNeedsConnection) {
              toast?.showError(unreachable);
            } else {
              result.showToastOnError(toast);
            }
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: _MangaChapterMenuAction.setAsDefault,
          child: Text(context.l10n.setAsDefault),
        ),
        PopupMenuItem(
          value: _MangaChapterMenuAction.reset,
          child: Text(context.l10n.reset),
        ),
      ],
    );
  }
}
