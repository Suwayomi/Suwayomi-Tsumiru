// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../constants/app_sizes.dart';
import '../../../routes/router_config.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/motion/reduce_motion.dart';
import '../../../widgets/shell/update_banner_state.dart';
import '../../library/data/default_category.dart';
import '../../library/domain/category/category_model.dart';
import '../../library/presentation/library/widgets/library_random_entry.dart';
import '../data/updates/updates_repository.dart';
import '../presentation/manga_details/widgets/chapter_context_menu.dart';

class UpdateStatusPopupMenu extends ConsumerWidget {
  const UpdateStatusPopupMenu({
    super.key,
    this.getCategory,
    this.showDuplicatesButton = false,
  });
  final CategoryDto? Function()? getCategory;
  final bool showDuplicatesButton;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final defaultId = ref.watch(settledDefaultCategoryIdProvider);
    final failedCount = ref.watch(failedUpdateCountProvider).value ?? 0;
    return PopupMenuButton(
      icon: const Icon(FluentIcons.more_vertical_24_regular),
      shape: context.theme.popupMenuTheme.shape ??
          RoundedRectangleBorder(borderRadius: KBorderRadius.r16.radius),
      itemBuilder: (context) {
        final category = getCategory?.call();
        return [
          if (showDuplicatesButton && !context.usesDesktopShell)
            PopupMenuItem(
              onTap: randomLibraryEntryAction(context, ref),
              child: ChapterMenuRow(
                icon: FluentIcons.arrow_shuffle_24_regular,
                label: context.l10n.openRandomEntry,
              ),
            ),
          if (category != null && defaultId != null && category.id != defaultId)
            PopupMenuItem(
              child: ChapterMenuRow(
                icon: FluentIcons.tag_24_regular,
                label: context.l10n.categoryUpdate,
              ),
              onTap: () {
                ref.read(updateOptimisticProvider.notifier).arm();
                ref
                    .read(updatesRepositoryProvider)
                    .fetchUpdates(categoryId: category.id);
              },
            ),
          PopupMenuItem(
            onTap: () {
              ref.read(updateOptimisticProvider.notifier).arm();
              ref.read(updatesRepositoryProvider).fetchUpdates();
            },
            child: ChapterMenuRow(
              icon: FluentIcons.arrow_clockwise_24_regular,
              label: context.l10n.globalUpdate,
            ),
          ),
          PopupMenuItem(
            onTap: () => const LibraryUpdateErrorsRoute().push(context),
            child: ChapterMenuRow(
              icon: FluentIcons.error_circle_24_regular,
              label: context.l10n.libraryUpdateErrorsCount(failedCount),
            ),
          ),
          if (showDuplicatesButton)
            PopupMenuItem(
              onTap: () => const LibraryDuplicatesRoute().push(context),
              child: ChapterMenuRow(
                icon: FluentIcons.copy_24_regular,
                label: context.l10n.scanForDuplicates,
              ),
            ),
        ];
      },
      popUpAnimationStyle: context.motionStyle,
    );
  }
}
