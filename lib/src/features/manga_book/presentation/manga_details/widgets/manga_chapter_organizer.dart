// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:material_ui/material_ui.dart';

import '../../../../../constants/app_sizes.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../../../widgets/touch_tab_pager.dart';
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
    return DefaultTabController(
      length: 3,
      initialIndex: initialTabIndex,
      animationDuration: context.reduceMotion
          ? Duration.zero
          : kTabScrollDuration,
      child: Scaffold(
        appBar: TabBar(
          // Fill alignment so the underline aligns under each tab (the global
          // theme's center alignment is for the scrollable category tabs).
          tabAlignment: TabAlignment.fill,
          tabs: [
            Tab(text: context.l10n.filter),
            Tab(text: context.l10n.sort),
            Tab(text: context.l10n.display),
          ],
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
