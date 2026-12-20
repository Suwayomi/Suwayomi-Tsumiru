// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../constants/app_sizes.dart';
import '../../../../../constants/db_keys.dart';
import '../../../../../constants/enum.dart';
import '../../../../../routes/router_config.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../widgets/desktop/desktop_page_frame.dart';
import '../../../../../widgets/eink_paging/eink_paged_list.dart';
import '../../../../../widgets/manga_cover/grid/manga_cover_grid_tile.dart';
import '../../../../../widgets/manga_cover/list/manga_cover_descriptive_list_tile.dart';
import '../../../../../widgets/manga_cover/list/manga_cover_list_tile.dart';
import '../../../../../widgets/manga_cover/providers/manga_cover_providers.dart';
import '../../../../manga_book/domain/manga/manga_model.dart';
import '../../../../manga_book/presentation/manga_details/controller/manga_details_controller.dart';
import '../../../../settings/presentation/appearance/widgets/grid_cover_width_slider/grid_cover_width_slider.dart';
import '../controller/category_library_options.dart';
import '../controller/library_controller.dart';

int libraryPageCapacity(
  BuildContext context,
  WidgetRef ref,
  BoxConstraints constraints, {
  double verticalPadding = 0.0,
}) {
  final displayMode = ref.watch(libraryDisplayModeProvider);
  final limitTitleLines = ref.watch(limitTitleLinesProvider).ifNull(true);
  final listScale =
      ref.watch(libraryListScaleProvider) ?? DBKeys.listScale.initial as double;
  final gridWidth = watchGridCoverMinWidth(context, ref);
  final isLandscape =
      MediaQuery.orientationOf(context) == Orientation.landscape;
  final fixedCols =
      (isLandscape
          ? ref.watch(libraryLandscapeColumnsProvider)
          : ref.watch(libraryPortraitColumnsProvider)) ??
      0;
  final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
  final rowScale = listScale * textScale;
  final minRowScale = listScale * math.max(1.0, textScale);
  return switch (displayMode) {
    DisplayMode.list || null => einkListCapacity(
      limitTitleLines ? 96.0 * rowScale : kCompactTileExtent * minRowScale,
      constraints,
      verticalPadding: verticalPadding,
    ),
    DisplayMode.descriptiveList => einkListCapacity(
      kDescriptiveTileExtent * minRowScale,
      constraints,
      verticalPadding: verticalPadding,
    ),
    DisplayMode.comfortableGrid => einkGridCapacity(
      mangaCoverUniformGridDelegate(gridWidth, fixedCols, titleBelow: true),
      constraints,
      verticalPadding: verticalPadding,
    ),
    DisplayMode.grid || DisplayMode.coverOnly => einkGridCapacity(
      mangaCoverUniformGridDelegate(gridWidth, fixedCols),
      constraints,
      verticalPadding: verticalPadding,
    ),
  };
}

EinkPageBreaks librarySectionedPageBreaks<T>(
  BuildContext context,
  WidgetRef ref,
  BoxConstraints constraints,
  List<T> items, {
  required Object? Function(T item) sectionKey,
  required double headerHeight,
  bool Function(T item)? isEmptyPlaceholder,
}) {
  final displayMode = ref.watch(libraryDisplayModeProvider);
  final limitTitleLines = ref.watch(limitTitleLinesProvider).ifNull(true);
  final listScale =
      ref.watch(libraryListScaleProvider) ?? DBKeys.listScale.initial as double;
  final gridWidth = watchGridCoverMinWidth(context, ref);
  final isLandscape =
      MediaQuery.orientationOf(context) == Orientation.landscape;
  final fixedCols =
      (isLandscape
          ? ref.watch(libraryLandscapeColumnsProvider)
          : ref.watch(libraryPortraitColumnsProvider)) ??
      0;
  final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
  final rowScale = listScale * textScale;
  final minRowScale = listScale * math.max(1.0, textScale);
  final emptyPlaceholderHeight = 140.0 * math.max(1.0, textScale);

  int cols = 1;
  double rowHeight;
  double rowGap = 0.0;
  switch (displayMode) {
    case DisplayMode.list || null:
      rowHeight = limitTitleLines
          ? 96.0 * rowScale
          : kCompactTileExtent * minRowScale;
    case DisplayMode.descriptiveList:
      rowHeight = kDescriptiveTileExtent * minRowScale;
    case DisplayMode.comfortableGrid:
      final layout = einkGridLayout(
        mangaCoverUniformGridDelegate(gridWidth, fixedCols, titleBelow: true),
        constraints,
      );
      cols = layout?.crossAxisCount ?? 1;
      rowHeight = layout?.childMainAxisExtent ?? 200.0;
      rowGap = layout == null
          ? 0.0
          : math.max(0.0, layout.mainAxisStride - layout.childMainAxisExtent);
    case DisplayMode.grid || DisplayMode.coverOnly:
      final layout = einkGridLayout(
        mangaCoverUniformGridDelegate(gridWidth, fixedCols),
        constraints,
      );
      cols = layout?.crossAxisCount ?? 1;
      rowHeight = layout?.childMainAxisExtent ?? 180.0;
      rowGap = layout == null
          ? 0.0
          : math.max(0.0, layout.mainAxisStride - layout.childMainAxisExtent);
  }

  return einkSectionedPageBreaks<T>(
    items: items,
    maxHeight: constraints.maxHeight,
    crossAxisCount: cols,
    rowHeight: rowHeight,
    rowGap: rowGap,
    sectionKey: sectionKey,
    headerHeightOf: (_, _, startsRun) => startsRun ? headerHeight : 0.0,
    rowHeightOf: isEmptyPlaceholder == null
        ? null
        : (item) => isEmptyPlaceholder(item)
            ? math.max(rowHeight, emptyPlaceholderHeight)
            : rowHeight,
  );
}

const _listEq = ListEquality<String>();
const _stringFilterMapEq = MapEquality<String, bool?>();
const _intFilterMapEq = MapEquality<int, bool?>();

Object libraryPagingResetKey(WidgetRef ref, {int? categoryId}) => Object.hashAll([
  categoryId,
  categoryId == null
      ? null
      : ref.watch(effectiveCategoryLibraryOptionsProvider(categoryId)),
  ref.watch(libraryQueryDebouncedProvider),
  ref.watch(libraryMangaFilterUnreadProvider),
  ref.watch(libraryMangaFilterDownloadedProvider),
  ref.watch(libraryMangaFilterCompletedProvider),
  ref.watch(libraryMangaFilterStartedProvider),
  ref.watch(libraryMangaFilterBookmarkedProvider),
  ref.watch(libraryMangaFilterOfflineProvider),
  ref.watch(libraryMangaFilterLewdProvider),
  ref.watch(libraryMangaFilterMinRatingProvider),
  ref.watch(libraryFilterCategoriesProvider),
  _listEq.hash(ref.watch(libraryFilterCategoriesIncludeProvider) ?? const []),
  _listEq.hash(ref.watch(libraryFilterCategoriesExcludeProvider) ?? const []),
  ref.watch(libraryFilterTagsProvider),
  _listEq.hash(ref.watch(libraryFilterTagsIncludeProvider) ?? const []),
  _listEq.hash(ref.watch(libraryFilterTagsExcludeProvider) ?? const []),
  if (categoryId == null) ...[
    ref.watch(libraryDuplicateChaptersProvider),
    _stringFilterMapEq.hash(ref.watch(libraryEntryFiltersProvider('status'))),
    _stringFilterMapEq.hash(ref.watch(libraryEntryFiltersProvider('source'))),
    _intFilterMapEq.hash(ref.watch(libraryTrackerFiltersProvider)),
  ],
  ref.watch(libraryMangaSortProvider),
  ref.watch(libraryMangaSortDirectionProvider),
  ref.watch(librarySortRandomSeedProvider),
]);

class LibraryMangaGridView extends StatelessWidget {
  const LibraryMangaGridView({
    super.key,
    required this.items,
    required this.onOpen,
    this.onLongPress,
    this.onSecondaryTapAt,
    this.selection = const {},
    this.linkLocationFor,
  });

  final List<MangaDto> items;
  final void Function(MangaDto manga) onOpen;
  final void Function(MangaDto manga)? onLongPress;
  final void Function(MangaDto manga, Offset point)? onSecondaryTapAt;

  final Set<int> selection;

  final String? Function(MangaDto manga)? linkLocationFor;

  @override
  Widget build(BuildContext context) => CustomScrollView(
    slivers: [
      LibraryMangaSliver(
        items: items,
        onOpen: onOpen,
        onLongPress: onLongPress,
        onSecondaryTapAt: onSecondaryTapAt,
        selection: selection,
        linkLocationFor: linkLocationFor,
      ),
    ],
  );
}

/// Slivers keep grouped sections lazy; shrink-wrapped inner viewports would build every tile.
class LibraryMangaSliver extends ConsumerWidget {
  const LibraryMangaSliver({
    super.key,
    required this.items,
    required this.onOpen,
    this.onLongPress,
    this.onSecondaryTapAt,
    this.selection = const {},
    this.linkLocationFor,
  });

  final List<MangaDto> items;
  final void Function(MangaDto manga) onOpen;
  final void Function(MangaDto manga)? onLongPress;
  final void Function(MangaDto manga, Offset point)? onSecondaryTapAt;

  final Set<int> selection;

  final String? Function(MangaDto manga)? linkLocationFor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final displayMode = ref.watch(libraryDisplayModeProvider);
    final gridStyle =
        ref.watch(libraryGridStyleKeyProvider) ?? LibraryGridStyle.uniform;
    final outlineOnCovers = ref.watch(outlineOnCoversProvider).ifNull(true);
    final limitTitleLines = ref.watch(limitTitleLinesProvider).ifNull(true);
    final listScale =
        ref.watch(libraryListScaleProvider) ??
        DBKeys.listScale.initial as double;
    final gridWidth = watchGridCoverMinWidth(context, ref);
    final isLandscape =
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final fixedCols =
        (isLandscape
            ? ref.watch(libraryLandscapeColumnsProvider)
            : ref.watch(libraryPortraitColumnsProvider)) ??
        0;

    final showContinueReading = ref
        .watch(showContinueReadingButtonProvider)
        .ifNull(false);
    final selecting = selection.isNotEmpty;
    ValueChanged<Offset>? secondaryTapFor(MangaDto manga) =>
        onSecondaryTapAt == null
        ? null
        : (point) => onSecondaryTapAt!(manga, point);
    VoidCallback? continueReadingFor(MangaDto manga) {
      if (!showContinueReading || selecting) return null;
      final chapter = manga.user.firstUnreadChapter;
      if (chapter == null) return null;
      return () {
        unawaited(() async {
          // Warm chapters before opening so the reader has real data.
          await AsyncValue.guard(
            () => ref.read(mangaChapterListProvider(mangaId: manga.id).future),
          );
          if (!context.mounted) return;
          ReaderRoute(mangaId: manga.id, chapterId: chapter.id).push(context);
        }());
      };
    }

    SliverGridDelegate uniformDelegate({bool titleBelow = false}) =>
        mangaCoverUniformGridDelegate(
          gridWidth,
          fixedCols,
          titleBelow: titleBelow,
        );

    SliverSimpleGridDelegate freeformDelegate() => fixedCols > 0
        ? SliverSimpleGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: fixedCols,
          )
        : MangaCoverSimpleGridDelegate(
            minCrossAxisExtent: gridWidth,
          );

    // Precompute indices to preserve child state without O(n²) reorder lookups.
    final idToIndex = {for (var i = 0; i < items.length; i++) items[i].id: i};
    int? findChildIndex(Key key) => idToIndex[(key as ValueKey<int>).value];

    // Masonry cannot relocate children with null offsets; re-key when item order changes.
    Key masonryOrderKey() => ValueKey(Object.hashAll(items.map((m) => m.id)));

    Widget grid({bool titleBelow = false, bool showTitle = true}) {
      Widget tile(BuildContext context, int index) {
        final manga = items[index];
        return MangaCoverGridTile(
          key: ValueKey<int>(manga.id),
          manga: manga,
          selected: selection.contains(manga.id),
          linkLocation:
              linkLocationFor?.call(manga) ??
              MangaRoute(mangaId: manga.id).location,
          onPressed: () => onOpen(manga),
          onLongPress: onLongPress == null ? null : () => onLongPress!(manga),
          onSecondaryTapAt: secondaryTapFor(manga),
          onContinueReading: continueReadingFor(manga),
          showCountBadges: true,
          showTitle: showTitle,
          titleBelow: titleBelow,
          showDarkOverlay: false,
          gridStyle: gridStyle,
          outlineOnCovers: outlineOnCovers,
          limitTitleLines: limitTitleLines,
        );
      }

      return switch (gridStyle) {
        LibraryGridStyle.uniform => SliverGrid(
          gridDelegate: uniformDelegate(titleBelow: titleBelow),
          delegate: SliverChildBuilderDelegate(
            tile,
            childCount: items.length,
            findChildIndexCallback: findChildIndex,
          ),
        ),
        LibraryGridStyle.nonUniform => SliverAlignedGrid(
          gridDelegate: freeformDelegate(),
          itemCount: items.length,
          itemBuilder: tile,
          mainAxisSpacing: 2.0,
          crossAxisSpacing: 2.0,
        ),
        LibraryGridStyle.staggered => SliverMasonryGrid(
          key: masonryOrderKey(),
          gridDelegate: freeformDelegate(),
          delegate: SliverChildBuilderDelegate(tile, childCount: items.length),
          mainAxisSpacing: 2.0,
          crossAxisSpacing: 2.0,
        ),
      };
    }

    Widget scaled(Widget child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: _listTextScaler(context, listScale)),
      child: child,
    );

    // Row extents 96/176 are calibrated at scale 1.0.
    final rowScale =
        listScale * (MediaQuery.textScalerOf(context).scale(14) / 14);

    // Uncapped titles and descriptive content require variable row heights.
    Widget listSliver({
      required double extent,
      required NullableIndexedWidgetBuilder builder,
      bool fixedExtent = true,
    }) {
      final delegate = SliverChildBuilderDelegate(
        builder,
        childCount: items.length,
        findChildIndexCallback: findChildIndex,
      );
      return fixedExtent && limitTitleLines
          ? SliverFixedExtentList(itemExtent: extent, delegate: delegate)
          : SliverList(delegate: delegate);
    }

    final sliver = switch (displayMode) {
      DisplayMode.list || null => listSliver(
        extent: 96 * rowScale,
        builder: (context, index) => scaled(
          MangaCoverListTile(
            key: ValueKey<int>(items[index].id),
            manga: items[index],
            selected: selection.contains(items[index].id),
            linkLocation:
                linkLocationFor?.call(items[index]) ??
                MangaRoute(mangaId: items[index].id).location,
            onPressed: () => onOpen(items[index]),
            onLongPress: onLongPress == null
                ? null
                : () => onLongPress!(items[index]),
            onSecondaryTapAt: secondaryTapFor(items[index]),
            onContinueReading: continueReadingFor(items[index]),
            showCountBadges: true,
            scale: listScale,
            limitTitleLines: limitTitleLines,
          ),
        ),
      ),
      DisplayMode.descriptiveList => listSliver(
        extent: 176 * rowScale,
        fixedExtent: false,
        builder: (context, index) => scaled(
          MangaCoverDescriptiveListTile(
            key: ValueKey<int>(items[index].id),
            manga: items[index],
            selected: selection.contains(items[index].id),
            linkLocation:
                linkLocationFor?.call(items[index]) ??
                MangaRoute(mangaId: items[index].id).location,
            onPressed: () => onOpen(items[index]),
            onLongPress: onLongPress == null
                ? null
                : () => onLongPress!(items[index]),
            onSecondaryTapAt: secondaryTapFor(items[index]),
            onContinueReading: continueReadingFor(items[index]),
            showBadges: true,
            outlineOnCovers: outlineOnCovers,
            scale: listScale,
            titleMaxLines: limitTitleLines ? 2 : null,
          ),
        ),
      ),
      DisplayMode.grid => grid(),
      DisplayMode.comfortableGrid => grid(titleBelow: true),
      DisplayMode.coverOnly => grid(showTitle: false),
    };
    final rowBleed = switch (displayMode) {
      DisplayMode.list || null => kListTilePadding,
      DisplayMode.descriptiveList =>
        kListTilePadding + kMangaCoverCardInset / 2,
      _ => null,
    };
    return rowBleed == null
        ? DesktopSliverBleed.coverGrid(sliver: sliver)
        : DesktopSliverBleed(start: rowBleed, sliver: sliver);
  }
}

/// Composes list scale with platform text scale, linearized at 14sp because TextScaler has no compose.
TextScaler _listTextScaler(BuildContext context, double scale) {
  final platform = MediaQuery.textScalerOf(context).scale(14) / 14;
  return TextScaler.linear(platform * scale);
}
