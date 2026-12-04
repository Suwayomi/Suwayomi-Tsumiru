// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:gap/gap.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../../utils/motion/reduce_motion.dart';
import '../../../../../../../widgets/custom_circular_progress_indicator.dart';
import '../../../../../domain/chapter/chapter_model.dart';
import '../../../../../domain/chapter/missing_chapters.dart';
import '../../../../../domain/chapter_page/chapter_page_model.dart';
import '../../reader_chapter_gap_warning.dart';
import 'infinity_continuous_config.dart';

class InfinityContinuousFeedback {
  const InfinityContinuousFeedback._();

  static void showEndOfMangaFeedback(
    BuildContext context,
    ObjectRef<DateTime?> lastFeedbackTime,
  ) {
    final now = DateTime.now();

    if (lastFeedbackTime.value != null &&
        now.difference(lastFeedbackTime.value!) <
            InfinityContinuousConfig.feedbackCooldown) {
      return;
    }

    lastFeedbackTime.value = now;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              FluentIcons.book_open_24_regular,
              size: 18,
              color: context.theme.colorScheme.onInverseSurface,
            ),
            const Gap(12),
            Expanded(
              child: Text(
                context.l10n.noMoreChaptersAhead,
                style: TextStyle(
                  color: context.theme.colorScheme.onInverseSurface,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: context.theme.colorScheme.inverseSurface,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(left: 16, right: 16, bottom: 80),
        duration: const Duration(seconds: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      snackBarAnimationStyle: context.snackBarMotionStyle,
    );
  }

  static void showStartOfMangaFeedback(
    BuildContext context,
    ObjectRef<DateTime?> lastFeedbackTime,
  ) {
    final now = DateTime.now();

    if (lastFeedbackTime.value != null &&
        now.difference(lastFeedbackTime.value!) <
            InfinityContinuousConfig.feedbackCooldown) {
      return;
    }

    lastFeedbackTime.value = now;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              FluentIcons.arrow_previous_24_regular,
              size: 18,
              color: context.theme.colorScheme.onInverseSurface,
            ),
            const Gap(12),
            Expanded(
              child: Text(
                context.l10n.noMoreChaptersBehind,
                style: TextStyle(
                  color: context.theme.colorScheme.onInverseSurface,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: context.theme.colorScheme.inverseSurface,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(left: 16, right: 16, bottom: 80),
        duration: const Duration(seconds: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      snackBarAnimationStyle: context.snackBarMotionStyle,
    );
  }

  static void showLoadingNextChapterFeedback(
    BuildContext context,
    String chapterName,
  ) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: BusyCircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(
                  context.theme.colorScheme.onInverseSurface,
                ),
              ),
            ),
            const Gap(12),
            Expanded(
              child: Text(
                context.l10n.loadingNextChapter,
                style: TextStyle(
                  color: context.theme.colorScheme.onInverseSurface,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: context.theme.colorScheme.inverseSurface,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(left: 16, right: 16, bottom: 80),
        duration: const Duration(seconds: 1),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      snackBarAnimationStyle: context.snackBarMotionStyle,
    );
  }

  static void showLoadingPreviousChapterFeedback(
    BuildContext context,
    String chapterName,
  ) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: BusyCircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(
                  context.theme.colorScheme.onInverseSurface,
                ),
              ),
            ),
            const Gap(12),
            Expanded(
              child: Text(
                context.l10n.loadingPreviousChapter,
                style: TextStyle(
                  color: context.theme.colorScheme.onInverseSurface,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: context.theme.colorScheme.inverseSurface,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(left: 16, right: 16, bottom: 80),
        duration: const Duration(seconds: 1),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      snackBarAnimationStyle: context.snackBarMotionStyle,
    );
  }

  static void showNextChapterLoadedFeedback(
    BuildContext context,
    String chapterName,
  ) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              FluentIcons.checkmark_circle_24_regular,
              color: context.theme.colorScheme.onInverseSurface,
              size: 18,
            ),
            const Gap(12),
            Expanded(
              child: Text(
                context.l10n.nextChapterLoaded(chapterName),
                style: TextStyle(
                  color: context.theme.colorScheme.onInverseSurface,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        backgroundColor: context.theme.colorScheme.inverseSurface,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(left: 16, right: 16, bottom: 80),
        duration: const Duration(milliseconds: 1500),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      snackBarAnimationStyle: context.snackBarMotionStyle,
    );
  }

  static void showPreviousChapterLoadedFeedback(
    BuildContext context,
    String chapterName,
  ) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              FluentIcons.checkmark_circle_24_regular,
              color: context.theme.colorScheme.onInverseSurface,
              size: 18,
            ),
            const Gap(12),
            Expanded(
              child: Text(
                context.l10n.previousChapterLoaded(chapterName),
                style: TextStyle(
                  color: context.theme.colorScheme.onInverseSurface,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        backgroundColor: context.theme.colorScheme.inverseSurface,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(left: 16, right: 16, bottom: 80),
        duration: const Duration(milliseconds: 1500),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      snackBarAnimationStyle: context.snackBarMotionStyle,
    );
  }

  static void showChapterLoadFailedFeedback(
    BuildContext context,
    String chapterName, {
    bool isNext = true,
  }) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              FluentIcons.error_circle_24_regular,
              color: context.theme.colorScheme.onErrorContainer,
              size: 18,
            ),
            const Gap(12),
            Expanded(
              child: Text(
                isNext
                    ? context.l10n.failedToLoadNextChapter
                    : context.l10n.failedToLoadPreviousChapter,
                style: TextStyle(
                  color: context.theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
          ],
        ),
        backgroundColor: context.theme.colorScheme.errorContainer,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(left: 16, right: 16, bottom: 80),
        duration: const Duration(seconds: 3),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      snackBarAnimationStyle: context.snackBarMotionStyle,
    );
  }
}

class InfinityContinuousChapterSeparator extends StatelessWidget {
  const InfinityContinuousChapterSeparator({
    super.key,
    required this.chapterName,
    required this.isChapterStart,
    this.alwaysShow = true,
    this.gapCount = 0,
  });

  final String chapterName;
  final bool isChapterStart;
  final int gapCount;

  /// "Always show chapter transition": off collapses this to a slim label so
  /// chapters run together with less interruption.
  final bool alwaysShow;

  @override
  Widget build(BuildContext context) {
    if (!alwaysShow && gapCount == 0) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Text(
          chapterName,
          textAlign: TextAlign.center,
          style: context.textTheme.bodySmall?.copyWith(
            color: context.theme.colorScheme.onSurface.withValues(alpha: 0.6),
          ),
          overflow: TextOverflow.ellipsis,
        ),
      );
    }
    return Column(
      children: [
        const Gap(32),
        Container(
          padding: const EdgeInsets.all(16),
          margin: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: isChapterStart
                ? context.theme.cardColor
                : context.theme.cardColor.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isChapterStart
                  ? context.theme.colorScheme.primary
                  : context.theme.colorScheme.secondary,
              width: 1,
            ),
          ),
          child: Column(
            children: [
              Icon(
                isChapterStart
                    ? FluentIcons.play_circle_24_regular
                    : FluentIcons.bookmark_24_regular,
                size: 32,
                color: isChapterStart
                    ? context.theme.colorScheme.primary
                    : context.theme.colorScheme.secondary,
              ),
              const Gap(8),
              if (!isChapterStart)
                Text(
                  context.l10n.finished,
                  style: context.textTheme.titleMedium?.copyWith(
                    color: context.theme.colorScheme.secondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              if (!isChapterStart) const Gap(4),
              Text(
                chapterName,
                style: context.textTheme.bodyMedium?.copyWith(
                  color: context.theme.colorScheme.onSurface.withValues(
                    alpha: 0.8,
                  ),
                ),
                textAlign: TextAlign.center,
              ),
              if (!isChapterStart) ...[
                const Gap(8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      FluentIcons.trophy_24_regular,
                      size: 16,
                      color: context.theme.colorScheme.secondary,
                    ),
                    const Gap(4),
                    Text(
                      context.l10n.chapterCompleted,
                      style: context.textTheme.bodySmall?.copyWith(
                        color: context.theme.colorScheme.secondary,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ],
                ),
              ],
              if (gapCount > 0) ...[
                const Gap(16),
                ReaderChapterGapWarning(count: gapCount),
              ],
            ],
          ),
        ),
        const Gap(32),
      ],
    );
  }

  static ({String chapterName, bool isChapterStart, int gapCount})?
  getSeparatorInfo(
    int index,
    List<({ChapterPagesDto pages, ChapterDto chapter, int chapterId})>
    loadedChapters,
  ) {
    int currentIndex = 0;
    for (int i = 0; i < loadedChapters.length; i++) {
      final chapterData = loadedChapters[i];

      if (index == currentIndex + chapterData.pages.pages.length - 1 &&
          i < loadedChapters.length - 1) {
        return (
          chapterName: chapterData.chapter.name,
          isChapterStart: false,
          gapCount: chapterGap(
            higher: loadedChapters[i + 1].chapter.chapterNumber,
            lower: chapterData.chapter.chapterNumber,
          ),
        );
      }

      currentIndex += chapterData.pages.pages.length;
    }
    return null;
  }
}
