// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:infinite_scroll_pagination/infinite_scroll_pagination.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../constants/app_sizes.dart';
import '../../../../constants/enum.dart';
import '../../../../routes/router_config.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/hooks/paging_controller_hook.dart';
import '../../../../utils/motion/reduce_motion.dart';
import '../../../../utils/network/first_screen_load.dart';
import '../../../../widgets/custom_circular_progress_indicator.dart';
import '../../../../widgets/desktop/desktop_page_frame.dart';
import '../../../../widgets/desktop/desktop_top_bar.dart';
import '../../../../widgets/eink_paging/eink_paged_list.dart';
import '../../../../widgets/emoticons.dart';
import '../../../../widgets/inline_retry_row.dart';
import '../../../../widgets/shell/detail_navigation_shell_screen.dart';
import '../../../auth/data/auth_state.dart';
import '../../../library/presentation/library/controller/library_controller.dart';
import '../../../library/presentation/library/controller/library_manga_list.dart';
import '../../../library/presentation/library/widgets/desktop_library_panels.dart';
import '../../../library/presentation/library/widgets/desktop_library_toolbar.dart';
import '../../../offline/data/server_reachability.dart';
import '../../../quick_open/presentation/unified_search/desktop_search_field.dart';
import '../../../quick_open/presentation/unified_search/phone_search_view.dart';
import '../../../quick_open/presentation/unified_search/unified_search_providers.dart';
import '../../../settings/presentation/appearance/widgets/eink_mode/eink_mode_settings.dart';
import '../../../settings/presentation/appearance/widgets/grid_cover_width_slider/grid_cover_width_slider.dart';
import '../../../settings/presentation/library/widgets/persistent_search_bar/persistent_search_bar.dart';
import '../../../settings/presentation/syncyomi/syncyomi_sync.dart';
import '../../data/manga_book/manga_book_repository.dart';
import '../../data/updates/updates_repository.dart';
import '../../domain/chapter/chapter_model.dart';
import '../../domain/chapter/graphql/__generated__/fragment.graphql.dart';
import '../../domain/updates/updates_grouping.dart';
import '../../domain/updates/updates_row_patch.dart';
import '../../widgets/chapter_actions/multi_chapters_actions_bottom_app_bar.dart';
import '../../widgets/update_status_fab.dart';
import '../../widgets/update_status_popup_menu.dart';
import '../manga_details/controller/manga_details_controller.dart';
import '../manga_details/widgets/chapter_selection_header.dart';
import '../reader/controller/reader_controller.dart';
import 'controller/updates_filter_controller.dart';
import 'controller/updates_grouping_controller.dart';
import 'controller/updates_new_chapter_badge.dart';
import 'widgets/chapter_manga_grouped_tile.dart';
import 'widgets/chapter_manga_list_tile.dart';
import 'widgets/updates_filter.dart';
import 'widgets/updates_filter_content.dart';
import 'widgets/updates_grid_card.dart';
import 'widgets/updates_row_actions.dart';

const _kUpdatesCardSubtitleExtent = 22.0;

Widget _dateHeading(BuildContext context, String label, {bool first = false}) {
  final desktop = isOnDesktopPage(context);
  return ListTile(
    contentPadding: desktop
        ? const EdgeInsetsDirectional.fromSTEB(
            16,
            16,
            24,
            8,
          ).onDesktopPageLine(context, top: first)
        : null,
    minTileHeight: desktop ? 0 : null,
    minVerticalPadding: desktop ? 0 : null,
    title: Text(label),
  );
}


Widget _lastUpdatedLine(BuildContext context, String lastUpdated) => Padding(
  padding: const EdgeInsets.symmetric(
    horizontal: 16,
    vertical: 8,
  ).onDesktopPageLine(context, top: true),
  child: Text(
    context.l10n.libraryLastUpdated(int.parse(lastUpdated).toTimeAgo(context)),
    style: context.textTheme.bodyMedium?.copyWith(
      fontStyle: FontStyle.italic,
      color: context.theme.colorScheme.onSurfaceVariant,
    ),
  ),
);

class _UpdatesPagedList extends StatefulWidget {
  const _UpdatesPagedList({
    required this.controller,
    required this.groupingMode,
    required this.displayMode,
    required this.gridWidth,
    required this.fixedColumns,
    required this.selectedChapters,
    required this.selectionAnchor,
    required this.getGeneration,
    required this.screenContext,
    required this.resetList,
    required this.refetchChapter,
    required this.applyPatchedPages,
    required this.lastUpdatedAboveList,
    this.einkMode = false,
    this.einkResetKey,
    this.einkTopBanner,
    this.einkBottomBar,
    this.lastSelectedChapterId,
  });

  final ServerPagingController<ChapterWithMangaDto> controller;
  final UpdatesGroupingMode groupingMode;
  final UpdatesDisplayMode displayMode;
  final double gridWidth;
  final int fixedColumns;
  final ValueNotifier<Map<int, ChapterDto>> selectedChapters;
  final ValueNotifier<int?> selectionAnchor;
  final ValueGetter<int> getGeneration;
  final BuildContext screenContext;
  final VoidCallback resetList;
  final Future<ChapterDto?> Function(int chapterId) refetchChapter;
  final void Function(List<List<ChapterWithMangaDto>> pages) applyPatchedPages;

  final bool lastUpdatedAboveList;
  final bool einkMode;
  final Object? einkResetKey;
  final Widget? einkTopBanner;
  final Widget? einkBottomBar;
  final ValueNotifier<int?>? lastSelectedChapterId;

  @override
  State<_UpdatesPagedList> createState() => _UpdatesPagedListState();
}

class _UpdatesPagedListState extends State<_UpdatesPagedList> {
  // Cache by pages identity, not items (a fresh flattened list), to group once per page set rather than per row.
  List<List<ChapterWithMangaDto>>? _memoPages;
  List<ChapterWithMangaDto>? _memoItems;
  List<UpdatesGroupedEntry>? _memoGroups;
  Map<int, int>? _memoHeadIndex;
  Map<int, int>? _memoGroupFlatIndex;
  Set<int>? _memoHeaderIndices;
  Map<int, UpdatesDaySection>? _memoSections;

  ({
    List<ChapterWithMangaDto> items,
    List<UpdatesGroupedEntry> groups,
    Map<int, int> headIndex,
    Map<int, int> groupFlatIndex,
    Set<int> headerIndices,
    Map<int, UpdatesDaySection> sections,
  })
  _groupingFor(List<List<ChapterWithMangaDto>>? pages) {
    if (_memoPages != null && identical(_memoPages, pages)) {
      return (
        items: _memoItems!,
        groups: _memoGroups!,
        headIndex: _memoHeadIndex!,
        groupFlatIndex: _memoGroupFlatIndex!,
        headerIndices: _memoHeaderIndices!,
        sections: _memoSections!,
      );
    }
    final items = [
      for (final page in pages ?? <List<ChapterWithMangaDto>>[]) ...page,
    ];
    final groups = groupUpdatesForDisplay(items);
    final headIndex = headFlatIndexToDisplayIndex(items, groups);
    final groupFlatIndex = {
      for (final entry in headIndex.entries) entry.value: entry.key,
    };
    final headerIndices = dateHeaderIndices(items);
    final sections = {
      for (final section in groupUpdatesByDay(items, groups))
        section.headerFlatIndex: section,
    };
    _memoPages = pages;
    _memoItems = items;
    _memoGroups = groups;
    _memoHeadIndex = headIndex;
    _memoGroupFlatIndex = groupFlatIndex;
    _memoHeaderIndices = headerIndices;
    _memoSections = sections;
    return (
      items: items,
      groups: groups,
      headIndex: headIndex,
      groupFlatIndex: groupFlatIndex,
      headerIndices: headerIndices,
      sections: sections,
    );
  }

  Future<void> _updatePair(ChapterWithMangaDto item) async {
    final startGeneration = widget.getGeneration();
    final chapter = await widget.refetchChapter(item.id);
    if (chapter == null ||
        !widget.screenContext.mounted ||
        widget.getGeneration() != startGeneration) {
      return;
    }
    final pages = widget.controller.pages ?? <List<ChapterWithMangaDto>>[];
    final nextPages = [
      for (final page in pages)
        [
          for (final row in page)
            row.id != item.id
                ? row
                : row.copyWith(
                    user: row.user.copyWith(
                      isRead: chapter.user.isRead || row.user.isRead,
                      isDownloaded: chapter.user.isDownloaded,
                      lastPageRead: chapter.user.lastPageRead,
                    ),
                  ),
        ],
    ];
    widget.applyPatchedPages(nextPages);
  }

  Future<void> _refreshManga(int mangaId) => _refreshMangas({mangaId});

  Future<void> _refreshMangas(
    Set<int> mangaIds, {
    bool freshWins = false,
  }) async {
    final startGeneration = widget.getGeneration();
    final ids = [
      for (final row in widget.controller.items ?? <ChapterWithMangaDto>[])
        if (mangaIds.contains(row.mangaId)) row.id,
    ];
    final chapters = await fetchChaptersInBatches(
      ids: ids,
      fetch: widget.refetchChapter,
    );
    if (!widget.screenContext.mounted ||
        widget.getGeneration() != startGeneration) {
      return;
    }
    final controller = widget.controller;
    var pages = controller.pages ?? <List<ChapterWithMangaDto>>[];
    for (final mangaId in mangaIds) {
      pages = [
        for (final page in pages)
          patchRowsForManga(
            rows: page,
            mangaId: mangaId,
            chapters: chapters,
            freshWins: freshWins,
          ),
      ];
    }
    widget.applyPatchedPages(pages);
  }

  void _toggleSelect(ChapterDto val) {
    if ((val.id).isNull) return;
    final adding = !widget.selectedChapters.value.containsKey(val.id);
    widget.selectedChapters.value = widget.selectedChapters.value.toggleKey(
      val.id,
      val,
    );
    if (adding) {
      widget.lastSelectedChapterId?.value = val.id;
    } else if (widget.selectedChapters.value.isEmpty) {
      widget.lastSelectedChapterId?.value = null;
    }
  }

  Widget _buildItem(
    BuildContext context,
    PagingState<int, ChapterWithMangaDto> state,
    int flatIndex,
  ) {
    final grouping = _groupingFor(state.pages);
    final items = grouping.items;

    final isGrouped = widget.groupingMode != UpdatesGroupingMode.disabled;

    if (isGrouped) {
      // A missing head index is already rendered in its group, so suppress the row.
      final displayIndex = grouping.headIndex[flatIndex];
      if (displayIndex == null) return const SizedBox.shrink();

      final group = grouping.groups[displayIndex];
      final tile = _buildGroupTile(context, group, items);
      return _wrapWithDateHeader(
        context,
        items,
        flatIndex,
        tile,
        grouping.headerIndices,
      );
    }

    final item = items[flatIndex];
    final tile = ChapterMangaListTile(
      chapterWithMangaDto: item,
      updatePair: () => _updatePair(item),
      refreshManga: () => _refreshManga(item.mangaId),
      refreshRowActions: (mangaIds) =>
          _refreshMangas(mangaIds, freshWins: true),
      isSelected: widget.selectedChapters.value.containsKey(item.id),
      canTapSelect: widget.selectedChapters.value.isNotEmpty,
      toggleSelect: (val) => _toggleSelect(val),
      selectedChapters: widget.selectedChapters,
      selectionAnchor: widget.selectionAnchor,
      orderedChapters: items,
      desktop: context.usesDesktopShell,
    );
    if (context.usesDesktopShell) return tile;
    return _wrapWithDateHeader(
      context,
      items,
      flatIndex,
      tile,
      grouping.headerIndices,
    );
  }

  Widget _buildGroupTile(
    BuildContext context,
    UpdatesGroupedEntry group,
    List<ChapterWithMangaDto> items,
  ) {
    return ChapterMangaGroupedTile(
      head: group.head,
      tail: group.tail,
      updatePairFor: (chapter) =>
          () => _updatePair(chapter),
      refreshManga: () => _refreshManga(group.head.mangaId),
      refreshRowActions: (mangaIds) =>
          _refreshMangas(mangaIds, freshWins: true),
      isSelectedFor: (chapter) =>
          widget.selectedChapters.value.containsKey(chapter.id),
      canTapSelect: widget.selectedChapters.value.isNotEmpty,
      toggleSelect: (val) => _toggleSelect(val),
      selectedChapters: widget.selectedChapters,
      selectionAnchor: widget.selectionAnchor,
      orderedChapters: items,
      desktop: context.usesDesktopShell,
    );
  }

  Widget _buildGridCard(
    BuildContext context,
    UpdatesGroupedEntry group,
    List<ChapterWithMangaDto> items,
  ) => UpdatesGridCard(
      group: group,
      refreshManga: () => _refreshManga(group.head.mangaId),
      refreshRowActions: (mangaIds) =>
          _refreshMangas(mangaIds, freshWins: true),
      isSelectedFor: (chapter) =>
          widget.selectedChapters.value.containsKey(chapter.id),
      canTapSelect: widget.selectedChapters.value.isNotEmpty,
      toggleSelect: (val) => _toggleSelect(val),
      selectedChapters: widget.selectedChapters,
      selectionAnchor: widget.selectionAnchor,
      orderedChapters: items,
    );

  Widget _wrapWithDateHeader(
    BuildContext context,
    List<ChapterWithMangaDto> items,
    int flatIndex,
    Widget tile,
    Set<int> headerIndices,
  ) {
    if (!headerIndices.contains(flatIndex)) return tile;
    final currentDate = int.tryParse(items[flatIndex].fetchedAt);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _dateHeading(
          context,
          currentDate.toDaysAgoFromSeconds(context),
        ),
        tile,
      ],
    );
  }

  Widget _buildEinkView(
    BuildContext context,
    PagingState<int, ChapterWithMangaDto> state,
    VoidCallback fetchNextPage,
  ) {
    final grouping = _groupingFor(state.pages);
    final items = grouping.items;
    final desktop = context.usesDesktopShell;
    final selecting = widget.selectedChapters.value.isNotEmpty;
    final pinId = selecting ? widget.lastSelectedChapterId?.value : null;
    final headerHeight = desktop ? 48.0 : 56.0;
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final rowExtent = 96.0 * math.max(1.0, textScale);
    bool groupContains(UpdatesGroupedEntry group, int id) =>
        group.head.id == id || group.tail.any((c) => c.id == id);

    if (desktop && widget.displayMode == UpdatesDisplayMode.grid) {
      final gridDelegate = mangaCoverUniformGridDelegate(
        widget.gridWidth,
        widget.fixedColumns,
        titleBelow: true,
        extraTitleExtent: _kUpdatesCardSubtitleExtent,
      );
      final gridEntries = <(int?, String?, UpdatesGroupedEntry)>[
        for (final section in grouping.sections.values)
          for (var i = 0; i < section.groups.length; i++)
            (
              section.dayKey,
              i == 0 &&
                      int.tryParse(
                            grouping.items[section.headerFlatIndex].fetchedAt,
                          ) !=
                          null
                  ? int.tryParse(
                      grouping.items[section.headerFlatIndex].fetchedAt,
                    ).toDaysAgoFromSeconds(context)
                  : null,
              section.groups[i],
            ),
      ];
      final rawPin = pinId == null
          ? -1
          : gridEntries.indexWhere((e) => groupContains(e.$3, pinId));
      return EinkPagedList<(int?, String?, UpdatesGroupedEntry)>(
        items: gridEntries,
        hasMore: state.hasNextPage,
        isLoadingMore: state.isLoading,
        loadMoreError: state.error,
        onLoadMore: fetchNextPage,
        resetKey: widget.einkResetKey,
        topBanner: widget.einkTopBanner,
        bottomBar: widget.einkBottomBar,
        pinItemIndex: rawPin >= 0 ? rawPin : null,
        pageBreaksFor: (c, list) {
          final layout = einkGridLayout(gridDelegate, c);
          final cols = layout?.crossAxisCount ?? 1;
          final tileH = layout?.childMainAxisExtent ?? 200.0;
          final gap = layout == null
              ? 0.0
              : math.max(0.0, layout.mainAxisStride - layout.childMainAxisExtent);
          return einkSectionedPageBreaks<(int?, String?, UpdatesGroupedEntry)>(
            items: list,
            maxHeight: c.maxHeight,
            crossAxisCount: cols,
            rowHeight: tileH,
            rowGap: gap,
            sectionKey: (e) => e.$1,
            headerHeightOf: (_, e, startsRun) =>
                startsRun && e.$2 != null ? headerHeight : 0.0,
          );
        },
        pageBuilder: (context, pageEntries, startIndex) {
          final runs = <({String? label, List<UpdatesGroupedEntry> groups})>[];
          for (final entry in pageEntries) {
            if (runs.isEmpty || entry.$2 != null) {
              runs.add((label: entry.$2, groups: [entry.$3]));
            } else {
              runs.last.groups.add(entry.$3);
            }
          }
          return ListView(
            padding: EdgeInsets.zero,
            children: [
              for (var r = 0; r < runs.length; r++) ...[
                if (runs[r].label != null)
                  _dateHeading(
                    context,
                    runs[r].label!,
                    first:
                        startIndex == 0 && r == 0 && !widget.lastUpdatedAboveList,
                  ),
                DesktopBoxBleed.coverGrid(
                  child: GridView.builder(
                    padding: EdgeInsets.zero,
                    primary: false,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: gridDelegate,
                    itemCount: runs[r].groups.length,
                    itemBuilder: (context, index) => _buildGridCard(
                      context,
                      runs[r].groups[index],
                      grouping.items,
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      );
    }

    final isGrouped = widget.groupingMode != UpdatesGroupingMode.disabled;
    if (isGrouped) {
      final groups = grouping.groups;
      final tailRowExtent = 60.0 * math.max(1.0, textScale);
      final rawPin = pinId == null
          ? -1
          : groups.indexWhere((g) => groupContains(g, pinId));
      return EinkPagedList<UpdatesGroupedEntry>(
        items: groups,
        hasMore: state.hasNextPage,
        isLoadingMore: state.isLoading,
        loadMoreError: state.error,
        onLoadMore: fetchNextPage,
        resetKey: widget.einkResetKey,
        topBanner: widget.einkTopBanner,
        bottomBar: widget.einkBottomBar,
        pinItemIndex: rawPin >= 0 ? rawPin : null,
        pageBreaksFor: (c, list) => einkSectionedPageBreaks<UpdatesGroupedEntry>(
          items: list,
          maxHeight: c.maxHeight,
          crossAxisCount: 1,
          rowHeight: rowExtent,
          sectionKey: (g) => g.head.id,
          headerHeightOf: (i, _, _) {
            final flat = grouping.groupFlatIndex[i];
            return flat != null && grouping.headerIndices.contains(flat)
                ? headerHeight
                : 0.0;
          },
          rowHeightOf: widget.groupingMode == UpdatesGroupingMode.expanded
              ? (g) => rowExtent + g.tail.length * tailRowExtent
              : null,
        ),
        pageBuilder: (context, pageGroups, startIndex) => ListView.builder(
          padding: EdgeInsets.zero,
          itemCount: pageGroups.length,
          itemBuilder: (context, index) {
            final groupIndex = startIndex + index;
            final group = pageGroups[index];
            final tile = _buildGroupTile(context, group, grouping.items);
            final flatIndex = grouping.groupFlatIndex[groupIndex];
            if (flatIndex == null ||
                !grouping.headerIndices.contains(flatIndex)) {
              return tile;
            }
            final label = int.tryParse(grouping.items[flatIndex].fetchedAt)
                .toDaysAgoFromSeconds(context);
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _dateHeading(
                  context,
                  label,
                  first: flatIndex == 0 && !widget.lastUpdatedAboveList,
                ),
                tile,
              ],
            );
          },
        ),
      );
    }

    final rawPin = pinId == null ? -1 : items.indexWhere((c) => c.id == pinId);
    return EinkPagedList<ChapterWithMangaDto>(
      items: items,
      hasMore: state.hasNextPage,
      isLoadingMore: state.isLoading,
      loadMoreError: state.error,
      onLoadMore: fetchNextPage,
      resetKey: widget.einkResetKey,
      topBanner: widget.einkTopBanner,
      bottomBar: widget.einkBottomBar,
      pinItemIndex: rawPin >= 0 ? rawPin : null,
      pageBreaksFor: (c, list) => einkSectionedPageBreaks<ChapterWithMangaDto>(
        items: list,
        maxHeight: c.maxHeight,
        crossAxisCount: 1,
        rowHeight: rowExtent,
        sectionKey: (c) => c.id,
        headerHeightOf: (i, _, _) =>
            grouping.headerIndices.contains(i) ? headerHeight : 0.0,
      ),
      pageBuilder: (context, pageItems, startIndex) => ListView.builder(
        padding: EdgeInsets.zero,
        itemCount: pageItems.length,
        itemBuilder: (context, index) {
          final flatIndex = startIndex + index;
          final tile = _buildItem(context, state, flatIndex);
          if (!desktop || !grouping.headerIndices.contains(flatIndex)) {
            return tile;
          }
          final label = int.tryParse(items[flatIndex].fetchedAt)
              .toDaysAgoFromSeconds(context);
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _dateHeading(
                context,
                label,
                first: flatIndex == 0 && !widget.lastUpdatedAboveList,
              ),
              tile,
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.einkMode) {
      return EinkPagingShell<ChapterWithMangaDto>(
        controller: widget.controller,
        extractItems: (state) => _groupingFor(state.pages).items,
        emptyTitle: context.l10n.noUpdatesFound,
        onRefresh: widget.resetList,
        builder: (context, state, _, fetchNextPage) =>
            _buildEinkView(context, state, fetchNextPage),
      );
    }
    return PagingListener(
      controller: widget.controller,
      builder: (context, state, fetchNextPage) {
        final delegate = PagedChildBuilderDelegate<ChapterWithMangaDto>(
          firstPageProgressIndicatorBuilder: (context) =>
              const CenterTsumiruShimmerIndicator(),
          newPageProgressIndicatorBuilder: (context) => Row(
            children: [
              if (isOnDesktopPage(context))
                const SizedBox(width: kListTilePadding),
              SizedBox(
                height: 80,
                width: 80,
                child: ClipRRect(
                  borderRadius: KBorderRadius.r8.radius,
                  child: const TsumiruShimmerIndicator(),
                ),
              ),
            ],
          ),
          newPageErrorIndicatorBuilder: (context) => InlineRetryRow(
            message: state.error.toString(),
            onRetry: fetchNextPage,
          ),
          firstPageErrorIndicatorBuilder: (context) => Emoticons(
            title: state.error.toString(),
            button: TextButton(
              onPressed: widget.resetList,
              child: Text(context.l10n.retry),
            ),
          ),
          noItemsFoundIndicatorBuilder: (context) => Emoticons(
            title: context.l10n.noUpdatesFound,
            button: TextButton(
              onPressed: widget.resetList,
              child: Text(context.l10n.refresh),
            ),
          ),
          itemBuilder: (context, _, index) => _buildItem(context, state, index),
        );
        if (!context.usesDesktopShell) {
          return PagedSliverList(
            state: state,
            fetchNextPage: fetchNextPage,
            builderDelegate: delegate,
          );
        }
        Widget desktopListing(
          BuildContext context,
          IndexedWidgetBuilder _,
          int itemCount,
          WidgetBuilder? indicatorBuilder,
        ) {
          final grouping = _groupingFor(state.pages);
          final footer = SliverLayoutBuilder(
            builder: (context, constraints) {
              if (constraints.remainingCacheExtent > 0 &&
                  state.hasNextPage &&
                  !state.isLoading &&
                  state.error == null) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && widget.controller.value == state) {
                    fetchNextPage();
                  }
                });
              }
              return SliverToBoxAdapter(
                child: indicatorBuilder?.call(context),
              );
            },
          );
          return SliverLayoutBuilder(
            builder: (context, constraints) {
              final builders = <WidgetBuilder>[];
              void addHeading(int flatIndex) {
                final first = flatIndex == 0 && !widget.lastUpdatedAboveList;
                final label = int.tryParse(grouping.items[flatIndex].fetchedAt)
                    .toDaysAgoFromSeconds(context);
                builders.add(
                  (context) => _dateHeading(context, label, first: first),
                );
              }

              if (widget.displayMode == UpdatesDisplayMode.grid) {
                final gridDelegate = mangaCoverUniformGridDelegate(
                  widget.gridWidth,
                  widget.fixedColumns,
                  titleBelow: true,
                  extraTitleExtent: _kUpdatesCardSubtitleExtent,
                );
                final bleed = isOnDesktopPage(context)
                    ? kMangaCoverCardInset / 2
                    : 0.0;
                final layout = gridDelegate.getLayout(
                  constraints.copyWith(
                    crossAxisExtent: constraints.crossAxisExtent + bleed * 2,
                  ),
                ) as SliverGridRegularTileLayout;
                for (final section in grouping.sections.values) {
                  if (int.tryParse(
                        grouping.items[section.headerFlatIndex].fetchedAt,
                      ) !=
                      null) {
                    addHeading(section.headerFlatIndex);
                  }
                  for (
                    var start = 0;
                    start < section.groups.length;
                    start += layout.crossAxisCount
                  ) {
                    final rowStart = start;
                    final count = (section.groups.length - start).clamp(
                      0,
                      layout.crossAxisCount,
                    );
                    final first = start == 0;
                    final gap = start + count < section.groups.length
                        ? layout.mainAxisStride - layout.childMainAxisExtent
                        : 0.0;
                    builders.add(
                      (context) => DesktopBoxBleed.coverGrid(
                        child: Padding(
                          padding: EdgeInsets.only(
                            top: first ? 0 : bleed,
                            bottom: gap,
                          ),
                          child: GridView.builder(
                            padding: EdgeInsets.zero,
                            primary: false,
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate: gridDelegate,
                            itemCount: count,
                            itemBuilder: (context, index) => _buildGridCard(
                              context,
                              section.groups[rowStart + index],
                              grouping.items,
                            ),
                          ),
                        ),
                      ),
                    );
                  }
                }
              } else {
                final grouped =
                    widget.groupingMode != UpdatesGroupingMode.disabled;
                final indices = grouped
                    ? grouping.headIndex.keys
                    : Iterable<int>.generate(itemCount);
                for (final flatIndex in indices) {
                  if (grouping.headerIndices.contains(flatIndex)) {
                    addHeading(flatIndex);
                  }
                  if (grouped) {
                    final group = grouping.groups[grouping.headIndex[flatIndex]!];
                    builders.add(
                      (context) =>
                          _buildGroupTile(context, group, grouping.items),
                    );
                  } else {
                    builders.add(
                      (context) => _buildItem(context, state, flatIndex),
                    );
                  }
                }
              }
              return SliverMainAxisGroup(
                slivers: [
                  SliverList.builder(
                    itemCount: builders.length,
                    itemBuilder: (context, index) => builders[index](context),
                  ),
                  footer,
                ],
              );
            },
          );
        }
        return PagedLayoutBuilder<int, ChapterWithMangaDto>(
          state: state,
          fetchNextPage: fetchNextPage,
          builderDelegate: delegate,
          layoutProtocol: PagedLayoutProtocol.sliver,
          completedListingBuilder: desktopListing,
          loadingListingBuilder: desktopListing,
          errorListingBuilder: desktopListing,
        );
      },
    );
  }
}


/// Hold the autoDispose provider during refresh so an unobserved request cannot tear down mid-fetch.
Future<ChapterDto?> refetchChapter(WidgetRef ref, int chapterId) async {
  final provider = chapterProvider(chapterId: chapterId);
  final keepAlive = ref.listenManual(provider, (_, _) {});
  try {
    return await ref.refresh(provider.future);
  } finally {
    keepAlive.close();
  }
}

/// Stops before the first known ID; boundaryFound lets callers stop fetching older pages.
({List<ChapterWithMangaDto> items, bool boundaryFound})
extractNewUpdatesFromPage(
  List<ChapterWithMangaDto> nodes,
  Set<int> existingIds,
) {
  final knownIndex = nodes.indexWhere((c) => existingIds.contains(c.id));
  if (knownIndex >= 0) {
    return (items: nodes.take(knownIndex).toList(), boundaryFound: true);
  }
  return (items: nodes.toList(), boundaryFound: false);
}

class UpdatesScreen extends HookConsumerWidget {
  const UpdatesScreen({super.key, this.markSeenOnLifecycle = false});

  final bool markSeenOnLifecycle;

  // Drop replies after a refresh/filter reset so results from different lists cannot interleave.
  Future<ServerPage<ChapterWithMangaDto>> _fetchPage(
    UpdatesRepository repository,
    int pageKey,
    BuildContext context,
    WidgetRef ref,
    ObjectRef<int> nextOffset,
    ObjectRef<int> offsetAdjustSeq,
    ObjectRef<int> generation,
    Set<int> existingIds,
  ) async {
    if (!context.mounted) {
      return (items: <ChapterWithMangaDto>[], hasNextPage: false);
    }
    final gen = generation.value;
    final firstScreen = ref.read(firstScreenLoadProvider);
    final initial = ref.read(updatesFilterProvider);
    // Category ids resolve against the library list; wait so the first request is not unresolved.
    if (initial.categoriesInclude.values.isNotEmpty ||
        initial.categoriesExclude.values.isNotEmpty) {
      await ref.read(libraryMangaListProvider.future);
    }
    if (!context.mounted || generation.value != gen) {
      return (items: <ChapterWithMangaDto>[], hasNextPage: false);
    }
    var offset = pageKey == 0 ? 0 : nextOffset.value;
    while (true) {
      final shiftBefore = offsetAdjustSeq.value;
      final revBefore =
          ref.read(confirmedChapterReadUpdatesProvider).lastOrNull?.revision ??
          0;
      final activeFilter = ref.read(updatesFilterProvider);
      final page = await repository.getVisibleUpdatesPage(
        offset: offset,
        filter: activeFilter,
      );
      // Counts even if a notification tap already left this screen.
      if (page != null) firstScreen.answered(StartScreen.updates);
      if (!context.mounted || generation.value != gen || page == null) {
        return (items: <ChapterWithMangaDto>[], hasNextPage: false);
      }
      var incomingPages = [page.nodes];
      for (final event in ref.read(confirmedChapterReadUpdatesProvider)) {
        if (event.revision <= revBefore) continue;
        final patched = patchPagesForReadUpdate(
          pages: incomingPages,
          chapters: event.chapters,
        );
        if (patched.changed) incomingPages = patched.pages;
      }
      final incomingDelta = updatesFilterOffsetDelta(
        [page.nodes],
        incomingPages,
        activeFilter,
      );
      final concurrentShift = offsetAdjustSeq.value - shiftBefore;
      nextOffset.value = math.max(
        0,
        page.nextOffset + concurrentShift + incomingDelta,
      );
      final nodes = incomingPages.first;
      final items = existingIds.isEmpty
          ? nodes
          : nodes.where((item) => !existingIds.contains(item.id)).toList();
      if (items.isNotEmpty || !page.hasNextPage || page.nextOffset <= offset) {
        return (
          items: items,
          hasNextPage: page.hasNextPage && page.nextOffset > offset,
        );
      }
      offset = nextOffset.value;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Use the screen context after awaits; row contexts can be recycled during scroll.
    final screenContext = context;
    ref.watch(updatesRepositoryProvider);
    final lastUpdated = ref.watch(libraryLastUpdatedProvider).value;
    final selectedChapters = useState<Map<int, ChapterDto>>({});
    final selectionAnchor = useState<int?>(null);
    final lastSelectedChapterId = useState<int?>(null);
    final refreshEpoch = useState(0);
    final einkMode = ref.watch(eInkModeProvider).ifNull();
    final filter = ref.watch(updatesFilterProvider);
    final hasActiveFilters = ref.watch(updatesHasActiveFiltersProvider);
    final groupingMode =
        ref.watch(updatesGroupingModeProvider) ?? UpdatesGroupingMode.collapsed;
    final displayMode =
        ref.watch(updatesDisplayModeProvider) ?? UpdatesDisplayMode.grid;
    final gridWidth =
        ref.watch(gridMinWidthProvider) ?? defaultGridCoverMinWidth(context);
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final fixedColumns =
        (isLandscape
            ? ref.watch(libraryLandscapeColumnsProvider)
            : ref.watch(libraryPortraitColumnsProvider)) ??
        0;
    final phone = context.windowSizeClass == WindowSizeClass.compact;
    final persistentBox =
        phone && ref.watch(libraryPersistentSearchBarProvider).ifNull();
    // The fetcher is captured once; read current filters through a holder to avoid stale closures.
    final latestFilter = useRef(filter);
    latestFilter.value = filter;
    // List resets invalidate replies from earlier generations.
    final generation = useRef(0);
    final nextOffset = useRef(0);
    final offsetAdjustSeq = useRef(0);
    final lastAppliedReadRevision = useRef(
      ref.read(confirmedChapterReadUpdatesProvider).lastOrNull?.revision ?? 0,
    );
    final existingIdsRef = useRef<Set<int> Function()>(() => const {});
    final controller = useServerPagingController<ChapterWithMangaDto>(
      firstPageKey: 0,
      // Read the repository per request because endpoint switches dispose the captured client.
      fetchPage: (pageKey) => _fetchPage(
        ref.read(updatesRepositoryProvider),
        pageKey,
        screenContext,
        ref,
        nextOffset,
        offsetAdjustSeq,
        generation,
        pageKey == 0 ? const {} : existingIdsRef.value(),
      ),
    );
    existingIdsRef.value = () => {
      for (final item in controller.items ?? <ChapterWithMangaDto>[]) item.id,
    };
    final resetList = useCallback(() {
      generation.value++;
      nextOffset.value = 0;
      offsetAdjustSeq.value = 0;
      lastAppliedReadRevision.value =
          ref.read(confirmedChapterReadUpdatesProvider).lastOrNull?.revision ??
          0;
      refreshEpoch.value++;
      selectedChapters.value = ({});
      selectionAnchor.value = null;
      lastSelectedChapterId.value = null;
      controller.refresh();
    }, []);
    void applyPatchedPages(List<List<ChapterWithMangaDto>> nextPages) {
      final before = controller.pages ?? const <List<ChapterWithMangaDto>>[];
      final delta = updatesFilterOffsetDelta(
        before,
        nextPages,
        latestFilter.value,
      );
      if (delta != 0) {
        nextOffset.value = math.max(0, nextOffset.value + delta);
        offsetAdjustSeq.value += delta;
      }
      controller.value = controller.value.copyWith(pages: nextPages);
    }
    ref.listen(confirmedChapterReadUpdatesProvider, (_, events) {
      if (events.isEmpty || !screenContext.mounted) return;
      final pages = controller.pages;
      if (pages == null || pages.isEmpty) {
        lastAppliedReadRevision.value = events.last.revision;
        return;
      }
      var currentPages = pages;
      var changed = false;
      for (final event in events) {
        if (event.revision <= lastAppliedReadRevision.value) continue;
        lastAppliedReadRevision.value = event.revision;
        final patched = patchPagesForReadUpdate(
          pages: currentPages,
          chapters: event.chapters,
        );
        if (patched.changed) {
          currentPages = patched.pages;
          changed = true;
        }
      }
      if (changed) applyPatchedPages(currentPages);
    });
    // Custom covers arrive through meta the cached rows were fetched without.
    final coverRevision = ref.watch(customCoverRevisionProvider);
    final isCoverRevisionMount = useRef(true);
    useEffect(() {
      if (isCoverRevisionMount.value) {
        isCoverRevisionMount.value = false;
        return null;
      }
      resetList();
      return null;
    }, [coverRevision]);
    // Use the running-only socket to detect completion; prepend new rows without losing scroll position.
    final lastRunningUpdates = useRef<bool>(false);
    Future<void> liveUpdate() async {
      final gen = generation.value;
      final existingIds = {
        for (final item in controller.items ?? <ChapterWithMangaDto>[]) item.id,
      };
      if (existingIds.isEmpty) {
        if (controller.isLoading ||
            (controller.pages == null && controller.error == null)) {
          return;
        }
        resetList();
        return;
      }
      final newItems = <ChapterWithMangaDto>[];
      // Cap at three pages; larger backlogs reset instead of prepending many stale entries.
      const maxPages = 3;
      var offset = 0;
      for (var pageNo = 0; pageNo < maxPages; pageNo++) {
        final snapshot = await AsyncValue.guard(
          () => ref
              .read(updatesRepositoryProvider)
              .getVisibleUpdatesPage(
                offset: offset,
                filter: latestFilter.value,
              ),
        );
        if (generation.value != gen || !screenContext.mounted) return;
        final page = snapshot.asData?.value;
        if (page == null) return;
        final result = extractNewUpdatesFromPage(page.nodes, existingIds);
        newItems.addAll(result.items);
        if (result.boundaryFound) break;
        if (!page.hasNextPage) break;
        offset = page.nextOffset;
        if (pageNo == maxPages - 1) {
          resetList();
          return;
        }
      }
      if (newItems.isEmpty || !screenContext.mounted) return;
      // Prepend within the first page to preserve page keys and the next fetch key.
      final pages = controller.pages;
      if (pages == null || pages.isEmpty) return;
      nextOffset.value += newItems.length;
      controller.value = controller.value.copyWith(
        pages: [
          [...newItems, ...pages.first],
          ...pages.skip(1),
        ],
      );
    }

    ref.listen(updateRunningSocketProvider, (_, next) {
      final running = next.value;
      if (running == null) return;
      if (lastRunningUpdates.value && !running) {
        liveUpdate();
      }
      lastRunningUpdates.value = running;
    });
    // Refresh an already-mounted Updates tab on entry so clearing the badge never hides new rows.
    ref.listen(updatesTabSelectedProvider, (previous, next) {
      if (previous == false && next) {
        if (!ref.read(viewOfflineNowProvider) &&
            !ref.read(serverUnreachableProvider) &&
            !ref.read(needsReauthProvider)) {
          liveUpdate();
        }
      }
    });
    final backgroundedAt = useRef<DateTime?>(null);
    useOnAppLifecycleStateChange((_, current) {
      if (current == AppLifecycleState.paused ||
          current == AppLifecycleState.hidden) {
        backgroundedAt.value ??= DateTime.now();
        return;
      }
      if (current != AppLifecycleState.resumed) return;
      final since = backgroundedAt.value;
      backgroundedAt.value = null;
      if ((markSeenOnLifecycle || ref.read(updatesTabSelectedProvider)) &&
          shouldRefreshLibraryOnResume(
            backgroundedAt: since,
            now: DateTime.now(),
            offline:
                ref.read(viewOfflineNowProvider) ||
                ref.read(serverUnreachableProvider),
            needsReauth: ref.read(needsReauthProvider),
          )) {
        liveUpdate();
      }
    });
    useEffect(() {
      if (!markSeenOnLifecycle) return null;
      final container = ProviderScope.containerOf(screenContext, listen: false);
      Future.microtask(() {
        if (screenContext.mounted) {
          container.read(updatesTabSelectedProvider.notifier).set(true);
        }
      });
      return () {
        Future.microtask(() async {
          try {
            if (!container.read(viewOfflineNowProvider) &&
                !container.read(serverUnreachableProvider) &&
                !container.read(needsReauthProvider) &&
                !(container.read(updateRunningSocketProvider).value ?? false)) {
              await container
                  .read(newChapterBadgeRepositoryProvider)
                  .markSeen()
                  .catchError((_) {});
            }
            container.read(updatesTabSelectedProvider.notifier).set(false);
          } catch (_) {}
        });
      };
    }, [markSeenOnLifecycle]);
    // Skip the mount run to avoid fetching page zero twice; later server-side filter changes reset all pages.
    final isFilterMount = useRef(true);
    useEffect(() {
      if (isFilterMount.value) {
        isFilterMount.value = false;
        return null;
      }
      resetList();
      return null;
    }, [filter]);
    final selecting = selectedChapters.value.isNotEmpty;
    useEffect(() {
      if (!selecting) lastSelectedChapterId.value = null;
      return null;
    }, [selecting]);
    final desktop = context.usesDesktopShell;
    final topBar = showsMergedTopBar(context);
    final pageScope = useMemoized(FocusScopeNode.new);
    useEffect(() => pageScope.dispose, [pageScope]);
    final wasSelecting = usePrevious(selecting);
    useEffect(() {
      if (!desktop) return null;
      if (selecting && wasSelecting != true) pageScope.requestFocus();
      if (!selecting && wasSelecting == true) selectionAnchor.value = null;
      return null;
    }, [selecting]);
    void clearSelection() {
      selectedChapters.value = ({});
      selectionAnchor.value = null;
      lastSelectedChapterId.value = null;
    }

    final closeSelection = IconButton(
      onPressed: clearSelection,
      icon: const Icon(FluentIcons.dismiss_24_regular),
    );
    final selectionTitle = Text(
      context.l10n.numSelected(selectedChapters.value.length),
    );
    final search = DesktopSearchField(
      query: ref.watch(unifiedSearchQueryProvider),
      onChanged: (value) =>
          ref.read(unifiedSearchQueryProvider.notifier).state = value,
      onNavigate: () =>
          ref.read(unifiedSearchQueryProvider.notifier).state = '',
    );
    final scheme = context.theme.colorScheme;
    final filterButtonKey = useMemoized(GlobalKey.new);
    final displayButtonKey = useMemoized(GlobalKey.new);
    final selectionMoreButtonKey = useMemoized(GlobalKey.new);
    final filterFocus = useMemoized(FocusNode.new);
    final displayFocus = useMemoized(FocusNode.new);
    useEffect(() {
      return () {
        filterFocus.dispose();
        displayFocus.dispose();
      };
    }, [filterFocus, displayFocus]);
    DesktopToolbarBox buildFilterBox(bool compact) => DesktopToolbarBox(
      key: filterButtonKey,
      borderColor: hasActiveFilters ? scheme.primary : null,
      child: InkWell(
        focusNode: filterFocus,
        onTap: () => showAnchoredPanel(
          context: context,
          buttonKey: filterButtonKey,
          focusNode: filterFocus,
          panelWidth: 400,
          child: const UpdatesFilterPanel(),
        ),
        child: Padding(
          padding: compact
              ? const EdgeInsets.all(9)
              : const EdgeInsets.only(left: 12, right: 6),
          child: Row(
            spacing: 8,
            children: [
              const Icon(FluentIcons.filter_24_regular, size: 20),
              if (!compact) Text(context.l10n.filter),
              if (!compact)
                const Icon(FluentIcons.caret_down_24_filled, size: 20),
            ],
          ),
        ),
      ),
    );
    DesktopToolbarBox buildDisplayBox(bool compact) => DesktopToolbarBox(
      key: displayButtonKey,
      child: Tooltip(
        message: context.l10n.display,
        child: InkWell(
          focusNode: displayFocus,
          onTap: () => showAnchoredPanel(
            context: context,
            buttonKey: displayButtonKey,
            focusNode: displayFocus,
            panelWidth: 400,
            child: const UpdatesDisplayPanel(),
          ),
          child: Padding(
            padding: compact
                ? const EdgeInsets.all(9)
                : const EdgeInsets.only(left: 10, right: 6),
            child: Row(
              spacing: 2,
              children: [
                const Icon(FluentIcons.grid_24_regular, size: 20),
                if (!compact)
                  const Icon(FluentIcons.caret_down_24_filled, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
    final updateState = updateStatusOf(
      ref.watch(updateProgressSocketProvider),
      context.l10n.update,
    );
    DesktopToolbarBox buildUpdateBox(bool compact) => DesktopToolbarBox(
      borderColor: updateState.running ? scheme.primary : null,
      child: InkWell(
        onTap: () => toggleLibraryUpdate(ref, updateState.running),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: compact
              ? Icon(
                  updateState.running
                      ? FluentIcons.stop_24_regular
                      : FluentIcons.arrow_clockwise_24_regular,
                  size: 20,
                )
              : Row(
                  spacing: 8,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      updateState.running
                          ? FluentIcons.stop_24_regular
                          : FluentIcons.arrow_clockwise_24_regular,
                      size: 20,
                    ),
                    Text(updateState.label),
                  ],
                ),
        ),
      ),
    );
    DesktopToolbarBox buildUpcomingBox(bool compact) => DesktopToolbarBox(
      child: InkWell(
        onTap: () => const UpcomingRoute().push(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: compact
              ? const Icon(FluentIcons.calendar_month_24_regular, size: 20)
              : Row(
                  spacing: 8,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      FluentIcons.calendar_month_24_regular,
                      size: 20,
                    ),
                    Text(context.l10n.upcoming),
                  ],
                ),
        ),
      ),
    );
    List<Widget> desktopActions(bool compact) => [
      if (compact)
        Tooltip(message: updateState.label, child: buildUpdateBox(true))
      else
        buildUpdateBox(false),
      if (compact)
        Tooltip(
          message: context.l10n.upcoming,
          child: buildUpcomingBox(true),
        )
      else
        buildUpcomingBox(false),
      if (compact)
        Tooltip(message: context.l10n.filter, child: buildFilterBox(true))
      else
        buildFilterBox(false),
      buildDisplayBox(compact),
      if (einkMode)
        IconTheme.merge(
          data: const IconThemeData(size: 20),
          child: IconButton(
            tooltip: context.l10n.refresh,
            icon: const Icon(FluentIcons.arrow_clockwise_24_regular),
            onPressed: resetList,
          ),
        ),
      IconTheme.merge(
        data: const IconThemeData(size: 20),
        child: SyncYomiSyncButton(onSynced: resetList),
      ),
      IconTheme.merge(
        data: const IconThemeData(size: 20),
        child: const UpdateStatusPopupMenu(),
      ),
    ];
    final actions = <Widget>[
      if (phone && !persistentBox)
        const PhoneSearchEntry(origin: PhoneSearchOrigin.plain),
      if (desktop) ...desktopActions(false) else ...[
        if (einkMode)
          IconButton(
            tooltip: context.l10n.refresh,
            icon: const Icon(FluentIcons.arrow_clockwise_24_regular),
            onPressed: resetList,
          ),
        SyncYomiSyncButton(onSynced: resetList),
        IconButton(
          icon: const Icon(FluentIcons.filter_24_regular),
          tooltip: context.l10n.filter,
          color: hasActiveFilters ? scheme.primary : null,
          onPressed: () => showModalBottomSheet(
            context: context,
            isScrollControlled: true,
            shape: context.theme.bottomSheetTheme.shape ??
                RoundedRectangleBorder(
                  borderRadius: KBorderRadius.rT16.radius,
                ),
            clipBehavior: Clip.hardEdge,
            builder: (_) => const UpdatesFilterSheet(),
            sheetAnimationStyle: context.motionStyle,
          ),
        ),
        IconButton(
          icon: const Icon(FluentIcons.calendar_month_24_regular),
          tooltip: context.l10n.upcoming,
          onPressed: () => const UpcomingRoute().push(context),
        ),
        const UpdateStatusPopupMenu(),
      ],
    ];
    final selectionHeader = selecting && desktop
        ? ListenableBuilder(
            listenable: controller,
            builder: (context, _) {
              final loadedChapters = controller.items ?? const <ChapterDto>[];
              return ChapterSelectionHeader(
                selected: selectedChapters.value.values.toList(),
                ordered: loadedChapters,
                bulk: loadedChapters,
                anchorId: selectionAnchor.value,
                desktop: true,
                seriesUrl: null,
                moreButtonKey: selectionMoreButtonKey,
                onClear: clearSelection,
                onSelectAll: () => selectedChapters.value = {
                  for (final c in loadedChapters) c.id: c,
                },
                loadSeriesChapters: (mangaId) =>
                    loadSeriesChapters(ref, mangaId),
                refresh: (online) async => resetList(),
                onSelect: (next, anchorId) {
                  selectedChapters.value = next;
                  selectionAnchor.value = anchorId;
                },
              );
            },
          )
        : null;
    final showLastUpdated =
        lastUpdated != null &&
        !(desktop && selecting) &&
        (int.tryParse(lastUpdated) ?? 0) > 0;
    final selectionBar = selecting && !desktop
        ? MultiChaptersActionsBottomAppBar(
            selectedChapters: selectedChapters,
            afterOptionSelected: () async => resetList(),
          )
        : null;
    final scaffold = Scaffold(
      floatingActionButton: selecting || desktop
          ? null
          : const UpdateStatusFab(),
      floatingActionButtonLocation: einkMode && !selecting && !desktop
          ? kEinkAboveFooterFabLocation
          : null,
      appBar: selecting && !desktop
          ? (topBar
                ? null
                : AppBar(leading: closeSelection, title: selectionTitle))
          : topBar
          ? null
          : AppBar(
              leading: detailNavigationBackButton(context),
              title: context.usesDesktopShell
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: search,
                      ),
                    )
                  : Text(context.l10n.updates),
              bottom: persistentBox
                  ? const PhoneSearchBoxBottom(origin: PhoneSearchOrigin.plain)
                  : null,
              actions: actions,
            ),
      bottomSheet: einkMode ? null : selectionBar,
      body: Column(
        children: [
          ?selectionHeader,
          Expanded(
            child: einkMode
                ? _UpdatesPagedList(
                    controller: controller,
                    groupingMode: groupingMode,
                    displayMode: displayMode,
                    gridWidth: gridWidth,
                    fixedColumns: fixedColumns,
                    selectedChapters: selectedChapters,
                    selectionAnchor: selectionAnchor,
                    getGeneration: () => generation.value,
                    screenContext: screenContext,
                    resetList: resetList,
                    refetchChapter: (id) => refetchChapter(ref, id),
                    applyPatchedPages: applyPatchedPages,
                    lastUpdatedAboveList: showLastUpdated,
                    einkMode: true,
                    einkResetKey: Object.hash(
                      filter,
                      groupingMode,
                      displayMode,
                      refreshEpoch.value,
                    ),
                    einkTopBanner: showLastUpdated
                        ? _lastUpdatedLine(context, lastUpdated)
                        : null,
                    einkBottomBar: selectionBar,
                    lastSelectedChapterId: lastSelectedChapterId,
                  )
                : RefreshIndicator(
                    onRefresh: () async => resetList(),
                    child: CustomScrollView(
                      slivers: [
                        if (showLastUpdated)
                          SliverToBoxAdapter(
                            child: _lastUpdatedLine(context, lastUpdated),
                          ),
                        _UpdatesPagedList(
                          controller: controller,
                          groupingMode: groupingMode,
                          displayMode: displayMode,
                          gridWidth: gridWidth,
                          fixedColumns: fixedColumns,
                          selectedChapters: selectedChapters,
                          selectionAnchor: selectionAnchor,
                          getGeneration: () => generation.value,
                          screenContext: screenContext,
                          resetList: resetList,
                          refetchChapter: (id) => refetchChapter(ref, id),
                          applyPatchedPages: applyPatchedPages,
                          lastUpdatedAboveList: showLastUpdated,
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
    Widget content = scaffold;
    if (desktop) {
      content = FocusScope(
        node: pageScope,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape &&
              selecting) {
            clearSelection();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: content,
      );
    }
    if (!topBar) return content;
    if (selecting && !desktop) {
      return TopBarSlot(
        slotKey: 'selection',
        content: DesktopTitleSlot(
          leading: closeSelection,
          title: selectionTitle,
        ),
        minWidth: titleTopBarSlotMinWidth(0),
        child: content,
      );
    }
    return TopBarSlot(
      content: LayoutBuilder(
        builder: (context, constraints) {
          final compact = updatesToolbarIsCompact(
            context,
            constraints,
            updateLabel: updateState.label,
            upcomingLabel: context.l10n.upcoming,
            filterLabel: context.l10n.filter,
          );
          return desktopToolbarRow(
            search: search,
            actions: desktopActions(compact),
            spacedActionCount: 4,
            gap: compact ? 4 : kDesktopTopBarGap,
          );
        },
      ),
      minWidth: updatesTopBarSlotMinWidth(),
      preferredWidth: updatesTopBarSlotPreferredWidth(
        context,
        updateLabel: updateState.label,
        upcomingLabel: context.l10n.upcoming,
        filterLabel: context.l10n.filter,
      ),
      child: content,
    );
  }
}
