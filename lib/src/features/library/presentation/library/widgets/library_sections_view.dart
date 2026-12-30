// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../routes/router_config.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../widgets/custom_circular_progress_indicator.dart';
import '../../../../../widgets/desktop/desktop_page_frame.dart';
import '../../../../../widgets/eink_paging/eink_paged_list.dart';
import '../../../../../widgets/emoticons.dart';
import '../../../../../widgets/shell/update_banner_state.dart';
import '../../../../manga_book/data/updates/updates_repository.dart';
import '../../../../manga_book/domain/manga/manga_model.dart';
import '../../../../offline/data/server_reachability.dart';
import '../../../../settings/presentation/appearance/widgets/eink_mode/eink_mode_settings.dart';
import '../controller/category_library_options.dart';
import '../controller/library_controller.dart';
import '../controller/library_grouping.dart';
import '../controller/library_manga_list.dart';
import 'library_manga_cover_menu.dart';
import 'library_manga_grid_view.dart';

typedef LibrarySection = ({int id, String name});

Widget _sectionHeaderBox(
  BuildContext context, {
  Key? key,
  required String title,
  required Color background,
  required Color foreground,
}) => Container(
  key: key,
  height: _SectionHeaderDelegate._height,
  color: background,
  alignment: AlignmentDirectional.centerStart,
  padding: const EdgeInsets.symmetric(horizontal: 8).onDesktopPageLine(context),
  child: Text(
    title,
    overflow: TextOverflow.ellipsis,
    style: context.theme.textTheme.titleSmall?.copyWith(color: foreground),
  ),
);

/// Writes libraryVisibleSectionProvider from scroll position; never drives scrolling from it.
class LibrarySectionsView extends ConsumerWidget {
  const LibrarySectionsView({
    super.key,
    required this.sections,
    required this.byCategory,
    this.showCounts = false,
  });

  final List<LibrarySection> sections;

  /// True uses category providers; false uses grouped-list providers.
  final bool byCategory;

  final bool showCounts;

  /// The error to show when no section has a list, which the sections
  /// themselves would leave blank; null while one still loads.
  AsyncError<void>? _failure(WidgetRef ref) {
    AsyncError<void>? failure;
    for (final section in sections) {
      final (:pending, :error, :stackTrace) = ref.watch(
        (byCategory
                ? categoryMangaListWithQueryAndFilterProvider(
                    categoryId: section.id,
                  )
                : groupedMangaListWithQueryAndFilterProvider(tabId: section.id))
            .select(
              (list) => (
                pending: !list.hasValue && !list.hasError,
                error: list.hasValue ? null : list.error,
                stackTrace: list.hasValue ? null : list.stackTrace,
              ),
            ),
      );
      if (pending || error == null) return null;
      failure ??= AsyncError(error, stackTrace ?? StackTrace.empty);
    }
    return failure;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (_failure(ref) case final failure?) {
      return failure.showUiWhenData(
        context,
        (_) => const SizedBox.shrink(),
        offlineEscapeHatch: true,
        refresh: () {
          ref.read(viewOfflineNowProvider.notifier).set(false);
          ref.read(serverUnreachableProvider.notifier).set(false);
          // The duplicate-chapters request follows the library's.
          ref.invalidate(libraryMangaListProvider);
        },
      );
    }
    if (ref.watch(eInkModeProvider).ifNull()) {
      return _EinkLibrarySectionsView(
        sections: sections,
        byCategory: byCategory,
        showCounts: showCounts,
      );
    }
    return _ScrollLibrarySectionsView(
      sections: sections,
      byCategory: byCategory,
      showCounts: showCounts,
    );
  }
}

class _ScrollLibrarySectionsView extends HookConsumerWidget {
  const _ScrollLibrarySectionsView({
    required this.sections,
    required this.byCategory,
    required this.showCounts,
  });

  final List<LibrarySection> sections;
  final bool byCategory;
  final bool showCounts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Retain keys across rebuilds so section tracking follows the same elements.
    final headerKeys = useRef(<int, GlobalKey>{});
    for (final s in sections) {
      headerKeys.value.putIfAbsent(s.id, GlobalKey.new);
    }
    headerKeys.value.removeWhere((id, _) => !sections.any((s) => s.id == id));

    final scrollController = useScrollController();

    void trackVisibleSection() {
      if (!scrollController.hasClients) return;
      int? topId;
      double? topY;
      int? firstId;
      double? firstY;
      for (final entry in headerKeys.value.entries) {
        final box =
            entry.value.currentContext?.findRenderObject() as RenderBox?;
        if (box == null || !box.attached) continue;
        final viewport = RenderAbstractViewport.of(box) as RenderBox;
        final viewportTop = viewport.localToGlobal(Offset.zero).dy;
        final y = box.localToGlobal(Offset.zero).dy;
        // The closest header at or above the viewport top is the active pinned section.
        if (y <= viewportTop + 1 && (topY == null || y > topY)) {
          topY = y;
          topId = entry.key;
        }
        if (firstY == null || y < firstY) {
          firstY = y;
          firstId = entry.key;
        }
      }
      final visible = topId ?? firstId;
      if (visible != ref.read(libraryVisibleSectionProvider)) {
        ref.read(libraryVisibleSectionProvider.notifier).update(visible);
      }
    }

    useEffect(() {
      scrollController.addListener(trackVisibleSection);
      // Initial layout emits no scroll event; seed the visible section after layout.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) trackVisibleSection();
      });
      return () => scrollController.removeListener(trackVisibleSection);
      // Group changes shift the section at the current offset.
    }, [scrollController, sections.length]);

    return RefreshIndicator(
      onRefresh: () async {
        ref.read(viewOfflineNowProvider.notifier).set(false);
        ref.read(serverUnreachableProvider.notifier).set(false);
        ref.read(updateOptimisticProvider.notifier).arm();
        unawaited(
          ref
              .read(updatesRepositoryProvider)
              .fetchUpdates()
              .catchError((Object _) {}),
        );
        ref.invalidate(libraryMangaListProvider);
        await ref.read(libraryMangaListProvider.future);
      },
      // Sections that finish loading change the extent without a scroll event.
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          trackVisibleSection();
          return false;
        },
        child: CustomScrollView(
          controller: scrollController,
          slivers: [
            for (final section in sections)
              _Section(
                key: ValueKey(section.id),
                headerKey: headerKeys.value[section.id]!,
                section: section,
                byCategory: byCategory,
                showCount: showCounts,
              ),
          ],
        ),
      ),
    );
  }
}

// SliverMainAxisGroup unpins a header when its own group scrolls away.
class _Section extends ConsumerWidget {
  const _Section({
    super.key,
    required this.headerKey,
    required this.section,
    required this.byCategory,
    required this.showCount,
  });

  final LibrarySection section;
  final bool byCategory;
  final bool showCount;

  final GlobalKey headerKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final listAsync = byCategory
        ? ref.watch(
            categoryMangaListWithQueryAndFilterProvider(categoryId: section.id),
          )
        : ref.watch(
            groupedMangaListWithQueryAndFilterProvider(tabId: section.id),
          );
    final items = listAsync.value ?? const [];
    final showEmpty =
        byCategory &&
        listAsync.value != null &&
        ref.watch(useCategoryLibraryOptionsProvider);

    if (items.isEmpty && !showEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }

    return SliverMainAxisGroup(
      slivers: [
        SliverPersistentHeader(
          pinned: true,
          delegate: _SectionHeaderDelegate(
            headerKey: headerKey,
            title: showCount
                ? '${section.name} (${items.length})'
                : section.name,
            // Opaque headers hide rows scrolling underneath.
            background: context.theme.colorScheme.surface,
            foreground: context.theme.colorScheme.primary,
          ),
        ),
        if (items.isEmpty)
          SliverToBoxAdapter(
            child: Emoticons(title: context.l10n.noCategoryMangaFound),
          ),
        LibraryMangaSliver(
          items: items,
          onOpen: (manga) => MangaRoute(
            mangaId: manga.id,
            categoryId: byCategory ? section.id : null,
          ).push(context),
          onSecondaryTapAt: (manga, point) => showLibraryMangaCoverMenu(
            context: context,
            ref: ref,
            point: point,
            manga: manga,
            onOpen: () => MangaRoute(
              mangaId: manga.id,
              categoryId: byCategory ? section.id : null,
            ).push(context),
            refresh: () => ref.invalidate(libraryMangaListProvider),
          ),
          linkLocationFor: (manga) => MangaRoute(
            mangaId: manga.id,
            categoryId: byCategory ? section.id : null,
          ).location,
        ),
      ],
    );
  }
}

class _SectionHeaderDelegate extends SliverPersistentHeaderDelegate {
  _SectionHeaderDelegate({
    required this.headerKey,
    required this.title,
    required this.background,
    required this.foreground,
  });

  final GlobalKey headerKey;
  final String title;
  final Color background;
  final Color foreground;

  static const _height = 40.0;

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) => _sectionHeaderBox(
    context,
    key: headerKey,
    title: title,
    background: background,
    foreground: foreground,
  );

  @override
  bool shouldRebuild(_SectionHeaderDelegate old) =>
      old.title != title ||
      old.background != background ||
      old.foreground != foreground;
}

typedef _FlatSectionEntry = ({
  int sectionId,
  String sectionName,
  int sectionCount,
  MangaDto? manga,
});

class _EinkLibrarySectionsView extends HookConsumerWidget {
  const _EinkLibrarySectionsView({
    required this.sections,
    required this.byCategory,
    required this.showCounts,
  });

  final List<LibrarySection> sections;
  final bool byCategory;
  final bool showCounts;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final usePerCategoryOptions =
        byCategory && ref.watch(useCategoryLibraryOptionsProvider);
    final entries = <_FlatSectionEntry>[];
    final perCategoryOptionValues = <CategoryLibraryOptions>[];
    var anyLoading = false;
    for (final section in sections) {
      if (usePerCategoryOptions) {
        perCategoryOptionValues.add(
          ref.watch(effectiveCategoryLibraryOptionsProvider(section.id)),
        );
      }
      final listAsync = byCategory
          ? ref.watch(
              categoryMangaListWithQueryAndFilterProvider(
                categoryId: section.id,
              ),
            )
          : ref.watch(
              groupedMangaListWithQueryAndFilterProvider(tabId: section.id),
            );
      if (listAsync.isLoading && listAsync.value == null) {
        anyLoading = true;
      }
      final items = listAsync.value ?? const <MangaDto>[];
      if (items.isEmpty && usePerCategoryOptions && listAsync.value != null) {
        entries.add((
          sectionId: section.id,
          sectionName: section.name,
          sectionCount: 0,
          manga: null,
        ));
        continue;
      }
      for (final manga in items) {
        entries.add((
          sectionId: section.id,
          sectionName: section.name,
          sectionCount: items.length,
          manga: manga,
        ));
      }
    }

    final currentStart = useRef(0);
    final activeSectionId = entries.isEmpty
        ? null
        : entries[currentStart.value.clamp(0, entries.length - 1)].sectionId;
    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        if (ref.read(libraryVisibleSectionProvider) != activeSectionId) {
          ref
              .read(libraryVisibleSectionProvider.notifier)
              .update(activeSectionId);
        }
      });
      return null;
    }, [activeSectionId]);

    if (entries.isEmpty) {
      if (anyLoading) return const CenterTsumiruShimmerIndicator();
      return Emoticons(title: context.l10n.noCategoryMangaFound);
    }

    return EinkPagedList<_FlatSectionEntry>(
      items: entries,
      pageBreaksFor: (c, list) => librarySectionedPageBreaks<_FlatSectionEntry>(
        context,
        ref,
        c,
        list,
        sectionKey: (e) => e.sectionId,
        headerHeight: _SectionHeaderDelegate._height,
        isEmptyPlaceholder: (e) => e.manga == null,
      ),
      resetKey: Object.hashAll([
        libraryPagingResetKey(ref),
        byCategory,
        ref.watch(libraryGroupTypeProvider),
        for (final s in sections) s.id,
        ...perCategoryOptionValues,
      ]),
      onPageChanged: (startIndex) {
        currentStart.value = startIndex;
        if (startIndex < 0 || startIndex >= entries.length) return;
        final id = entries[startIndex].sectionId;
        if (ref.read(libraryVisibleSectionProvider) != id) {
          ref.read(libraryVisibleSectionProvider.notifier).update(id);
        }
      },
      pageBuilder: (context, pageItems, _) {
        final runs =
            <({int id, String name, int count, List<MangaDto> items})>[];
        for (final e in pageItems) {
          if (runs.isEmpty || runs.last.id != e.sectionId) {
            runs.add((
              id: e.sectionId,
              name: e.sectionName,
              count: e.sectionCount,
              items: [if (e.manga != null) e.manga!],
            ));
          } else if (e.manga != null) {
            runs.last.items.add(e.manga!);
          }
        }
        return CustomScrollView(
          slivers: [
            for (final run in runs) ...[
              SliverToBoxAdapter(
                child: _sectionHeaderBox(
                  context,
                  title: showCounts ? '${run.name} (${run.count})' : run.name,
                  background: context.theme.colorScheme.surface,
                  foreground: context.theme.colorScheme.primary,
                ),
              ),
              if (run.items.isEmpty)
                SliverToBoxAdapter(
                  child: Emoticons(title: context.l10n.noCategoryMangaFound),
                )
              else
                LibraryMangaSliver(
                  items: run.items,
                  onOpen: (manga) => MangaRoute(
                    mangaId: manga.id,
                    categoryId: byCategory ? run.id : null,
                  ).push(context),
                  onSecondaryTapAt: (manga, point) => showLibraryMangaCoverMenu(
                    context: context,
                    ref: ref,
                    point: point,
                    manga: manga,
                    onOpen: () => MangaRoute(
                      mangaId: manga.id,
                      categoryId: byCategory ? run.id : null,
                    ).push(context),
                    refresh: () => ref.invalidate(libraryMangaListProvider),
                  ),
                  linkLocationFor: (manga) => MangaRoute(
                    mangaId: manga.id,
                    categoryId: byCategory ? run.id : null,
                  ).location,
                ),
            ],
          ],
        );
      },
    );
  }
}
