// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:math' as math;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../constants/enum.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../../../utils/theme/brand.dart';
import '../../../../../widgets/custom_circular_progress_indicator.dart';
import '../../../../../widgets/fluent_expansion_tile.dart';
import '../../../../manga_book/domain/manga/manga_model.dart';
import '../../../../offline/data/offline_repository.dart';
import '../../../../tracking/data/tracker_repository.dart';
import '../../category/controller/edit_category_controller.dart';
import '../controller/category_library_options.dart';
import '../controller/library_controller.dart';
import '../controller/library_manga_list.dart';
import 'library_filter_segments.dart';

/// Two columns require a bounded height; one column sizes to content.
class LibraryFilterContent extends ConsumerWidget {
  const LibraryFilterContent({super.key, this.twoColumns = false});

  final bool twoColumns;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const right = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        LibraryRatingFilter(),
        LibraryTrackerSegments(),
        LibraryCategoryFilter(),
        LibraryTagFilter(),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const LibraryFilterHeader(),
        // The tag list shrinks to its minimum before the right column scrolls as a whole.
        if (twoColumns)
          const Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.only(right: 16),
                    child: LibraryFilterSegments(),
                  ),
                ),
                SizedBox(width: 24),
                Expanded(child: _FilterRightColumn()),
              ],
            ),
          )
        else ...[
          const LibraryFilterSegments(),
          right,
        ],
      ],
    );
  }
}

enum _FilterRightSlot { fixed, tags }

/// Avoids ListView intrinsic measurements: fixed filters take natural height, tags take the remainder.
/// Overflow paints beyond layout size for the surrounding scroll view to handle.
class _FilterRightDelegate extends MultiChildLayoutDelegate {
  _FilterRightDelegate({required this.viewportHeight});

  final double viewportHeight;

  @override
  Size getSize(BoxConstraints constraints) =>
      Size(constraints.maxWidth, viewportHeight);

  @override
  void performLayout(Size size) {
    final fixed = layoutChild(
      _FilterRightSlot.fixed,
      BoxConstraints(maxWidth: size.width),
    );
    positionChild(_FilterRightSlot.fixed, Offset.zero);
    final listHeight = math.max(_minTagListHeight, size.height - fixed.height);
    layoutChild(
      _FilterRightSlot.tags,
      BoxConstraints.tightFor(width: size.width, height: listHeight),
    );
    positionChild(_FilterRightSlot.tags, Offset(0, fixed.height));
  }

  @override
  bool shouldRelayout(_FilterRightDelegate oldDelegate) =>
      oldDelegate.viewportHeight != viewportHeight;
}

class _FilterRightColumn extends HookConsumerWidget {
  const _FilterRightColumn();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = useState('');
    final data = _readTagFilterData(ref, query.value);
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportHeight = constraints.maxHeight;
        if (!viewportHeight.isFinite) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const LibraryRatingFilter(),
                const LibraryTrackerSegments(),
                const LibraryCategoryFilter(),
                _TagSearchHeader(
                  onQueryChanged: (value) => query.value = value,
                ),
                _TagListView(data: data, shrinkWrap: true),
              ],
            ),
          );
        }
        return SingleChildScrollView(
          child: CustomMultiChildLayout(
            delegate: _FilterRightDelegate(viewportHeight: viewportHeight),
            children: [
              LayoutId(
                id: _FilterRightSlot.fixed,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const LibraryRatingFilter(),
                    const LibraryTrackerSegments(),
                    const LibraryCategoryFilter(),
                    _TagSearchHeader(
                      onQueryChanged: (value) => query.value = value,
                    ),
                  ],
                ),
              ),
              LayoutId(
                id: _FilterRightSlot.tags,
                child: _TagListView(data: data),
              ),
            ],
          ),
        );
      },
    );
  }
}

class LibraryFilterHeader extends ConsumerWidget {
  const LibraryFilterHeader({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = watchLibraryFilterActiveCount(ref);
    return Row(
      children: [
        Expanded(
          child: Text(
            context.l10n.filter,
            style: context.theme.textTheme.titleMedium,
          ),
        ),
        TextButton(
          onPressed: active > 0 ? () => resetLibraryFilters(ref) : null,
          child: Text(context.l10n.reset),
        ),
      ],
    );
  }
}

class LibraryFilterSegments extends ConsumerWidget {
  const LibraryFilterSegments({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        LibraryTriStateSegment(
          heading: context.l10n.filterShortDownloaded,
          provider: activeLibraryOptionsProvider.select((v) => v.downloaded),
          onChanged: ref.read(activeLibraryOptionsProvider.notifier).downloaded,
        ),
        if (ref.watch(offlineEnabledProvider))
          LibraryTriStateSegment(
            heading: context.l10n.filterHeaderStorage,
            provider: libraryMangaFilterOfflineProvider,
            onChanged: ref
                .read(libraryMangaFilterOfflineProvider.notifier)
                .update,
            includedLabel: context.l10n.filterOptionOnDevice,
            excludedLabel: context.l10n.filterOptionRemote,
          ),
        LibraryTriStateSegment(
          heading: context.l10n.filterHeaderReadStatus,
          provider: activeLibraryOptionsProvider.select((v) => v.unread),
          onChanged: ref.read(activeLibraryOptionsProvider.notifier).unread,
          includedLabel: context.l10n.filterOptionUnread,
          excludedLabel: context.l10n.filterOptionRead,
        ),
        LibraryTriStateSegment(
          heading: context.l10n.filterShortStarted,
          provider: activeLibraryOptionsProvider.select((v) => v.started),
          onChanged: ref.read(activeLibraryOptionsProvider.notifier).started,
        ),
        LibraryTriStateSegment(
          heading: context.l10n.filterShortBookmarked,
          provider: activeLibraryOptionsProvider.select((v) => v.bookmarked),
          onChanged: ref.read(activeLibraryOptionsProvider.notifier).bookmarked,
        ),
        LibraryTriStateSegment(
          heading: context.l10n.filterShortCompleted,
          provider: libraryMangaFilterCompletedProvider,
          onChanged: ref
              .read(libraryMangaFilterCompletedProvider.notifier)
              .update,
        ),
        LibraryTriStateSegment(
          heading: context.l10n.filterShortLewd,
          provider: libraryMangaFilterLewdProvider,
          onChanged: ref.read(libraryMangaFilterLewdProvider.notifier).update,
        ),
        LibraryTriStateSegment(
          heading: context.l10n.duplicateChapters,
          provider: activeLibraryOptionsProvider.select((v) => v.duplicate),
          onChanged: ref.read(activeLibraryOptionsProvider.notifier).duplicate,
        ),
        const LibraryEntryFilter(kind: 'status'),
        const LibraryEntryFilter(kind: 'source'),
      ],
    );
  }
}

/// Counts each active tri-state, rating threshold, category/tag filter and per-tracker filter.
int watchLibraryFilterActiveCount(WidgetRef ref) =>
    ref.watch(libraryFilterActiveCountProvider);

void resetLibraryFilters(WidgetRef ref) {
  if (ref.read(libraryOptionsCategoryIdProvider) != null) {
    ref.read(activeLibraryOptionsProvider.notifier).reset();
    ref.read(libraryMangaFilterOfflineProvider.notifier).update(null);
    ref.read(libraryMangaFilterCompletedProvider.notifier).update(null);
    ref.read(libraryMangaFilterLewdProvider.notifier).update(null);
    ref.read(libraryMangaFilterMinRatingProvider.notifier).update(0);
    ref.read(libraryFilterCategoriesProvider.notifier).update(false);
    ref.read(libraryFilterCategoriesIncludeProvider.notifier).update(const []);
    ref.read(libraryFilterCategoriesExcludeProvider.notifier).update(const []);
    ref.read(libraryFilterTagsProvider.notifier).update(false);
    ref.read(libraryFilterTagsIncludeProvider.notifier).update(const []);
    ref.read(libraryFilterTagsExcludeProvider.notifier).update(const []);
    return;
  }
  ref.read(libraryDuplicateChaptersProvider.notifier).update(null);
  for (final kind in ['status', 'source']) {
    ref.read(libraryEntryFiltersProvider(kind).notifier).update({});
  }
  ref.read(libraryMangaFilterDownloadedProvider.notifier).update(null);
  ref.read(libraryMangaFilterOfflineProvider.notifier).update(null);
  ref.read(libraryMangaFilterUnreadProvider.notifier).update(null);
  ref.read(libraryMangaFilterStartedProvider.notifier).update(null);
  ref.read(libraryMangaFilterBookmarkedProvider.notifier).update(null);
  ref.read(libraryMangaFilterCompletedProvider.notifier).update(null);
  ref.read(libraryMangaFilterLewdProvider.notifier).update(null);
  ref.read(libraryMangaFilterMinRatingProvider.notifier).update(0);
  ref.read(libraryFilterCategoriesProvider.notifier).update(false);
  ref.read(libraryFilterCategoriesIncludeProvider.notifier).update(const []);
  ref.read(libraryFilterCategoriesExcludeProvider.notifier).update(const []);
  ref.read(libraryFilterTagsProvider.notifier).update(false);
  ref.read(libraryFilterTagsIncludeProvider.notifier).update(const []);
  ref.read(libraryFilterTagsExcludeProvider.notifier).update(const []);
  final trackers = ref.read(loggedInTrackersProvider).value ?? const [];
  for (final tracker in trackers) {
    ref
        .read(libraryMangaFilterTrackerProvider(trackerId: tracker.id).notifier)
        .update(null);
  }
}

class LibraryRatingFilter extends ConsumerWidget {
  const LibraryRatingFilter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final min = ref.watch(libraryMangaFilterMinRatingProvider) ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FilterSectionHeading(context.l10n.minimumRating),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int star = 1; star <= 5; star++)
              InkResponse(
                radius: 18,
                onTap: () => ref
                    .read(libraryMangaFilterMinRatingProvider.notifier)
                    .update(min == star ? 0 : star),
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    star <= min
                        ? FluentIcons.star_24_filled
                        : FluentIcons.star_24_regular,
                    size: 22,
                    color: star <= min
                        ? brandStarColor(context.theme.brightness)
                        : context.theme.unselectedWidgetColor,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class LibraryTrackerSegments extends ConsumerWidget {
  const LibraryTrackerSegments({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loggedIn = ref.watch(loggedInTrackersProvider).value ?? const [];
    if (loggedIn.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FilterSectionHeading(context.l10n.filterTracked),
        for (final tracker in loggedIn)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    tracker.name,
                    style: context.theme.textTheme.bodyMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 200,
                  child: _TrackerSegments(trackerId: tracker.id),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _TrackerSegments extends ConsumerWidget {
  const _TrackerSegments({required this.trackerId});

  final int trackerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return AdaptiveSegments<bool?>(
      value: ref.watch(activeLibraryOptionsProvider).trackers?[trackerId],
      onChanged: (next) => ref
          .read(activeLibraryOptionsProvider.notifier)
          .tracker(trackerId, next),
      options: [
        SegmentOption(value: null, label: context.l10n.filterStateAny),
        SegmentOption(value: true, label: context.l10n.yes),
        SegmentOption(value: false, label: context.l10n.no),
      ],
    );
  }
}

typedef CategoryFilterSelection = ({
  bool enabled,
  Set<String> include,
  Set<String> exclude,
  ValueChanged<bool>? setEnabled,
  void Function(int categoryId, {bool fresh}) toggle,
});

bool? nextCategoryFilterValue(bool? current) {
  if (current == null) return true;
  if (current == true) return false;
  return null;
}

/// Reads the selection from the calling widget's ref so it rebuilds on every change.
typedef CategoryFilterSource = CategoryFilterSelection Function(WidgetRef ref);

CategoryFilterSelection buildCategorySelection({
  required List<String>? include,
  required List<String>? exclude,
  required bool enabled,
  required void Function(List<String> include, List<String> exclude) write,
  ValueChanged<bool>? setEnabled,
}) {
  final includeSet = (include ?? const <String>[]).toSet();
  final excludeSet = (exclude ?? const <String>[]).toSet();
  void toggle(int id, {bool fresh = false}) {
    final baseInclude = fresh ? <String>{} : includeSet;
    final baseExclude = fresh ? <String>{} : excludeSet;
    final s = id.toString();
    final next = nextCategoryFilterValue(
      baseExclude.contains(s) ? false : (baseInclude.contains(s) ? true : null),
    );
    final newInclude = Set<String>.from(baseInclude)..remove(s);
    final newExclude = Set<String>.from(baseExclude)..remove(s);
    if (next == true) newInclude.add(s);
    if (next == false) newExclude.add(s);
    write(newInclude.toList(), newExclude.toList());
    setEnabled?.call(newInclude.isNotEmpty || newExclude.isNotEmpty);
  }

  return (
    enabled: enabled,
    include: includeSet,
    exclude: excludeSet,
    setEnabled: setEnabled,
    toggle: toggle,
  );
}

CategoryFilterSelection libraryCategoryFilterSelection(WidgetRef ref) {
  final include = ref.watch(libraryFilterCategoriesIncludeProvider);
  final exclude = ref.watch(libraryFilterCategoriesExcludeProvider);
  return buildCategorySelection(
    include: include,
    exclude: exclude,
    enabled: libraryCategoryFilterApplies(
      ref.watch(libraryFilterCategoriesProvider),
      include,
      exclude,
    ),
    write: (include, exclude) {
      ref
          .read(libraryFilterCategoriesIncludeProvider.notifier)
          .update(include);
      ref
          .read(libraryFilterCategoriesExcludeProvider.notifier)
          .update(exclude);
    },
    setEnabled: (value) =>
        ref.read(libraryFilterCategoriesProvider.notifier).update(value),
  );
}

class LibraryCategoryFilter extends HookConsumerWidget {
  const LibraryCategoryFilter({
    super.key,
    this.source = libraryCategoryFilterSelection,
  });

  final CategoryFilterSource source;

  void _openDialog(BuildContext context, CategoryFilterSource source) =>
      showDialog<void>(
        context: context,
        builder: (_) => CategoryFilterDialog(source: source),
        animationStyle: context.motionStyle,
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final menuOpen = useState(false);
    final s = source(ref);
    final categories = ref.watch(categoryControllerProvider).value ?? const [];
    String nameFor(String id) =>
        categories
            .where((c) => c.id.toString() == id)
            .map((c) => c.name)
            .firstOrNull ??
        id;
    final scheme = context.theme.colorScheme;
    final setEnabled = s.setEnabled;
    final desktop = context.usesDesktopShell;
    final off = desktop && setEnabled != null && !s.enabled;
    final include = off ? const <String>{} : s.include;
    final exclude = off ? const <String>{} : s.exclude;
    final summary = include.isEmpty && exclude.isEmpty
        ? context.l10n.anyCategory
        : [
            for (final id in include) '+${nameFor(id)}',
            for (final id in exclude) '−${nameFor(id)}',
          ].join(', ');
    final showCounts = desktop && source == libraryCategoryFilterSelection;
    final inLibrary = {
      for (final c in categories)
        c.id: showCounts
            ? ref.watch(categoryMangaListProvider(c.id)).value?.length
            : null,
    };
    final box = Container(
      padding: const EdgeInsets.only(left: 12, top: 4, bottom: 4, right: 4),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              summary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.theme.textTheme.bodyMedium?.copyWith(
                color: include.isEmpty && exclude.isEmpty
                    ? scheme.onSurfaceVariant
                    : null,
              ),
            ),
          ),
          if (desktop)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Icon(
                menuOpen.value
                    ? FluentIcons.chevron_up_24_regular
                    : FluentIcons.chevron_down_24_regular,
                size: 20,
                color: scheme.onSurfaceVariant,
              ),
            )
          else
            TextButton(
              onPressed: () => _openDialog(context, source),
              child: Text(context.l10n.edit),
            ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FilterSectionHeading(context.l10n.categories),
        if (desktop)
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final themed = context.theme.menuTheme.style;
              final outline = BorderSide(color: scheme.outline);
              return MenuAnchor(
                onOpen: () => menuOpen.value = true,
                onClose: () => menuOpen.value = false,
                alignmentOffset: const Offset(0, 4),
                style: MenuStyle(
                  backgroundColor:
                      themed?.backgroundColor ??
                      WidgetStatePropertyAll(scheme.surfaceContainerHigh),
                  side: themed?.side ?? WidgetStatePropertyAll(outline),
                  shape:
                      themed?.shape ??
                      WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: outline,
                        ),
                      ),
                  visualDensity: themed?.visualDensity ?? VisualDensity.standard,
                  minimumSize: WidgetStatePropertyAll(Size(width, 0)),
                  maximumSize: WidgetStatePropertyAll(Size(width, 320)),
                ),
                menuChildren: [
                  for (final cat in categories)
                    MenuItemButton(
                      style: MenuItemButton.styleFrom(
                        minimumSize: Size(width, 40),
                      ),
                      closeOnActivate: false,
                      leadingIcon: _categoryFilterStateIcon(
                        context,
                        off ? null : _categoryFilterStateFor(s, cat.id),
                      ),
                      onPressed: () => s.toggle(cat.id, fresh: off),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              cat.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (inLibrary[cat.id] != null) ...[
                            const SizedBox(width: 12),
                            Text(
                              '${inLibrary[cat.id]}',
                              style: context.theme.textTheme.labelSmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
                builder: (context, menu, _) => InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => menu.isOpen ? menu.close() : menu.open(),
                  child: box,
                ),
              );
            },
          )
        else
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: setEnabled == null || (s.include.isEmpty && s.exclude.isEmpty)
                ? () => _openDialog(context, source)
                : () => setEnabled(!s.enabled),
            child: box,
          ),
      ],
    );
  }
}

/// Three ~36 px rows before the right column starts scrolling as a whole.
const _minTagListHeight = 112.0;

bool? _nextTagValue(bool? current) {
  if (current == null) return true;
  if (current == true) return false;
  return null;
}

class _TagFilterData {
  const _TagFilterData({
    required this.isLoading,
    required this.tags,
    required this.counts,
    required this.hasCounts,
    required this.hasSelection,
    required this.stateFor,
    required this.toggle,
    required this.clear,
  });

  final bool isLoading;
  final List<String> tags;
  final Map<String, int> counts;
  final bool hasCounts;
  final bool hasSelection;
  final bool? Function(String tag) stateFor;
  final void Function(String tag) toggle;
  final VoidCallback clear;
}

_TagFilterData _readTagFilterData(WidgetRef ref, String rawQuery) {
  final tagsAsync = ref.watch(libraryTagListProvider);
  final includeSet =
      (ref.watch(libraryFilterTagsIncludeProvider) ?? const <String>[]).toSet();
  final excludeSet =
      (ref.watch(libraryFilterTagsExcludeProvider) ?? const <String>[]).toSet();
  final mangaList = ref.watch(libraryMangaListProvider).value;

  bool? stateFor(String tag) {
    if (excludeSet.contains(tag)) return false;
    if (includeSet.contains(tag)) return true;
    return null;
  }

  void toggle(String tag) {
    final next = _nextTagValue(stateFor(tag));
    final newInclude = Set<String>.from(includeSet)..remove(tag);
    final newExclude = Set<String>.from(excludeSet)..remove(tag);
    if (next == true) newInclude.add(tag);
    if (next == false) newExclude.add(tag);
    ref
        .read(libraryFilterTagsIncludeProvider.notifier)
        .update(newInclude.toList());
    ref
        .read(libraryFilterTagsExcludeProvider.notifier)
        .update(newExclude.toList());
    ref
        .read(libraryFilterTagsProvider.notifier)
        .update(newInclude.isNotEmpty || newExclude.isNotEmpty);
  }

  void clear() {
    ref.read(libraryFilterTagsIncludeProvider.notifier).update(const []);
    ref.read(libraryFilterTagsExcludeProvider.notifier).update(const []);
    ref.read(libraryFilterTagsProvider.notifier).update(false);
  }

  final counts = <String, int>{};
  if (mangaList != null) {
    for (final manga in mangaList) {
      final tags = {
        for (final genre in manga.genre) genre.toLowerCase(),
        for (final tag in (manga.metaData.userTags ?? const <String>[]))
          tag.toLowerCase(),
      };
      for (final tag in tags) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
  }

  final allTags = tagsAsync.value ?? const <String>[];
  final q = rawQuery.trim().toLowerCase();
  final tags = q.isEmpty
      ? allTags
      : allTags.where((t) => t.toLowerCase().contains(q)).toList();
  return _TagFilterData(
    isLoading: tagsAsync.isLoading,
    tags: tags,
    counts: counts,
    hasCounts: mangaList != null,
    hasSelection: includeSet.isNotEmpty || excludeSet.isNotEmpty,
    stateFor: stateFor,
    toggle: toggle,
    clear: clear,
  );
}

Widget _tagRow(
  BuildContext context, {
  required String label,
  required bool? state,
  required VoidCallback onTap,
  int? count,
}) {
  final scheme = context.theme.colorScheme;
  final Widget? leading;
  if (state == true) {
    leading = Icon(FluentIcons.checkmark_24_regular, size: 18, color: scheme.primary);
  } else if (state == false) {
    leading = Icon(FluentIcons.dismiss_square_24_regular, size: 18, color: scheme.error);
  } else {
    leading = null;
  }
  return InkWell(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          if (leading != null) ...[leading, const SizedBox(width: 12)],
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.theme.textTheme.bodyMedium?.copyWith(
                color: state == null ? null : scheme.primary,
                fontWeight: state == null ? null : FontWeight.w600,
              ),
            ),
          ),
          if (count != null)
            Text(
              '$count',
              style: context.theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
        ],
      ),
    ),
  );
}

class _TagSearchHeader extends StatelessWidget {
  const _TagSearchHeader({required this.onQueryChanged});

  final ValueChanged<String> onQueryChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FilterSectionHeading(context.l10n.tags),
        TextField(
          onChanged: onQueryChanged,
          style: context.theme.textTheme.bodyMedium,
          decoration: InputDecoration(
            hintText: context.l10n.searchTags,
            prefixIcon: const Icon(FluentIcons.search_24_regular, size: 20),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 10),
          ),
        ),
      ],
    );
  }
}

class _TagListView extends StatelessWidget {
  const _TagListView({required this.data, this.shrinkWrap = false});

  final _TagFilterData data;
  final bool shrinkWrap;

  @override
  Widget build(BuildContext context) {
    if (data.isLoading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(12),
          child: BusyCircularProgressIndicator(),
        ),
      );
    }
    return ListView(
      shrinkWrap: shrinkWrap,
      children: [
        _tagRow(
          context,
          label: context.l10n.allTags,
          state: data.hasSelection ? null : true,
          onTap: data.clear,
        ),
        for (final tag in data.tags)
          _tagRow(
            context,
            label: tag,
            state: data.stateFor(tag),
            onTap: () => data.toggle(tag),
            count: data.hasCounts ? data.counts[tag.toLowerCase()] ?? 0 : null,
          ),
      ],
    );
  }
}

class LibraryTagFilter extends HookConsumerWidget {
  const LibraryTagFilter({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = useState('');
    final data = _readTagFilterData(ref, query.value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _TagSearchHeader(onQueryChanged: (value) => query.value = value),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 150),
          child: _TagListView(data: data, shrinkWrap: true),
        ),
      ],
    );
  }
}

/// null ignores a category, true includes, false excludes; any selection enables the filter.
bool? _categoryFilterStateFor(CategoryFilterSelection s, int id) {
  final idStr = id.toString();
  if (s.exclude.contains(idStr)) return false;
  if (s.include.contains(idStr)) return true;
  return null;
}

Widget _categoryFilterStateIcon(BuildContext context, bool? value) {
  final activeColor = context.theme.colorScheme.primary;
  final excludeColor = context.theme.colorScheme.error;
  if (value == null) {
    return Icon(
      FluentIcons.checkbox_unchecked_24_regular,
      color: context.theme.unselectedWidgetColor,
    );
  } else if (value == true) {
    return Icon(FluentIcons.checkbox_checked_24_regular, color: activeColor);
  } else {
    return Icon(FluentIcons.dismiss_square_24_regular, color: excludeColor);
  }
}

class CategoryFilterDialog extends ConsumerWidget {
  const CategoryFilterDialog({
    super.key,
    this.source = libraryCategoryFilterSelection,
  });

  final CategoryFilterSource source;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categoriesAsync = ref.watch(categoryControllerProvider);
    final s = source(ref);

    final categories = categoriesAsync.value ?? [];

    return AlertDialog(
      title: Text(context.l10n.categories),
      content: SizedBox(
        width: double.maxFinite,
        child: categories.isEmpty
            ? const Center(child: BusyCircularProgressIndicator())
            : ListView.builder(
                shrinkWrap: true,
                itemCount: categories.length,
                itemBuilder: (context, index) {
                  final cat = categories[index];
                  final state = _categoryFilterStateFor(s, cat.id);
                  return ListTile(
                    leading: _categoryFilterStateIcon(context, state),
                    title: Text(cat.name),
                    onTap: () => s.toggle(cat.id),
                  );
                },
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.close),
        ),
      ],
    );
  }
}

class LibraryEntryFilter extends ConsumerWidget {
  const LibraryEntryFilter({super.key, required this.kind});
  final String kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final options = ref.watch(activeLibraryOptionsProvider);
    final selected = (kind == 'status' ? options.status : options.source)!;
    final all = ref.watch(libraryMangaListProvider).value ?? const [];
    final labels = kind == 'status'
        ? {
            for (final status in MangaStatus.values)
              status.title: status.toLocale(context),
          }
        : {
            for (final manga in all)
              if (manga.sourceId.isNotEmpty)
                manga.sourceId:
                  manga.source?.displayName ??
                  manga.source?.name ??
                  manga.sourceId,
          };
    final entries = labels.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    return FluentExpansionTile(
      title: Text(
        kind == 'status' ? context.l10n.trackStatus : context.l10n.source,
      ),
      children: [
        for (final entry in entries)
          ListTile(
            leading: Icon(switch (selected[entry.key]) {
              true => FluentIcons.checkbox_checked_24_regular,
              false => FluentIcons.dismiss_square_24_regular,
              null => FluentIcons.checkbox_unchecked_24_regular,
            }),
            title: Text(entry.value),
            onTap: () => ref
                .read(activeLibraryOptionsProvider.notifier)
                .entryFilter(kind, entry.key, switch (selected[entry.key]) {
                  null => true,
                  true => false,
                  false => null,
                }),
          ),
      ],
    );
  }
}
