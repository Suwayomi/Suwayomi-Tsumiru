// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:math';

import 'package:collection/collection.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../constants/app_sizes.dart';
import '../../../../constants/enum.dart';
import '../../../../routes/router_config.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/misc/toast/toast.dart';
import '../../../../utils/motion/reduce_motion.dart';
import '../../../../widgets/desktop/desktop_page_frame.dart';
import '../../../../widgets/desktop/desktop_top_bar.dart';
import '../../../../widgets/eink_paging/eink_paged_list.dart';
import '../../../../widgets/emoticons.dart';
import '../../../../widgets/search_field.dart';
import '../../../../widgets/shell/update_banner_state.dart';
import '../../../../widgets/touch_tab_pager.dart';
import '../../../auth/data/auth_state.dart';
import '../../../manga_book/data/updates/updates_repository.dart';
import '../../../manga_book/domain/manga/manga_model.dart';
import '../../../manga_book/presentation/manga_details/widgets/chapter_context_menu.dart';
import '../../../manga_book/widgets/update_status_popup_menu.dart';
import '../../../offline/data/server_reachability.dart';
import '../../../offline/presentation/offline_server_mismatch_banner.dart';
import '../../../offline/presentation/offline_view_loading.dart';
import '../../../offline/presentation/server_unreachable_banner.dart';
import '../../../quick_open/presentation/unified_search/phone_search_view.dart';
import '../../../quick_open/presentation/unified_search/search_tips.dart';
import '../../../settings/presentation/appearance/widgets/eink_mode/eink_mode_settings.dart';
import '../../../settings/presentation/library/widgets/persistent_search_bar/persistent_search_bar.dart';
import '../../../settings/presentation/syncyomi/syncyomi_sync.dart';
import '../../data/default_category.dart';
import '../../domain/category/category_model.dart';
import '../../domain/library_group.dart';
import '../category/controller/edit_category_controller.dart';
import 'category_manga_list.dart';
import 'controller/category_library_options.dart';
import 'controller/library_controller.dart';
import 'controller/library_grouping.dart';
import 'controller/library_manga_list.dart';
import 'widgets/category_tab_strip.dart';
import 'widgets/desktop_library_toolbar.dart';
import 'widgets/library_cover_size_slider.dart';
import 'widgets/library_manga_cover_menu.dart';
import 'widgets/library_manga_grid_view.dart';
import 'widgets/library_manga_organizer.dart';
import 'widgets/library_random_entry.dart';
import 'widgets/library_sections_view.dart';

/// Keeps the mismatch banner inside the body; [grouped] chooses the provider Retry refreshes.
/// [header] stays fixed below banners.
Widget _libraryBody(
  WidgetRef ref,
  Widget body, {
  bool grouped = false,
  Widget? header,
}) => Column(
  children: [
    ServerUnreachableBanner(
      onRetry: () => ref.invalidate(
        grouped ? libraryGroupedTabsProvider : categoryControllerProvider,
      ),
    ),
    const OfflineServerMismatchBanner(),
    ?header,
    Expanded(child: body),
  ],
);

typedef _LibraryTab = ({int id, String name, CategoryDto? category});

List<_LibraryTab> _defaultLibraryTabs(
  BuildContext context,
  WidgetRef ref,
  List<CategoryDto> shown, {
  required LibraryGroupStyle style,
}) {
  final visibleCount =
      (ref.watch(visibleCategoryListProvider).value ?? shown).length;
  final includeAll = shouldShowAllCategoryTab(
    enabled: ref.watch(showAllCategoryTabProvider).ifNull(true),
    style: style,
    visibleCount: visibleCount,
  );
  return [
    if (includeAll)
      (id: kAllCategoryId, name: context.l10n.all, category: null),
    for (final c in shown)
      (id: c.id.getValueOnNullOrNegative(), name: c.name, category: c),
  ];
}

List<LibrarySection> _tabSections(List<_LibraryTab> tabs) => [
  for (final t in tabs) (id: t.id, name: t.name),
];

List<LibrarySection> _groupSections(List<GroupedTab> tabs) => [
  for (final t in tabs) (id: t.id, name: t.name),
];

bool _useTabs(LibraryGroupStyle style, bool showAllCategories) =>
    style == LibraryGroupStyle.tabs || !showAllCategories;

Widget _organizerButton() => Builder(
  builder: (context) => LibraryOrganizerButton(
    onPressed: () => _openLibraryOrganizer(context),
  ),
);

Widget _libraryPageLayout(Widget? tabStrip, Widget child) =>
    DesktopPageLayoutScope(
      layout: tabStrip == null
          ? DesktopPageLayout.standard
          : DesktopPageLayout.header,
      child: child,
    );

Widget? _desktopLibraryStrip(
  BuildContext context,
  WidgetRef ref, {
  required bool showTabs,
  List<({int id, String name})>? categoryTabs,
  List<GroupedTab>? groupedTabs,
}) {
  final showSlider = showLibraryCoverSizeSlider(context, ref);
  if (!showTabs && !showSlider) return null;
  final trailing = showSlider ? const LibraryCoverSizeSlider() : null;
  final trailingWidth = showSlider ? kLibraryCoverSizeSliderWidth : 0.0;
  final Widget strip;
  if (!showTabs) {
    strip = CategoryTabStrip(
      tabs: const [],
      trailing: trailing,
      trailingWidth: trailingWidth,
    );
  } else if (categoryTabs != null) {
    strip = DefaultCategoryTabStrip(
      tabs: categoryTabs,
      trailing: trailing,
      trailingWidth: trailingWidth,
    );
  } else {
    strip = GroupedCategoryTabStrip(
      groupedTabs: groupedTabs!,
      trailing: trailing,
      trailingWidth: trailingWidth,
    );
  }
  return DesktopPageHeader(child: strip);
}

bool _showTabBar(LibraryGroupStyle style, bool categoryTabsOn) =>
    style == LibraryGroupStyle.tabs && categoryTabsOn;

bool _showInlineHeaders(LibraryGroupStyle style, bool showAllCategories) =>
    style == LibraryGroupStyle.headers && !showAllCategories;

Widget _groupedBody({
  required bool useTabs,
  required List<LibrarySection> sections,
  required bool byCategory,
  required bool showCounts,
  required List<Widget> Function() tabViews,
  List<GroupedTab>? groupTabs,
  int? groupType,
}) => _GroupTabRequest(
  tabs: groupTabs,
  groupType: groupType,
  builder: (context, ref, _) => Padding(
    padding: context.usesDesktopShell ? EdgeInsets.zero : KEdgeInsets.h8.size,
    child: useTabs
        ? Builder(
            builder: (context) {
              final tabs = tabViews();
              final swipeable = !ref.watch(eInkModeProvider).ifNull();
              if (!context.usesDesktopShell) {
                // Tabs share the ambient controller here; scrollbars would attach to multiple positions.
                return ScrollConfiguration(
                  behavior: ScrollConfiguration.of(
                    context,
                  ).copyWith(scrollbars: false),
                  child: TouchTabPager(swipeable: swipeable, children: tabs),
                );
              }
              return TouchTabPager(
                swipeable: swipeable,
                children: [for (final tab in tabs) _TabScrollHost(child: tab)],
              );
            },
          )
        : LibrarySectionsView(
            sections: sections,
            byCategory: byCategory,
            showCounts: showCounts,
          ),
  ),
);

class _GroupTabRequest extends ConsumerWidget {
  const _GroupTabRequest({
    required this.tabs,
    required this.groupType,
    required this.builder,
  });
  final List<GroupedTab>? tabs;
  final int? groupType;
  final Widget Function(BuildContext, WidgetRef, Widget?) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(libraryTabRequestProvider, (_, request) {
      final index = tabs?.indexWhere((t) => t.id == request?.categoryId) ?? -1;
      if (request?.groupType == groupType && index >= 0) {
        DefaultTabController.of(context).index = index;
      }
    });
    return builder(context, ref, null);
  }
}

/// Gives each desktop tab its own controller so the scrollbar attaches to only one position.
class _TabScrollHost extends HookWidget {
  const _TabScrollHost({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final controller = useScrollController();
    return PrimaryScrollController(controller: controller, child: child);
  }
}

/// Remembers the selected category so a rebuilt tab bar keeps it when still shown.
class _TabSelectionScope extends HookConsumerWidget {
  const _TabSelectionScope({
    required this.tabs,
    required this.selected,
    required this.child,
  });

  final List<_LibraryTab> tabs;
  final ObjectRef<int> selected;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = DefaultTabController.of(context);
    final tabKey = tabs.map((t) => t.id).join(',');
    ref.listen(libraryTabRequestProvider, (_, request) {
      if (request == null || request.groupType != LibraryGroup.byDefault) return;
      final index = tabs.indexWhere((t) => t.id == request.categoryId);
      if (index < 0 && request.categoryId != kAllCategoryId) {
        selected.value = request.categoryId;
        return;
      }
      controller.index = max(0, index);
    });
    final listLoading = ref.watch(
      libraryMangaListProvider.select((value) => value.isLoading),
    );
    final categoriesLoading = ref.watch(
      categoryControllerProvider.select((value) => value.isLoading),
    );
    final settled = !listLoading && !categoriesLoading;
    useEffect(() {
      void publish() {
        if (controller.index >= tabs.length) return;
        final id = tabs[controller.index].id;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            ref.read(libraryActiveCategoryProvider.notifier).update(id);
          }
        });
      }

      void onChange() {
        if (controller.index < tabs.length) {
          selected.value = tabs[controller.index].id;
        }
        publish();
      }

      controller.addListener(onChange);
      // A tab can vanish while the library reloads, so only a settled list replaces the remembered tab.
      if (settled) {
        onChange();
      } else {
        publish();
      }
      return () => controller.removeListener(onChange);
    }, [controller, tabKey, settled]);
    return child;
  }
}

@visibleForTesting
DateTime Function() libraryResumeClock = DateTime.now;

class LibraryScreen extends HookConsumerWidget {
  const LibraryScreen({super.key, required this.categoryId});
  final int categoryId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final groupType =
        ref.watch(libraryGroupTypeProvider) ?? kDefaultLibraryGroupType;
    // Tabs mount their lists only once categories have loaded; asking for the
    // library here runs both queries side by side instead of one after the other.
    ref.listen(libraryMangaListProvider, (_, _) {});

    // Seed from the current socket state; refresh on running→idle and ignore reconnect nulls.
    final lastRunning = useRef<bool>(
      ref.read(updateRunningSocketProvider).value ?? false,
    );
    ref.listen(updateRunningSocketProvider, (_, next) {
      final running = next.value;
      if (running == null) return;
      if (lastRunning.value && !running) {
        _refreshLibraryAfterSync(ref);
      }
      lastRunning.value = running;
    });

    final backgroundedAt = useRef<DateTime?>(null);
    useOnAppLifecycleStateChange((_, current) {
      if (current == AppLifecycleState.paused ||
          current == AppLifecycleState.hidden) {
        backgroundedAt.value ??= libraryResumeClock();
        return;
      }
      if (current != AppLifecycleState.resumed) return;
      final since = backgroundedAt.value;
      backgroundedAt.value = null;
      if (shouldRefreshLibraryOnResume(
        backgroundedAt: since,
        now: libraryResumeClock(),
        offline:
            ref.read(viewOfflineNowProvider) ||
            ref.read(serverUnreachableProvider),
        needsReauth: ref.read(needsReauthProvider),
      )) {
        _refreshLibraryAfterSync(ref);
      }
    });

    return groupType == LibraryGroup.byDefault
        ? _DefaultLibraryScreen(categoryId: categoryId)
        : _GroupedLibraryScreen(groupType: groupType);
  }
}


/// Refreshes the library after a SyncYomi sync, library update or app resume.
void _refreshLibraryAfterSync(WidgetRef ref) {
  ref.invalidate(libraryMangaListProvider);
  ref.invalidate(categoryControllerProvider);
}

Widget _einkLibraryRefreshButton(BuildContext context, WidgetRef ref) =>
    IconButton(
      tooltip: context.l10n.refresh,
      icon: const Icon(FluentIcons.arrow_clockwise_24_regular),
      onPressed: () {
        ref.read(viewOfflineNowProvider.notifier).set(false);
        ref.read(serverUnreachableProvider.notifier).set(false);
        ref.read(updateOptimisticProvider.notifier).arm();
        unawaited(
          ref
              .read(updatesRepositoryProvider)
              .fetchUpdates()
              .catchError((Object _) {}),
        );
        ref.invalidate(categoryControllerProvider);
        ref.invalidate(libraryMangaListProvider);
      },
    );

void _openLibraryOrganizer(BuildContext context) {
  if (!context.mounted) return;
  if (context.windowSizeClass >= WindowSizeClass.medium) {
    Scaffold.of(context).openEndDrawer();
  } else {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: context.theme.bottomSheetTheme.shape ??
          RoundedRectangleBorder(borderRadius: KBorderRadius.rT16.radius),
      clipBehavior: Clip.hardEdge,
      builder: (_) => const LibraryMangaOrganizer(),
      sheetAnimationStyle: context.motionStyle,
    );
  }
}

/// Build under DefaultTabController so the toolbar and strip share the body's tab index.
Widget _desktopLibraryHeader({
  required VoidCallback onOpenOrganizer,
  required List<Widget> trailing,
  Widget? tabStrip,
}) => Builder(
  builder: (context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      DesktopLibraryToolbar(
        onOpenOrganizer: onOpenOrganizer,
        trailing: trailing,
      ),
      ?tabStrip,
    ],
  ),
);

/// Empty and error states still need the desktop bar; random entry needs a library to pick from.
Widget _emptyLibraryTopBarSlot(WidgetRef ref, {required Widget child}) {
  final trailing = <Widget>[
    SyncYomiSyncButton(onSynced: () => _refreshLibraryAfterSync(ref)),
    UpdateStatusPopupMenu(getCategory: () => null, showDuplicatesButton: true),
  ];
  return Builder(
    builder: (context) {
      if (!context.usesDesktopShell) return child;
      return Scaffold(
        endDrawerEnableOpenDragGesture: false,
        endDrawer: Drawer(
          width: kDrawerWidth,
          shape: context.theme.drawerTheme.shape ?? const RoundedRectangleBorder(),
          child: const LibraryMangaOrganizer(),
        ),
        body: Builder(
          builder: (context) => TopBarSlot(
            content: DesktopLibraryToolbar(
              onOpenOrganizer: () => _openLibraryOrganizer(context),
              trailing: trailing,
            ),
            minWidth: libraryTopBarSlotMinWidth(trailing.length),
            preferredWidth: libraryTopBarSlotPreferredWidth(
              context,
              trailing.length,
            ),
            child: child,
          ),
        ),
      );
    },
  );
}

/// Recheck after builds as refresh can change header extent without a scroll event.
/// Missing or zero-height search bars are not hidden; this avoids two visible fields.
bool _useIsSearchBarHidden(
  ScrollController controller,
  GlobalKey searchBarKey,
) {
  final context = useContext();
  final isHidden = useState(false);
  final evaluate = useCallback(() {
    final box = searchBarKey.currentContext?.findRenderObject() as RenderBox?;
    final height = (box != null && box.hasSize) ? box.size.height : 0.0;
    final offset = controller.hasClients ? controller.offset : 0.0;
    isHidden.value = height > 0 && offset >= height - 4;
  }, [controller, searchBarKey]);
  useEffect(() {
    controller.addListener(evaluate);
    return () => controller.removeListener(evaluate);
  }, [controller, evaluate]);
  useEffect(() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) evaluate();
    });
    return null;
  });
  return isHidden.value;
}


class _DefaultLibraryScreen extends ConsumerWidget {
  const _DefaultLibraryScreen({required this.categoryId});
  final int categoryId;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(libraryPersistentSearchBarProvider).ifNull()
      ? _DefaultLibraryStickySearch(categoryId: categoryId)
      : _DefaultLibraryToggledSearch(categoryId: categoryId);
}

class _DefaultLibraryToggledSearch extends HookConsumerWidget {
  const _DefaultLibraryToggledSearch({required this.categoryId});
  final int categoryId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.watch(toastProvider);
    final categoryList = ref.watch(libraryShownCategoryListProvider);
    final searchToggled = useState(false);
    final selectedId = useRef(categoryId);
    final scaffoldKey = useMemoized(GlobalKey<ScaffoldState>.new);
    useEffect(() {
      selectedId.value = categoryId;
      return null;
    }, [categoryId]);
    final style =
        ref.watch(libraryGroupStyleKeyProvider) ?? LibraryGroupStyle.tabs;
    final categoryTabsOn = ref.watch(categoryTabsProvider).ifNull(true);
    final showAllCategories = ref
        .watch(sectionHeadersShowAllCategoriesProvider)
        .ifNull(false);
    final useTabs = _useTabs(style, showAllCategories);
    final eInkTabs = useTabs && ref.watch(eInkModeProvider).ifNull();
    final showTabBar = eInkTabs || _showTabBar(style, categoryTabsOn);
    final showInlineHeaders =
        !eInkTabs && _showInlineHeaders(style, showAllCategories);
    final showCounts = ref.watch(categoryNumberOfItemsProvider).ifNull(false);
    final phone = context.windowSizeClass == WindowSizeClass.compact;
    final showSearch =
        searchToggled.value || ref.watch(libraryQueryProvider).isNotBlank;
    final desktop = context.usesDesktopShell;
    final topBar = showsMergedTopBar(context);
    useEffect(() {
      categoryList.showToastOnError(toast, withMicrotask: true);
      return;
    }, [categoryList.value]);

    return categoryList.showUiWhenData(
      context,
      loadingWidget: const OfflineViewLoading(),
      offlineEscapeHatch: true,
      (data) {
        if (data.isBlank) {
          return _emptyLibraryTopBarSlot(
            ref,
            child: Emoticons(
              title: context.l10n.noVisibleCategories,
              button: TextButton(
                onPressed: () => const EditCategoriesRoute().push(context),
                child: Text(context.l10n.categories),
              ),
            ),
          );
        } else {
          final tabs = _defaultLibraryTabs(
            context,
            ref,
            data!,
            style: style,
          );
          final sections = _tabSections(tabs);
          return DefaultTabController(
            // Recreate the controller when categories change; active drags must not retain disposed animations.
            key: ValueKey('categories-${tabs.map((c) => c.id).join(',')}'),
            length: tabs.length,
            animationDuration: context.reduceMotion
                ? Duration.zero
                : kTabScrollDuration,
            // Route params are category IDs, not visible-tab indices; hidden/empty categories shift positions.
            initialIndex: max(
              0,
              tabs.indexWhere((c) => c.id == selectedId.value),
            ),
            child: Scaffold(
              key: scaffoldKey,
              appBar: desktop
                  ? null
                  : AppBar(
                      title: phone || !showSearch
                          ? _LibraryTitle(sections: sections)
                          : SizedBox(
                              width: context.windowSizeClass >=
                                      WindowSizeClass.expanded
                                  ? context.widthScale(scale: .5)
                                  : null,
                              child: Padding(
                                padding: KEdgeInsets.h16v4.size,
                                child: SearchField(
                                  initialText: ref.read(libraryQueryProvider),
                                  highlightDsl: true,
                                  // Programmatic tag searches must not steal focus and open the keyboard.
                                  autofocus: searchToggled.value,
                                  onChanged: (val) => ref
                                      .read(libraryQueryProvider.notifier)
                                      .update(val),
                                  onClose: () => searchToggled.value = false,
                                  actions: [
                                    IconButton(
                                      icon: const Icon(
                                        FluentIcons.question_circle_24_regular,
                                      ),
                                      tooltip: context.l10n.searchTips,
                                      onPressed: () => showSearchTips(context),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                      actions: showSearch && !phone
                          ? const [SizedBox.shrink()]
                          : [
                              if (phone) ...[
                                const PhoneSearchClearFilter(
                                  origin: PhoneSearchOrigin.library,
                                ),
                                const PhoneSearchEntry(
                                  origin: PhoneSearchOrigin.library,
                                ),
                              ] else
                                IconButton(
                                  onPressed: () => searchToggled.value = true,
                                  icon: const Icon(FluentIcons.search_24_regular),
                                ),
                              _organizerButton(),
                              SyncYomiSyncButton(
                                onSynced: () => _refreshLibraryAfterSync(ref),
                              ),
                              Builder(
                                builder: (context) {
                                  return UpdateStatusPopupMenu(
                                    // Section headers and All have no single category, so update the whole library.
                                    getCategory: () =>
                                        useTabs && tabs.isNotEmpty
                                        ? tabs[DefaultTabController.of(
                                            context,
                                          ).index].category
                                        : null,
                                    showDuplicatesButton: true,
                                  );
                                },
                              ),
                            ],
                    ),
              endDrawerEnableOpenDragGesture: false,
              endDrawer: Drawer(
                width: kDrawerWidth,
                shape: context.theme.drawerTheme.shape ??
                    const RoundedRectangleBorder(),
                child: const LibraryMangaOrganizer(),
              ),
              body: Builder(
                builder: (bodyContext) {
                  // Capture this controller: shell-bar content lives outside its DefaultTabController.
                  final tabController = DefaultTabController.of(bodyContext);
                  final trailing = <Widget>[
                    LibraryRandomEntryButton(libraryContext: bodyContext),
                    SyncYomiSyncButton(
                      onSynced: () => _refreshLibraryAfterSync(ref),
                    ),
                    UpdateStatusPopupMenu(
                      // Section headers and All have no single category, so update the whole library.
                      getCategory: () => useTabs && tabs.isNotEmpty
                          ? tabs[tabController.index].category
                          : null,
                      showDuplicatesButton: true,
                    ),
                  ];
                  final tabStrip = _desktopLibraryStrip(
                    bodyContext,
                    ref,
                    showTabs: showTabBar && tabs.length.isGreaterThan(1),
                    categoryTabs: sections,
                  );
                  final slot = TopBarSlot(
                    content: DesktopLibraryToolbar(
                      onOpenOrganizer: () => _openLibraryOrganizer(bodyContext),
                      trailing: trailing,
                    ),
                    minWidth: libraryTopBarSlotMinWidth(trailing.length),
                    preferredWidth: libraryTopBarSlotPreferredWidth(
                      bodyContext,
                      trailing.length,
                    ),
                    child: _libraryBody(
                    ref,
                    header: topBar
                        ? tabStrip
                        : desktop
                        ? _desktopLibraryHeader(
                            onOpenOrganizer: () =>
                                _openLibraryOrganizer(bodyContext),
                            trailing: trailing,
                            tabStrip: tabStrip,
                          )
                        : showTabBar && tabs.length.isGreaterThan(1)
                        ? TabBar(
                            isScrollable: true,
                            tabs: tabs
                                .map((e) => _CategoryTab(id: e.id, name: e.name))
                                .toList(),
                            dividerColor: Colors.transparent,
                          )
                        : null,
                _groupedBody(
                  useTabs: useTabs,
                  sections: sections,
                  byCategory: true,
                  showCounts: showCounts,
                  tabViews: () => tabs.map((e) {
                    final content = CategoryMangaList(
                      key: ValueKey(e.id),
                      categoryId: e.id,
                    );
                    return showInlineHeaders
                        ? _PagedSection(
                            key: ValueKey(e.id),
                            section: (id: e.id, name: e.name),
                            byCategory: true,
                            showCount: showCounts,
                            child: content,
                          )
                        : content;
                  }).toList(),
                    ),
                  ),
                );
                  return _TabSelectionScope(
                    tabs: tabs,
                    selected: selectedId,
                    child: _libraryPageLayout(tabStrip, slot),
                  );
              },
            ),
            ),
          );
        }
      },
      refresh: () {
        ref.read(viewOfflineNowProvider.notifier).set(false);
        ref.read(serverUnreachableProvider.notifier).set(false);
        ref.invalidate(categoryControllerProvider);
      },
      wrapper: (body) => _emptyLibraryTopBarSlot(
        ref,
        child: Scaffold(
          appBar: showsMergedTopBar(context)
              ? null
              : AppBar(title: Text(context.l10n.library)),
          body: _libraryBody(ref, body),
        ),
      ),
    );
  }
}

class _DefaultLibraryStickySearch extends HookConsumerWidget {
  const _DefaultLibraryStickySearch({required this.categoryId});
  final int categoryId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.watch(toastProvider);
    final categoryList = ref.watch(libraryShownCategoryListProvider);
    final selectedId = useRef(categoryId);
    useEffect(() {
      selectedId.value = categoryId;
      return null;
    }, [categoryId]);
    final scrollController = useScrollController();
    final searchBarKey = useMemoized(() => GlobalKey());
    final scaffoldKey = useMemoized(GlobalKey<ScaffoldState>.new);
    final isSearchBarHidden = _useIsSearchBarHidden(
      scrollController,
      searchBarKey,
    );

    useEffect(() {
      categoryList.showToastOnError(toast, withMicrotask: true);
      return;
    }, [categoryList.value]);

    return categoryList.showUiWhenData(
      context,
      loadingWidget: const OfflineViewLoading(),
      offlineEscapeHatch: true,
      (data) {
        if (data.isBlank) {
          return _emptyLibraryTopBarSlot(
            ref,
            child: Scaffold(
              appBar: showsMergedTopBar(context)
                  ? null
                  : AppBar(title: Text(context.l10n.library)),
              body: Emoticons(
                title: context.l10n.noVisibleCategories,
                button: TextButton(
                  onPressed: () => const EditCategoriesRoute().push(context),
                  child: Text(context.l10n.categories),
                ),
              ),
            ),
          );
        }

        final style =
            ref.watch(libraryGroupStyleKeyProvider) ?? LibraryGroupStyle.tabs;
        final categoryTabsOn = ref.watch(categoryTabsProvider).ifNull(true);
        final showAllCategories = ref
            .watch(sectionHeadersShowAllCategoriesProvider)
            .ifNull(false);
        final useTabs = _useTabs(style, showAllCategories);
        final eInkTabs = useTabs && ref.watch(eInkModeProvider).ifNull();
        final showInlineHeaders =
            !eInkTabs && _showInlineHeaders(style, showAllCategories);
        final showCounts = ref
            .watch(categoryNumberOfItemsProvider)
            .ifNull(false);
        final tabs = _defaultLibraryTabs(
          context,
          ref,
          data!,
          style: style,
        );
        final sections = _tabSections(tabs);
        final showTabs =
            tabs.length > 1 &&
            (eInkTabs || _showTabBar(style, categoryTabsOn));
        final desktop = context.usesDesktopShell;
        final topBar = showsMergedTopBar(context);
        final phone = context.windowSizeClass == WindowSizeClass.compact;
        final einkMode = ref.watch(eInkModeProvider).ifNull();

        return DefaultTabController(
          // Recreate the controller when categories change; active drags must not retain disposed animations.
          key: ValueKey('categories-${tabs.map((c) => c.id).join(',')}'),
          length: tabs.length,
          animationDuration: context.reduceMotion
              ? Duration.zero
              : kTabScrollDuration,
          // Route params are category IDs, not visible-tab indices; hidden/empty categories shift positions.
          initialIndex: max(
            0,
            tabs.indexWhere((c) => c.id == selectedId.value),
          ),
          child: Scaffold(
            key: scaffoldKey,
            endDrawerEnableOpenDragGesture: false,
            endDrawer: Drawer(
              width: kDrawerWidth,
              shape: context.theme.drawerTheme.shape ??
                  const RoundedRectangleBorder(),
              child: const LibraryMangaOrganizer(),
            ),
            body: Builder(
              builder: (bodyContext) {
                // Capture this controller: shell-bar content lives outside its DefaultTabController.
                final tabController = DefaultTabController.of(bodyContext);
                final trailing = <Widget>[
                  LibraryRandomEntryButton(libraryContext: bodyContext),
                  SyncYomiSyncButton(
                    onSynced: () => _refreshLibraryAfterSync(ref),
                  ),
                  UpdateStatusPopupMenu(
                    getCategory: () => useTabs && tabs.isNotEmpty
                        ? tabs[tabController.index].category
                        : null,
                    showDuplicatesButton: true,
                  ),
                ];
                final tabStrip = _desktopLibraryStrip(
                  bodyContext,
                  ref,
                  showTabs: showTabs,
                  categoryTabs: sections,
                );
                final slot = TopBarSlot(
                  content: DesktopLibraryToolbar(
                    onOpenOrganizer: () => _openLibraryOrganizer(bodyContext),
                    trailing: trailing,
                  ),
                  minWidth: libraryTopBarSlotMinWidth(trailing.length),
                  preferredWidth: libraryTopBarSlotPreferredWidth(
                    bodyContext,
                    trailing.length,
                  ),
                  child: NestedScrollView(
                    controller: scrollController,
                    physics: einkMode
                        ? const NeverScrollableScrollPhysics()
                        : null,
                    headerSliverBuilder: (context, innerBoxIsScrolled) {
                      if (topBar) {
                        if (tabStrip == null) return [];
                        return [
                          SliverPersistentHeader(
                            pinned: true,
                            delegate: _SliverFixedHeaderDelegate(
                              height:
                                  kCategoryTabStripHeight +
                                  DesktopPageHeader.gap,
                              child: tabStrip,
                            ),
                          ),
                        ];
                      }
                      if (desktop) {
                        return [
                          SliverPersistentHeader(
                            pinned: true,
                            delegate: _SliverFixedHeaderDelegate(
                              height: tabStrip != null ? 64 + 44 : 64,
                        child: _desktopLibraryHeader(
                          onOpenOrganizer: () =>
                              _openLibraryOrganizer(bodyContext),
                          trailing: trailing,
                          tabStrip: tabStrip,
                        ),
                      ),
                    ),
                  ];
                }
                return [
                  SliverAppBar(
                    pinned: true,
                    floating: false,
                    title: phone || !isSearchBarHidden
                        ? _LibraryTitle(sections: sections)
                        : const _LibrarySearchBar(inAppBar: true),
                    bottom: phone
                        ? const PhoneSearchBoxBottom(
                            origin: PhoneSearchOrigin.library,
                          )
                        : null,
                    actions: [
                      _organizerButton(),
                      SyncYomiSyncButton(
                        onSynced: () => _refreshLibraryAfterSync(ref),
                      ),
                      Builder(
                        builder: (context) {
                          return UpdateStatusPopupMenu(
                            // Section headers and All have no single category, so update the whole library.
                            getCategory: () => useTabs && tabs.isNotEmpty
                                ? tabs[DefaultTabController.of(context).index]
                                    .category
                                : null,
                            showDuplicatesButton: true,
                          );
                        },
                      ),
                    ],
                  ),
                  if (!phone)
                    SliverToBoxAdapter(
                      child: KeyedSubtree(
                        key: searchBarKey,
                        child: const _LibrarySearchBar(inAppBar: false),
                      ),
                    ),
                ];
              },
              // Remove the status-bar inset inside the body MediaQuery; header slivers already consume it.
              body: Builder(
                builder: (context) => MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: _libraryBody(
                    ref,
                    header: !desktop && !topBar && showTabs
                        ? TabBar(
                            isScrollable: true,
                            tabs: tabs
                                .map((e) => _CategoryTab(id: e.id, name: e.name))
                                .toList(),
                            dividerColor: Colors.transparent,
                          )
                        : null,
                    _groupedBody(
                      useTabs: useTabs,
                      sections: sections,
                      byCategory: true,
                      showCounts: showCounts,
                      tabViews: () => tabs.map((e) {
                        final content = CategoryMangaList(
                          key: ValueKey(e.id),
                          categoryId: e.id,
                        );
                        return showInlineHeaders
                            ? _PagedSection(
                                key: ValueKey(e.id),
                                section: (id: e.id, name: e.name),
                                byCategory: true,
                                showCount: showCounts,
                                child: content,
                              )
                            : content;
                      }).toList(),
                    ),
                  ),
                ),
              ),
            ),
          );
                return _TabSelectionScope(
                  tabs: tabs,
                  selected: selectedId,
                  child: _libraryPageLayout(tabStrip, slot),
                );
        },
      ),
    ),
  );
      },
      refresh: () {
        ref.read(viewOfflineNowProvider.notifier).set(false);
        ref.read(serverUnreachableProvider.notifier).set(false);
        ref.invalidate(categoryControllerProvider);
      },
      wrapper: (body) => _emptyLibraryTopBarSlot(
        ref,
        child: Scaffold(
          appBar: showsMergedTopBar(context)
              ? null
              : AppBar(title: Text(context.l10n.library)),
          body: _libraryBody(ref, body),
        ),
      ),
    );
  }
}


class _GroupedLibraryScreen extends ConsumerWidget {
  const _GroupedLibraryScreen({required this.groupType});
  final int groupType;

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      ref.watch(libraryPersistentSearchBarProvider).ifNull()
      ? _GroupedLibraryStickySearch(groupType: groupType)
      : _GroupedLibraryToggledSearch(groupType: groupType);
}

class _GroupedLibraryToggledSearch extends HookConsumerWidget {
  const _GroupedLibraryToggledSearch({required this.groupType});
  final int groupType;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.watch(toastProvider);
    final groupedTabsAsync = ref.watch(libraryGroupedTabsProvider);
    final searchToggled = useState(false);
    final style =
        ref.watch(libraryGroupStyleKeyProvider) ?? LibraryGroupStyle.tabs;
    final categoryTabsOn = ref.watch(categoryTabsProvider).ifNull(true);
    final showAllCategories = ref
        .watch(sectionHeadersShowAllCategoriesProvider)
        .ifNull(false);
    final useTabs = _useTabs(style, showAllCategories);
    final einkMode = ref.watch(eInkModeProvider).ifNull();
    final eInkTabs = useTabs && einkMode;
    final showTabBar = eInkTabs || _showTabBar(style, categoryTabsOn);
    final showInlineHeaders =
        !eInkTabs && _showInlineHeaders(style, showAllCategories);
    final showCounts = ref.watch(categoryNumberOfItemsProvider).ifNull(false);
    final phone = context.windowSizeClass == WindowSizeClass.compact;
    final showSearch =
        searchToggled.value || ref.watch(libraryQueryProvider).isNotBlank;
    final desktop = context.usesDesktopShell;
    final topBar = showsMergedTopBar(context);
    useEffect(() {
      groupedTabsAsync.showToastOnError(toast, withMicrotask: true);
      return;
    }, [groupedTabsAsync.value]);

    return groupedTabsAsync.showUiWhenData(
      context,
      loadingWidget: const OfflineViewLoading(),
      offlineEscapeHatch: true,
      (tabs) {
        if (tabs.isEmpty) {
          return _emptyLibraryTopBarSlot(
            ref,
            child: Scaffold(
              appBar: showsMergedTopBar(context)
                  ? null
                  : AppBar(title: Text(context.l10n.library)),
              body: Emoticons(
                title: context.l10n.noVisibleCategories,
                button: TextButton(
                  onPressed: () => const EditCategoriesRoute().push(context),
                  child: Text(context.l10n.categories),
                ),
              ),
            ),
          );
        }
        return DefaultTabController(
          // Recreate the controller when tab IDs change so the selected index remains valid.
          key: ValueKey('group-$groupType-${tabs.length}'),
          length: tabs.length,
          animationDuration: context.reduceMotion
              ? Duration.zero
              : kTabScrollDuration,
          child: Scaffold(
            appBar: desktop
                ? null
                : AppBar(
                    title: phone || !showSearch
                        ? _LibraryTitle(sections: _groupSections(tabs))
                        : SizedBox(
                            width: context.windowSizeClass >=
                                    WindowSizeClass.expanded
                                ? context.widthScale(scale: .5)
                                : null,
                            child: Padding(
                              padding: KEdgeInsets.h16v4.size,
                              child: SearchField(
                                initialText: ref.read(libraryQueryProvider),
                                highlightDsl: true,
                                autofocus: searchToggled.value,
                                onChanged: (val) => ref
                                    .read(libraryQueryProvider.notifier)
                                    .update(val),
                                onClose: () => searchToggled.value = false,
                                actions: [
                                  IconButton(
                                    icon: const Icon(
                                      FluentIcons.question_circle_24_regular,
                                    ),
                                    tooltip: context.l10n.searchTips,
                                    onPressed: () => showSearchTips(context),
                                  ),
                                ],
                              ),
                            ),
                          ),
                    actions: showSearch && !phone
                        ? const [SizedBox.shrink()]
                        : [
                            if (einkMode)
                              _einkLibraryRefreshButton(context, ref),
                            if (phone) ...[
                              const PhoneSearchClearFilter(
                                origin: PhoneSearchOrigin.library,
                              ),
                              const PhoneSearchEntry(
                                origin: PhoneSearchOrigin.library,
                              ),
                            ] else
                              IconButton(
                                onPressed: () => searchToggled.value = true,
                                icon: const Icon(FluentIcons.search_24_regular),
                              ),
                            IconButton(
                              tooltip: context.l10n.migrationPickSourceTitle,
                              onPressed: () =>
                                  const MigrationSourcePickerRoute().push(
                                    context,
                                  ),
                              icon: const Icon(FluentIcons.arrow_swap_24_regular),
                            ),
                            _organizerButton(),
                            Consumer(
                              builder: (context, ref, _) =>
                                  PopupMenuButton<void>(
                                    popUpAnimationStyle:
                                        context.motionStyle,
                                    icon: const Icon(
                                      FluentIcons.more_vertical_24_regular,
                                    ),
                                    itemBuilder: (_) => [
                                      PopupMenuItem<void>(
                                        onTap: randomLibraryEntryAction(
                                          context,
                                          ref,
                                        ),
                                        child: ChapterMenuRow(
                                          icon: FluentIcons
                                              .arrow_shuffle_24_regular,
                                          label: context
                                              .l10n
                                              .openRandomEntry,
                                        ),
                                      ),
                                    ],
                                  ),
                            ),
                            SyncYomiSyncButton(
                              onSynced: () => _refreshLibraryAfterSync(ref),
                            ),
                          ],
                  ),
            endDrawerEnableOpenDragGesture: false,
            endDrawer: Drawer(
              width: kDrawerWidth,
              shape: context.theme.drawerTheme.shape ??
                  const RoundedRectangleBorder(),
              child: const LibraryMangaOrganizer(),
            ),
            body: Builder(
              builder: (bodyContext) {
                final trailing = <Widget>[
                  if (einkMode) _einkLibraryRefreshButton(bodyContext, ref),
                  LibraryRandomEntryButton(libraryContext: bodyContext),
                  IconButton(
                    tooltip: bodyContext.l10n.migrationPickSourceTitle,
                    onPressed: () =>
                        const MigrationSourcePickerRoute().push(context),
                    icon: const Icon(FluentIcons.arrow_swap_24_regular),
                  ),
                  SyncYomiSyncButton(
                    onSynced: () => _refreshLibraryAfterSync(ref),
                  ),
                ];
                final tabStrip = _desktopLibraryStrip(
                  bodyContext,
                  ref,
                  showTabs: showTabBar && tabs.length > 1,
                  groupedTabs: tabs,
                );
                final slot = TopBarSlot(
                  content: DesktopLibraryToolbar(
                    onOpenOrganizer: () => _openLibraryOrganizer(bodyContext),
                    trailing: trailing,
                  ),
                  minWidth: libraryTopBarSlotMinWidth(trailing.length),
                  preferredWidth: libraryTopBarSlotPreferredWidth(
                    bodyContext,
                    trailing.length,
                  ),
                  child: _libraryBody(
                    ref,
                    grouped: true,
                    header: topBar
                        ? tabStrip
                        : desktop
                        ? _desktopLibraryHeader(
                            onOpenOrganizer: () =>
                                _openLibraryOrganizer(bodyContext),
                            trailing: trailing,
                            tabStrip: tabStrip,
                          )
                        : showTabBar && tabs.length > 1
                        ? TabBar(
                            isScrollable: true,
                            tabs: tabs
                                .map(
                                  (t) =>
                                      _GroupTab(tab: t, showCount: showCounts),
                                )
                                .toList(),
                            dividerColor: Colors.transparent,
                          )
                        : null,
              _groupedBody(
                useTabs: useTabs,
                sections: _groupSections(tabs),
                byCategory: false,
                showCounts: showCounts,
                groupTabs: tabs,
                groupType: groupType,
                tabViews: () => tabs.map((t) {
                  final content = _GroupedMangaList(
                    key: ValueKey(t.id),
                    tabId: t.id,
                  );
                  return showInlineHeaders
                      ? _PagedSection(
                          key: ValueKey(t.id),
                          section: (id: t.id, name: t.name),
                          byCategory: false,
                          showCount: showCounts,
                          child: content,
                        )
                      : content;
                }).toList(),
              ),
            ),
          );
                return _libraryPageLayout(tabStrip, slot);
        },
      ),
    ),
  );
      },
      refresh: () {
        ref.read(viewOfflineNowProvider.notifier).set(false);
        ref.read(serverUnreachableProvider.notifier).set(false);
        ref.invalidate(libraryGroupedTabsProvider);
      },
      // Keep current tabs and their endDrawer visible while the new grouping loads.
      skipLoadingOnReload: true,
      wrapper: (body) => _emptyLibraryTopBarSlot(
        ref,
        child: Scaffold(
          appBar: showsMergedTopBar(context)
              ? null
              : AppBar(title: Text(context.l10n.library)),
          body: _libraryBody(ref, body, grouped: true),
        ),
      ),
    );
  }
}

class _GroupedLibraryStickySearch extends HookConsumerWidget {
  const _GroupedLibraryStickySearch({required this.groupType});
  final int groupType;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final toast = ref.watch(toastProvider);
    final groupedTabsAsync = ref.watch(libraryGroupedTabsProvider);
    final scrollController = useScrollController();
    final searchBarKey = useMemoized(() => GlobalKey());
    final isSearchBarHidden = _useIsSearchBarHidden(
      scrollController,
      searchBarKey,
    );
    final style =
        ref.watch(libraryGroupStyleKeyProvider) ?? LibraryGroupStyle.tabs;
    final categoryTabsOn = ref.watch(categoryTabsProvider).ifNull(true);
    final showAllCategories = ref
        .watch(sectionHeadersShowAllCategoriesProvider)
        .ifNull(false);
    final useTabs = _useTabs(style, showAllCategories);
    final einkMode = ref.watch(eInkModeProvider).ifNull();
    final eInkTabs = useTabs && einkMode;
    final showTabBar = eInkTabs || _showTabBar(style, categoryTabsOn);
    final showInlineHeaders =
        !eInkTabs && _showInlineHeaders(style, showAllCategories);
    final showCounts = ref.watch(categoryNumberOfItemsProvider).ifNull(false);
    final desktop = context.usesDesktopShell;
    final topBar = showsMergedTopBar(context);
    final phone = context.windowSizeClass == WindowSizeClass.compact;

    useEffect(() {
      groupedTabsAsync.showToastOnError(toast, withMicrotask: true);
      return;
    }, [groupedTabsAsync.value]);

    return groupedTabsAsync.showUiWhenData(
      context,
      loadingWidget: const OfflineViewLoading(),
      offlineEscapeHatch: true,
      (tabs) {
        if (tabs.isEmpty) {
          return _emptyLibraryTopBarSlot(
            ref,
            child: Scaffold(
              appBar: showsMergedTopBar(context)
                  ? null
                  : AppBar(title: Text(context.l10n.library)),
              body: Emoticons(
                title: context.l10n.noVisibleCategories,
                button: TextButton(
                  onPressed: () => const EditCategoriesRoute().push(context),
                  child: Text(context.l10n.categories),
                ),
              ),
            ),
          );
        }
        return DefaultTabController(
          // Recreate the controller when tab IDs change so the selected index remains valid.
          key: ValueKey('group-$groupType-${tabs.length}'),
          length: tabs.length,
          animationDuration: context.reduceMotion
              ? Duration.zero
              : kTabScrollDuration,
          child: Scaffold(
            endDrawerEnableOpenDragGesture: false,
            endDrawer: Drawer(
              width: kDrawerWidth,
              shape: context.theme.drawerTheme.shape ??
                  const RoundedRectangleBorder(),
              child: const LibraryMangaOrganizer(),
            ),
            body: Builder(
              builder: (bodyContext) {
                final trailing = <Widget>[
                  if (einkMode) _einkLibraryRefreshButton(bodyContext, ref),
                  LibraryRandomEntryButton(libraryContext: bodyContext),
                  SyncYomiSyncButton(
                    onSynced: () => _refreshLibraryAfterSync(ref),
                  ),
                ];
                final tabStrip = _desktopLibraryStrip(
                  bodyContext,
                  ref,
                  showTabs: showTabBar && tabs.length > 1,
                  groupedTabs: tabs,
                );
                final slot = TopBarSlot(
                  content: DesktopLibraryToolbar(
                    onOpenOrganizer: () => _openLibraryOrganizer(bodyContext),
                    trailing: trailing,
                  ),
                  minWidth: libraryTopBarSlotMinWidth(trailing.length),
                  preferredWidth: libraryTopBarSlotPreferredWidth(
                    bodyContext,
                    trailing.length,
                  ),
                  child: NestedScrollView(
                    controller: scrollController,
                    physics: einkMode
                        ? const NeverScrollableScrollPhysics()
                        : null,
                    headerSliverBuilder: (context, innerBoxIsScrolled) {
                      if (topBar) {
                        if (tabStrip == null) return [];
                        return [
                          SliverPersistentHeader(
                            pinned: true,
                            delegate: _SliverFixedHeaderDelegate(
                              height:
                                  kCategoryTabStripHeight +
                                  DesktopPageHeader.gap,
                              child: tabStrip,
                            ),
                          ),
                        ];
                      }
                      if (desktop) {
                        return [
                          SliverPersistentHeader(
                            pinned: true,
                            delegate: _SliverFixedHeaderDelegate(
                              height: tabStrip != null ? 64 + 44 : 64,
                        child: _desktopLibraryHeader(
                          onOpenOrganizer: () =>
                              _openLibraryOrganizer(bodyContext),
                          trailing: trailing,
                          tabStrip: tabStrip,
                        ),
                      ),
                    ),
                  ];
                }
                return [
                  SliverAppBar(
                    pinned: true,
                    floating: false,
                    title: phone || !isSearchBarHidden
                        ? _LibraryTitle(sections: _groupSections(tabs))
                        : const _LibrarySearchBar(inAppBar: true),
                    bottom: phone
                        ? const PhoneSearchBoxBottom(
                            origin: PhoneSearchOrigin.library,
                          )
                        : null,
                    actions: [
                      if (einkMode) _einkLibraryRefreshButton(context, ref),
                      _organizerButton(),
                            Consumer(
                              builder: (context, ref, _) =>
                                  PopupMenuButton<void>(
                                    popUpAnimationStyle:
                                        context.motionStyle,
                                    icon: const Icon(
                                      FluentIcons.more_vertical_24_regular,
                                    ),
                                    itemBuilder: (_) => [
                                      PopupMenuItem<void>(
                                        onTap: randomLibraryEntryAction(
                                          context,
                                          ref,
                                        ),
                                        child: ChapterMenuRow(
                                          icon: FluentIcons
                                              .arrow_shuffle_24_regular,
                                          label: context
                                              .l10n
                                              .openRandomEntry,
                                        ),
                                      ),
                                    ],
                                  ),
                            ),
                      SyncYomiSyncButton(
                        onSynced: () => _refreshLibraryAfterSync(ref),
                      ),
                    ],
                  ),
                  if (!phone)
                    SliverToBoxAdapter(
                      child: KeyedSubtree(
                        key: searchBarKey,
                        child: const _LibrarySearchBar(inAppBar: false),
                      ),
                    ),
                ];
              },
              // Remove the body's status-bar inset; header slivers already consume it.
              body: Builder(
                builder: (context) => MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  child: _libraryBody(
                    ref,
                    grouped: true,
                    header:
                        !desktop && !topBar && showTabBar && tabs.length > 1
                        ? TabBar(
                            isScrollable: true,
                            tabs: tabs
                                .map(
                                  (t) =>
                                      _GroupTab(tab: t, showCount: showCounts),
                                )
                                .toList(),
                            dividerColor: Colors.transparent,
                          )
                        : null,
                    _groupedBody(
                      useTabs: useTabs,
                      sections: _groupSections(tabs),
                      byCategory: false,
                      showCounts: showCounts,
                      groupTabs: tabs,
                      groupType: groupType,
                      tabViews: () => tabs.map((t) {
                        final content = _GroupedMangaList(
                          key: ValueKey(t.id),
                          tabId: t.id,
                        );
                        return showInlineHeaders
                            ? _PagedSection(
                                key: ValueKey(t.id),
                                section: (id: t.id, name: t.name),
                                byCategory: false,
                                showCount: showCounts,
                                child: content,
                              )
                            : content;
                      }).toList(),
                    ),
                  ),
                ),
              ),
            ),
          );
                return _libraryPageLayout(tabStrip, slot);
        },
      ),
    ),
  );
      },
      refresh: () {
        ref.read(viewOfflineNowProvider.notifier).set(false);
        ref.read(serverUnreachableProvider.notifier).set(false);
        ref.invalidate(libraryGroupedTabsProvider);
      },
      // Keep current tabs and their endDrawer visible while the new grouping loads.
      skipLoadingOnReload: true,
      wrapper: (body) => _emptyLibraryTopBarSlot(
        ref,
        child: Scaffold(
          appBar: showsMergedTopBar(context)
              ? null
              : AppBar(title: Text(context.l10n.library)),
          body: _libraryBody(ref, body, grouped: true),
        ),
      ),
    );
  }
}


/// Counts use the filtered list, including offline data, rather than server totalCount.
class _CategoryTab extends ConsumerWidget {
  const _CategoryTab({required this.id, required this.name});
  final int id;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showCount = ref.watch(categoryNumberOfItemsProvider).ifNull(false);
    if (!showCount) {
      return Tab(text: name);
    }
    final mangaListAsync = ref.watch(
      categoryMangaListWithQueryAndFilterProvider(categoryId: id),
    );
    final count = mangaListAsync.value?.length;
    final label = count != null ? '$name ($count)' : name;
    return Tab(text: label);
  }
}

/// Counts use the same filtered provider as the group's body.
class _GroupTab extends ConsumerWidget {
  const _GroupTab({required this.tab, required this.showCount});
  final GroupedTab tab;
  final bool showCount;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!showCount) return Tab(text: tab.name);
    final count = ref
        .watch(groupedMangaListWithQueryAndFilterProvider(tabId: tab.id))
        .value
        ?.length;
    return Tab(text: count != null ? '${tab.name} ($count)' : tab.name);
  }
}

class _PagedSection extends ConsumerWidget {
  const _PagedSection({
    super.key,
    required this.section,
    required this.byCategory,
    required this.showCount,
    required this.child,
  });

  final LibrarySection section;
  final bool byCategory;
  final bool showCount;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    var title = section.name;
    if (showCount) {
      final listAsync = byCategory
          ? ref.watch(
              categoryMangaListWithQueryAndFilterProvider(
                categoryId: section.id,
              ),
            )
          : ref.watch(
              groupedMangaListWithQueryAndFilterProvider(tabId: section.id),
            );
      final count = listAsync.value?.length;
      if (count != null) title = '$title ($count)';
    }
    return Column(
      children: [
        Container(
          height: 40,
          width: double.infinity,
          color: context.theme.colorScheme.surface,
          alignment: AlignmentDirectional.centerStart,
          padding: const EdgeInsets.symmetric(horizontal: 8)
              .onDesktopPageLine(context),
          child: Text(
            title,
            overflow: TextOverflow.ellipsis,
            style: context.theme.textTheme.titleSmall?.copyWith(
              color: context.theme.colorScheme.primary,
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

class _GroupedMangaList extends ConsumerWidget {
  const _GroupedMangaList({super.key, required this.tabId});
  final int tabId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mangaListAsync = ref.watch(
      groupedMangaListWithQueryAndFilterProvider(tabId: tabId),
    );

    return mangaListAsync.showUiWhenData(
      context,
      loadingWidget: const OfflineViewLoading(),
      offlineEscapeHatch: true,
      (data) {
        if (data == null || data.isEmpty) {
          return Emoticons(title: context.l10n.noCategoryMangaFound);
        }
        final items = data;
        if (ref.watch(eInkModeProvider).ifNull()) {
          return EinkPagedList<MangaDto>(
            items: items,
            capacityFor: (c) => libraryPageCapacity(context, ref, c),
            resetKey: Object.hash(
              libraryPagingResetKey(ref),
              tabId,
              ref.watch(libraryGroupTypeProvider),
            ),
            pageBuilder: (_, pageItems, _) => LibraryMangaGridView(
              items: pageItems,
              onOpen: (manga) => MangaRoute(mangaId: manga.id).push(context),
              onSecondaryTapAt: (manga, point) => showLibraryMangaCoverMenu(
                context: context,
                ref: ref,
                point: point,
                manga: manga,
                onOpen: () => MangaRoute(mangaId: manga.id).push(context),
                refresh: () => ref.invalidate(libraryMangaListProvider),
              ),
            ),
          );
        }
        return RefreshIndicator(
          // Grouped tabs have no single category; pull checks the whole library.
          onRefresh: () async {
            ref.read(updateOptimisticProvider.notifier).arm();
            unawaited(
              ref
                  .read(updatesRepositoryProvider)
                  .fetchUpdates()
                  .catchError((Object _) {}),
            );
            // Refresh categories too, since another client can add them between launches.
            ref.invalidate(categoryControllerProvider);
            ref.invalidate(libraryMangaListProvider);
            await ref.read(libraryMangaListProvider.future);
          },
          child: LibraryMangaGridView(
            items: items,
            onOpen: (manga) => MangaRoute(mangaId: manga.id).push(context),
            onSecondaryTapAt: (manga, point) => showLibraryMangaCoverMenu(
              context: context,
              ref: ref,
              point: point,
              manga: manga,
              onOpen: () => MangaRoute(mangaId: manga.id).push(context),
              refresh: () => ref.invalidate(libraryMangaListProvider),
            ),
          ),
        );
      },
      refresh: () {
        ref.read(viewOfflineNowProvider.notifier).set(false);
        ref.read(serverUnreachableProvider.notifier).set(false);
        ref.invalidate(libraryMangaListProvider);
      },
    );
  }
}

class _LibraryTitle extends ConsumerWidget {
  const _LibraryTitle({required this.sections});
  final List<LibrarySection> sections;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style =
        ref.watch(libraryGroupStyleKeyProvider) ?? LibraryGroupStyle.tabs;
    final showAllCategories = ref
        .watch(sectionHeadersShowAllCategoriesProvider)
        .ifNull(false);
    final isSectionHeaders = !_useTabs(style, showAllCategories);
    final visibleId = ref.watch(libraryVisibleSectionProvider);
    final visibleName = isSectionHeaders && sections.length > 1
        ? sections.firstWhereOrNull((s) => s.id == visibleId)?.name
        : null;

    final title = Text(context.l10n.library);
    if (visibleName == null) return title;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        title,
        Text(
          visibleName,
          overflow: TextOverflow.ellipsis,
          style: context.theme.textTheme.bodySmall?.copyWith(
            color: context.theme.appBarTheme.foregroundColor?.withValues(
              alpha: .7,
            ),
          ),
        ),
      ],
    );
  }
}

class _LibrarySearchBar extends ConsumerWidget {
  const _LibrarySearchBar({required this.inAppBar});
  final bool inAppBar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mangaListLoaded = ref.watch(libraryMangaListProvider).value != null;
    if (!mangaListLoaded) return const SizedBox.shrink();

    final query = ref.watch(libraryQueryProvider) ?? '';
    final field = SearchField(
      initialText: query,
      hintText: context.l10n.searchLibraryHint,
      onChanged: (val) => ref.read(libraryQueryProvider.notifier).update(val),
      onClose: () => ref.read(libraryQueryProvider.notifier).update(''),
      autofocus: false,
      actions: [
        IconButton(
          icon: const Icon(FluentIcons.question_circle_24_regular),
          tooltip: context.l10n.searchTips,
          onPressed: () => showSearchTips(context),
        ),
      ],
      highlightDsl: true,
      hintBehavior: SearchFieldHintBehavior.forceHint,
    );

    return inAppBar
        ? field
        : Padding(
            padding: const EdgeInsets.fromLTRB(11, 0, 11, 4),
            child: field,
          );
  }
}

class _SliverFixedHeaderDelegate extends SliverPersistentHeaderDelegate {
  _SliverFixedHeaderDelegate({required this.height, required this.child});
  final double height;
  final Widget child;

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: child,
    );
  }

  @override
  bool shouldRebuild(_SliverFixedHeaderDelegate oldDelegate) =>
      height != oldDelegate.height || child != oldDelegate.child;
}
