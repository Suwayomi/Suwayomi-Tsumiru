// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:gap/gap.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../constants/app_sizes.dart';
import '../../../../../../constants/enum.dart';
import '../../../../../../routes/router_config.dart';
import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../utils/motion/reduce_motion.dart';
import '../../../../../../utils/theme/brand.dart';
import '../../../../../offline/presentation/offline_save_button.dart';
import '../../../../../settings/presentation/reader/widgets/reader_paged_prefs/reader_paged_prefs.dart';
import '../../../../../settings/presentation/reader/widgets/reader_webtoon_prefs/reader_webtoon_prefs.dart';
import '../../../../domain/chapter/chapter_model.dart';
import '../../../../domain/chapter_page/chapter_page_model.dart';
import '../../../../widgets/download_status_icon.dart';
import '../../../manga_details/controller/manga_details_controller.dart';
import '../../../manga_details/controller/scanlator_dedup.dart';
import '../../controller/reader_settings_model.dart';
import '../../utils/reader_mode_kind.dart';
import '../brand_page_seekbar.dart';
import '../reader_mode/infinity_continuous/measure_size.dart';
import 'chapter_nav_buttons.dart';
import 'chrome_extents.dart';

class ReaderBottomControls extends ConsumerWidget {
  const ReaderBottomControls({
    super.key,
    required this.chapter,
    required this.chapterPages,
    required this.readerScanlatorGroup,
    required this.currentIndex,
    required this.totalPageCount,
    required this.useBottomSeekBar,
    required this.scrollDirection,
    required this.onPreviousChapter,
    required this.onNextChapter,
    required this.resolvedReaderMode,
    required this.reverseSeekBar,
    required this.onChanged,
    required this.onOpenSettings,
    required this.onOpenReaderMode,
  });

  final ChapterDto chapter;
  final ChapterPagesDto chapterPages;
  final String readerScanlatorGroup;
  final int currentIndex;

  /// For infinity-scroll mode; null means use [chapterPages.chapter.pageCount].
  final int? totalPageCount;

  final bool useBottomSeekBar;
  final Axis scrollDirection;

  /// Null when there is no chapter that way; the button renders disabled.
  final VoidCallback? onPreviousChapter;
  final VoidCallback? onNextChapter;

  final ReaderMode resolvedReaderMode;
  final bool reverseSeekBar;

  final ValueChanged<int> onChanged;

  final VoidCallback onOpenSettings;

  final VoidCallback onOpenReaderMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final systemBottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final sideInsets = readerChromeSideInsets(context);
    final isPagedMode = isPagedReaderMode(resolvedReaderMode);
    final chapterButtons = chapterNavCallbacks(
      isRtl: isRTLReaderMode(resolvedReaderMode),
      onPreviousChapter: onPreviousChapter,
      onNextChapter: onNextChapter,
    );
    final pageLayout = ref.watch(pageLayoutKeyProvider) ?? PageLayout.automatic;
    final dualPageSplitPaged = ref.watch(dualPageSplitPagedProvider).ifNull();
    final settingsModel =
        ref.watch(readerSettingsModelProvider(chapter.mangaId));
    final offsetDoublePages = settingsModel.offsetDoublePages;
    final cropBorders = isPagedMode
        ? ref.watch(cropBordersProvider).ifNull()
        : ref.watch(cropBordersWebtoonProvider).ifNull();

    void toggleCropBorders() {
      if (isPagedMode) {
        ref.read(cropBordersProvider.notifier).update(!cropBorders);
      } else {
        ref.read(cropBordersWebtoonProvider.notifier).update(!cropBorders);
      }
    }

    void togglePageLayout() {
      final next = pageLayout == PageLayout.doublePages
          ? PageLayout.singlePage
          : PageLayout.doublePages;
      ref.read(pageLayoutKeyProvider.notifier).update(next);
    }

    final isLandscape = context.width > context.height;
    final wantDouble = pageLayout.showsDoublePages(
      horizontal: scrollDirection == Axis.horizontal,
      landscape: isLandscape,
      trueDualPageSpread: settingsModel.trueDualPageSpread,
    );

    return MeasureSize(
      onChange: (size) {
        // Fires post-layout; guard against a teardown between frame and callback.
        if (!context.mounted) return;
        final current = ref.read(chromeExtentsProvider);
        final next = ChromeExtents(
          topInset: current.topInset,
          bottomInset: size.height,
        );
        ref.read(chromeExtentsProvider.notifier).update(next);
      },
      child: ExcludeFocus(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (useBottomSeekBar) ...[
              // Floats over the page, so keep the whole row out of the insets.
              Padding(
                padding: sideInsets,
                child: Row(
                  children: [
                    Card(
                      shape: CircleBorder(
                        side: BrandColors.of(context).flat
                            ? BorderSide(
                                color: context.theme.colorScheme.outline,
                              )
                            : BorderSide.none,
                      ),
                      elevation: 0,
                      color: readerNavSurface(
                        context.theme.colorScheme,
                        flat: BrandColors.of(context).flat,
                      ),
                      child: IconButton(
                        onPressed: chapterButtons.leading,
                        icon: const Icon(FluentIcons.previous_24_filled),
                      ),
                    ),
                    Expanded(
                      child: BrandPageSeekBar(
                        currentValue: currentIndex,
                        maxValue:
                            totalPageCount ?? chapterPages.chapter.pageCount,
                        onChanged: onChanged,
                        inverted: reverseSeekBar,
                        capsuleColor: readerNavSurface(
                          context.theme.colorScheme,
                          flat: BrandColors.of(context).flat,
                        ),
                      ),
                    ),
                    Card(
                      shape: CircleBorder(
                        side: BrandColors.of(context).flat
                            ? BorderSide(
                                color: context.theme.colorScheme.outline,
                              )
                            : BorderSide.none,
                      ),
                      elevation: 0,
                      color: readerNavSurface(
                        context.theme.colorScheme,
                        flat: BrandColors.of(context).flat,
                      ),
                      child: IconButton(
                        onPressed: chapterButtons.trailing,
                        icon: const Icon(FluentIcons.next_24_filled),
                      ),
                    ),
                  ],
                ),
              ),
              const Gap(8),
            ],
            DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: BrandColors.of(context).flat
                    ? Border(
                        top: BorderSide(
                          color: context.theme.colorScheme.outline,
                        ),
                      )
                    : null,
              ),
              child: Card(
                color: readerNavSurface(
                  context.theme.colorScheme,
                  flat: BrandColors.of(context).flat,
                ),
                elevation: 0,
                shape: const RoundedRectangleBorder(),
                margin: EdgeInsets.zero,
                child: Padding(
                  padding:
                      KEdgeInsets.h16.size +
                      EdgeInsets.only(bottom: systemBottomInset),
                  // Centre the buttons on the screen, not beside a one-sided
                  // inset, as long as they all still fit.
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final actions = <Widget>[
                        IconButton(
                          icon: const Icon(FluentIcons.text_number_list_ltr_24_regular),
                          onPressed: () => _showChapterPicker(
                            context: context,
                            mangaId: chapter.mangaId,
                            currentChapterId: chapter.id,
                            readerScanlatorGroup: readerScanlatorGroup,
                            transVertical: scrollDirection == Axis.vertical,
                          ),
                        ),
                        IconButton(
                          tooltip: context.l10n.readerMode,
                          icon: Icon(_readerModeIcon(resolvedReaderMode)),
                          onPressed: onOpenReaderMode,
                        ),
                        IconButton(
                          tooltip: context.l10n.cropBorders,
                          icon: Icon(
                            cropBorders
                                ? FluentIcons.crop_24_regular
                                : FluentIcons.full_screen_maximize_24_regular,
                          ),
                          onPressed: toggleCropBorders,
                        ),
                        if (isPagedMode && !dualPageSplitPaged)
                          IconButton(
                            tooltip: context.l10n.pageLayout,
                            icon: Icon(_pageLayoutIcon(pageLayout)),
                            onPressed: togglePageLayout,
                          ),
                        if (isPagedMode && wantDouble && !dualPageSplitPaged)
                          IconButton(
                            tooltip: context.l10n.offsetDoublePages,
                            icon: Icon(
                              offsetDoublePages
                                  ? FluentIcons.arrow_swap_24_filled
                                  : FluentIcons.arrow_swap_24_regular,
                            ),
                            onPressed: () => ref
                                .read(
                                  readerSettingsModelProvider(
                                    chapter.mangaId,
                                  ).notifier,
                                )
                                .setOffsetDoublePages(!offsetDoublePages),
                          ),
                        IconButton(
                          tooltip: context.l10n.settings,
                          onPressed: onOpenSettings,
                          icon: const Icon(FluentIcons.settings_24_regular),
                        ),
                      ];
                      return Padding(
                        padding: balancedSideInsets(
                          sideInsets,
                          width: constraints.maxWidth,
                          contentWidth:
                              actions.length * kMinInteractiveDimension,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: actions,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

IconData _readerModeIcon(ReaderMode mode) => switch (mode) {
  ReaderMode.webtoon || ReaderMode.continuousVertical => FluentIcons.globe_24_regular,
  ReaderMode.singleHorizontalLTR ||
  ReaderMode.singleHorizontalRTL ||
  ReaderMode.singleVertical ||
  ReaderMode.continuousHorizontalLTR ||
  ReaderMode.continuousHorizontalRTL => FluentIcons.book_open_24_regular,
  ReaderMode.defaultReader => FluentIcons.book_open_24_regular,
};

IconData _pageLayoutIcon(PageLayout pageLayout) => switch (pageLayout) {
  PageLayout.singlePage => FluentIcons.document_one_page_24_regular,
  PageLayout.doublePages => FluentIcons.book_open_24_regular,
  PageLayout.automatic => FluentIcons.arrow_autofit_content_24_regular,
};

Future<void> _showChapterPicker({
  required BuildContext context,
  required int mangaId,
  required int currentChapterId,
  required String readerScanlatorGroup,
  required bool transVertical,
}) {
  final readerContext = context;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) {
      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.42,
        minChildSize: 0.22,
        maxChildSize: 0.82,
        builder: (context, scrollController) {
          return Material(
            color: context.theme.colorScheme.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(16),
              ),
              side: BrandColors.of(context).flat
                  ? BorderSide(color: context.theme.colorScheme.outline)
                  : BorderSide.none,
            ),
            child: Consumer(
              builder: (context, ref, _) {
                // Keep the open chapter visible even if its scanlator is not
                // selected by the preferred-scanlator filter.
                final chapters = ref.watch(
                  mangaChapterListWithFilterProvider(
                    mangaId: mangaId,
                    keepChapterId: currentChapterId,
                    readerScanlatorGroup: readerScanlatorGroup,
                  ),
                );
                return chapters.showUiWhenData(
                  context,
                  (items) => _ReaderChapterSheet(
                    chapters: items ?? const [],
                    currentChapterId: currentChapterId,
                    mangaId: mangaId,
                    readerContext: readerContext,
                    scrollController: scrollController,
                    transVertical: transVertical,
                    refreshChapters: () async {
                      final reload = ref.refresh(
                        mangaChapterListProvider(mangaId: mangaId).future,
                      );
                      await reload;
                    },
                  ),
                );
              },
            ),
          );
        },
      );
    },
    sheetAnimationStyle: context.motionStyle,
  );
}

class _ReaderChapterSheet extends StatelessWidget {
  const _ReaderChapterSheet({
    required this.chapters,
    required this.currentChapterId,
    required this.mangaId,
    required this.readerContext,
    required this.scrollController,
    required this.transVertical,
    required this.refreshChapters,
  });

  final List<ChapterDto> chapters;
  final int currentChapterId;
  final int mangaId;
  final BuildContext readerContext;
  final ScrollController scrollController;
  final bool transVertical;
  final Future<void> Function() refreshChapters;

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.theme.colorScheme;
    return Column(
      children: [
        Container(
          width: 32,
          height: 4,
          margin: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 12, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              context.l10n.noOfChapters(chapters.length),
              style: context.textTheme.titleMedium,
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            controller: scrollController,
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewPaddingOf(context).bottom + 8,
            ),
            itemCount: chapters.length,
            itemBuilder: (context, index) {
              final chapter = chapters[index];
              final isCurrent = chapter.id == currentChapterId;
              final lastPageRead = chapter.user.lastPageRead
                  .getValueOnNullOrNegative();
              final scanlator = chapter.scanlator.isNotBlank
                  ? chapter.scanlator!
                  : context.l10n.unknownScanlator;
              return ListTile(
                dense: true,
                visualDensity: const VisualDensity(
                  horizontal: -1,
                  vertical: -3,
                ),
                minLeadingWidth: 24,
                minVerticalPadding: 0,
                contentPadding: const EdgeInsets.only(left: 16, right: 8),
                selected: isCurrent,
                selectedTileColor: colorScheme.primaryContainer.withValues(
                  alpha: 0.55,
                ),
                selectedColor: colorScheme.onPrimaryContainer,
                leading: Icon(
                  chapter.user.isRead.ifNull()
                      ? FluentIcons.checkmark_circle_24_regular
                      : FluentIcons.circle_24_regular,
                  size: 20,
                ),
                title: Text(
                  chapter.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  [
                    scanlator,
                    if (lastPageRead > 0) context.l10n.page(lastPageRead + 1),
                  ].join(' • '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.bodySmall,
                ),
                trailing: IconButtonTheme(
                  data: IconButtonThemeData(
                    style: ButtonStyle(
                      minimumSize: const WidgetStatePropertyAll(
                        Size.square(36),
                      ),
                      fixedSize: const WidgetStatePropertyAll(Size.square(36)),
                      padding: const WidgetStatePropertyAll(EdgeInsets.zero),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                  child: SizedBox(
                    width: 80,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        OfflineSaveButton(chapterId: chapter.id),
                        DownloadStatusIcon(
                          updateData: refreshChapters,
                          chapter: chapter,
                          mangaId: mangaId,
                          isDownloaded: chapter.user.isDownloaded.ifNull(),
                        ),
                      ],
                    ),
                  ),
                ),
                onTap: () {
                  Navigator.of(context).pop();
                  if (isCurrent) return;
                  if (!readerContext.mounted) return;
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (!readerContext.mounted) return;
                    ReaderRoute(
                      mangaId: mangaId,
                      chapterId: chapter.id,
                      readerScanlatorGroup: scanlatorGroupOf(chapter),
                      showReaderLayoutAnimation: true,
                      transVertical: transVertical,
                    ).pushReplacement(readerContext);
                  });
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
