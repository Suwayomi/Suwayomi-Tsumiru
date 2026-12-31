// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';
import 'dart:math';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../constants/app_sizes.dart';
import '../../../../routes/router_config.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/launch_url_in_web.dart';
import '../../../../utils/misc/toast/toast.dart';
import '../../../../utils/motion/reduce_motion.dart';
import '../../../../utils/platform/platform_runtime.dart';
import '../../../../utils/platform/supports_local_notifications.dart';
import '../../../../utils/theme/brand.dart';
import '../../../../widgets/desktop/desktop_page_frame.dart';
import '../../../../widgets/desktop/desktop_top_bar.dart';
import '../../../../widgets/emoticons.dart';
import '../../../../widgets/shell/detail_navigation_shell_screen.dart';
import '../../../library/presentation/category/controller/edit_category_controller.dart';
import '../../../library/presentation/library/controller/library_controller.dart';
import '../../../library/presentation/library/controller/library_manga_list.dart';
import '../../../migration/presentation/screens/migration_window.dart';
import '../../../notifications/controller/notification_settings_providers.dart';
import '../../../offline/data/server_reachability.dart';
import '../../../offline/presentation/server_unreachable_banner.dart';
import '../../../settings/presentation/appearance/widgets/show_recommendations/show_recommendations_tile.dart';
import '../../domain/chapter/chapter_model.dart';
import '../../domain/manga/manga_model.dart';
import '../../widgets/chapter_actions/multi_chapters_actions_bottom_app_bar.dart';
import 'controller/manga_details_controller.dart';
import 'manga_notes_screen.dart';
import 'server_web_url.dart';
import 'widgets/big_screen_manga_details.dart';
import 'widgets/chapter_context_menu.dart';
import 'widgets/edit_manga_category_dialog.dart';
import 'widgets/manga_chapter_organizer.dart';
import 'widgets/manga_notes_dialog.dart';
import 'widgets/series_header.dart';
import 'widgets/series_info_column.dart';
import 'widgets/small_screen_manga_details.dart';

/// Refetches the library once a chapter of the series was changed on its page.
void refetchLibraryAfterChapterAction(
  ProviderContainer container, {
  required int? categoryId,
}) {
  if (!container.read(libraryMangaListProvider.exists)) return;
  container.invalidate(libraryMangaListProvider);
  if (categoryId != null) {
    container.invalidate(categoryMangaListProvider(categoryId));
  }
}

/// Refetches the library when the series left has changed since it was listed.
///
/// With [chaptersChanged] it always does, even while another refetch runs: that
/// one can predate the change, and the series kept here does not show it.
/// Otherwise waits for the series' pending request: the device copy shown
/// meanwhile lacks fields and would always look changed.
Future<void> refreshLibraryAfterMangaExit(
  ProviderContainer container, {
  required int mangaId,
  required int? categoryId,
  required bool chaptersChanged,
}) async {
  if (chaptersChanged) {
    refetchLibraryAfterChapterAction(container, categoryId: categoryId);
    return;
  }
  if (!container.read(libraryMangaListProvider.exists)) return;
  final mangaProvider = mangaWithIdProvider(mangaId: mangaId);
  // Keeps the request alive once the page is gone.
  final series = container.listen(mangaProvider, (_, _) {});
  MangaDto? fresh;
  try {
    fresh = await container.read(mangaProvider.notifier).settled();
  } catch (_) {
    // Unknown state counts as changed.
  }
  if (series.closed) return;
  series.close();
  if (!container.read(libraryMangaListProvider.exists)) return;
  final library = container.read(libraryMangaListProvider);
  // A refetch in flight, such as the reader's on exit, already brings the
  // latest state.
  if (library.isLoading) return;
  final listed = library.value?.where((m) => m.id == mangaId).firstOrNull;
  if (!shouldRefreshLibraryOnMangaExit(
    categoryId: categoryId,
    listed: listed,
    fresh: fresh,
  )) {
    return;
  }
  container.invalidate(libraryMangaListProvider);
  if (categoryId != null) {
    container.invalidate(categoryMangaListProvider(categoryId));
  }
}

class MangaDetailsScreen extends HookConsumerWidget {
  const MangaDetailsScreen({
    super.key,
    required this.mangaId,
    this.categoryId,
    this.allowMigration = true,
  });
  final int mangaId;
  final int? categoryId;
  final bool allowMigration;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mangaProvider = mangaWithIdProvider(mangaId: mangaId);
    final chapterListProvider = mangaChapterListProvider(mangaId: mangaId);
    final chapterListFilteredProvider = mangaChapterListWithFilterProvider(
      mangaId: mangaId,
    );
    final chapterListEntriesProvider = mangaChapterListEntriesProvider(
      mangaId: mangaId,
    );

    final manga = ref.watch(mangaProvider);
    final filteredChapterList = ref.watch(chapterListFilteredProvider);
    final chapterListEntries = ref.watch(chapterListEntriesProvider);
    final firstUnreadChapter = ref.watch(
      firstUnreadInFilteredChapterListProvider(mangaId: mangaId),
    );

    final infoExpansion = useMemoized(SeriesInfoExpansion.new, [mangaId]);
    useEffect(() => infoExpansion.dispose, [infoExpansion]);

    final selectedChapters = useState<Map<int, ChapterDto>>({});
    final selecting = selectedChapters.value.isNotEmpty;
    final offline = ref.watch(serverUnreachableProvider);
    final twoColumn = context.windowSizeClass >= WindowSizeClass.expanded;
    final showResumeFab =
        !twoColumn && firstUnreadChapter != null && !selecting;

    // Focus the page scope during selection so Esc clears selection before global Back.
    final pageScope = useMemoized(FocusScopeNode.new);
    useEffect(() => pageScope.dispose, [pageScope]);
    final wasSelecting = usePrevious(selecting);
    useEffect(() {
      if (selecting && wasSelecting == false) pageScope.requestFocus();
      return null;
    }, [selecting]);

    // Only the app bar listens to scroll changes, avoiding chapter-list rebuilds on scroll.
    final scrollPx = useMemoized(() => ValueNotifier<double>(0.0));
    useEffect(() => scrollPx.dispose, const []);
    final surface = context.theme.scaffoldBackgroundColor;

    // Capture the container so deferred invalidations survive screen disposal.
    final providerContainer = ProviderScope.containerOf(context, listen: false);

    final mangaRefresh = useCallback(([bool onlineFetch = false]) async {
      await ref.read(mangaProvider.notifier).refresh();
      // Screen may be disposed during the refresh → don't invalidate a dead ref.
      if (!context.mounted) return;
      // Defer invalidation past the frame; an await may resume during build.
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => providerContainer.invalidate(categoryControllerProvider),
      );
    }, [mangaProvider, providerContainer]);

    final chapterListRefresh = useCallback(
      ([bool onlineFetch = false]) async =>
          await ref.read(chapterListProvider.notifier).refresh(onlineFetch),
      [chapterListProvider],
    );

    // Whether the page was left, and whether one of its chapters was changed.
    final libraryChecked = useRef(false);
    final chaptersChanged = useRef(false);
    final afterChapterAction = useCallback(([bool onlineFetch = false]) async {
      chaptersChanged.value = true;
      // The change was saved after the page was left, so its check missed it.
      if (libraryChecked.value) {
        refetchLibraryAfterChapterAction(
          providerContainer,
          categoryId: categoryId,
        );
      }
      if (!context.mounted) return;
      await chapterListRefresh(onlineFetch);
    }, [context, chapterListRefresh, providerContainer, categoryId]);

    final refresh = useCallback(([onlineFetch = false]) async {
      // Bulk callbacks may arrive after the screen has been disposed.
      if (!context.mounted) return;
      if (onlineFetch) {
        ref
            .read(toastProvider)
            ?.show(context.l10n.updating, withMicrotask: true);
      }
      await mangaRefresh(onlineFetch);
      // mangaRefresh can return after disposal without throwing; recheck before chapterListRefresh.
      if (!context.mounted) return;
      await chapterListRefresh(onlineFetch);
      if (onlineFetch) {
        // Await the refetch result; invalidation alone cannot confirm success.
        final result = await AsyncValue.guard(
          () => ref.read(mangaProvider.future),
        );
        if (!context.mounted) return;
        if (result.hasError) {
          ref
              .read(toastProvider)
              ?.showError(context.l10n.errorSomethingWentWrong);
        } else {
          ref
              .read(toastProvider)
              ?.show(context.l10n.updateCompleted, withMicrotask: true);
        }
      }
    }, [context, mangaRefresh, chapterListRefresh]);

    useEffect(() {
      // Effect bodies run during build; invalidating a provider there throws.
      if (filteredChapterList.isNotLoading && manga.isNotLoading) {
        Future.microtask(() {
          if (context.mounted) refresh();
        });
      }
      return;
    }, []);

    void openEditCategories() => Future.microtask(() {
      if (!context.mounted) return null;
      return showDialog(
        context: context,
        builder: (context) => EditMangaCategoryDialog(mangaId: mangaId),
        animationStyle: context.motionStyle,
      );
    });

    Future<void> startSeriesMigration(
      BuildContext context,
      int mangaId,
      dynamic manga,
    ) async {
      if (manga == null) return;
      final migratedToId = await startMigration(context, mangaIds: [mangaId]);
      providerContainer.invalidate(mangaWithIdProvider(mangaId: mangaId));
      providerContainer.invalidate(mangaChapterListProvider(mangaId: mangaId));
      if (migratedToId != null && context.mounted) {
        MangaRoute(mangaId: migratedToId).pushReplacement(context);
      }
    }

    void openInBrowser(String url) =>
        launchUrlInWeb(context, url, ref.read(toastProvider));

    Future<void> shareSeries(BuildContext context, MangaDto manga) async {
      final url = manga.realUrl;
      if (url == null) return;
      if (kIsWeb || isDesktopPlatform) {
        await Clipboard.setData(ClipboardData(text: url));
        if (context.mounted) {
          ref.read(toastProvider)?.show(context.l10n.copiedToClipboard);
        }
        return;
      }
      await SharePlus.instance.share(
        ShareParams(uri: Uri.parse(url), title: manga.title),
      );
    }

    void openOnServer() {
      final url = serverMangaWebUrl(ref, mangaId);
      if (url != null) openInBrowser(url);
    }

    void openMangaNotes(BuildContext context, MangaDto manga) {
      final dialog = MangaNotesDialog(
        mangaId: mangaId,
        seriesTitle: manga.title,
        initialNotes: manga.webUiNotes ?? '',
        existingMetas: {for (final m in manga.meta) m.key: m.value},
      );
      if (twoColumn) {
        showDialog(
          context: context,
          builder: (_) => dialog,
          animationStyle: context.motionStyle,
        );
      } else {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => MangaNotesScreen(
              mangaId: mangaId,
              seriesTitle: manga.title,
              initialNotes: manga.webUiNotes ?? '',
              existingMetas: {for (final m in manga.meta) m.key: m.value},
            ),
          ),
        );
      }
    }

    // Popping the detail shell can dispose this screen without a route pop; run exit bookkeeping once.
    void refreshLibraryAfterExit() {
      if (libraryChecked.value) return;
      libraryChecked.value = true;
      // Defer off the pop's build phase (Riverpod-3 modify-during-build).
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(
          refreshLibraryAfterMangaExit(
            providerContainer,
            mangaId: mangaId,
            categoryId: categoryId,
            chaptersChanged: chaptersChanged.value,
          ),
        ),
      );
    }

    useEffect(() => refreshLibraryAfterExit, const []);

    final topBar = showsMergedTopBar(context);
    final page = PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) refreshLibraryAfterExit();
      },
      child: manga.showUiWhenData(
        context,
        (data) {
          // Medium windows suppress the page AppBar, so the shell slot must carry its controls.
          final inLibrary = data?.user.inLibrary.ifNull() ?? false;
          final muted = ref.watch(
            mangaMuteNotificationsProvider(mangaId: mangaId),
          );
          final newChaptersOn = ref
              .watch(notificationsNewChaptersEnabledProvider)
              .ifNull();
          final showMute =
              inLibrary &&
              data != null &&
              supportsLocalNotifications &&
              newChaptersOn;
          Future<void> toggleMute() async {
            final ok = await ref
                .read(mangaMuteNotificationsProvider(mangaId: mangaId).notifier)
                .setMuted(!muted);
            if (!context.mounted || ok == null) return;
            if (ok) {
              ref
                  .read(toastProvider)
                  ?.show(
                    muted
                        ? context.l10n.notificationsOnForSeries
                        : context.l10n.notificationsMutedForSeries,
                  );
            } else {
              ref
                  .read(toastProvider)
                  ?.showError(context.l10n.errorSomethingWentWrong);
            }
          }
          final selectionActions = [
            IconButton(
              onPressed: () {
                final chapterList = [...?filteredChapterList.value];
                selectedChapters.value = ({
                  for (ChapterDto i in chapterList) i.id: i,
                });
              },
              icon: const Icon(FluentIcons.select_all_on_24_regular),
            ),
            IconButton(
              onPressed: () {
                final chapterList = [...?filteredChapterList.value];
                selectedChapters.value = ({
                  for (ChapterDto i in chapterList)
                    if (!selectedChapters.value.containsKey(i.id)) i.id: i,
                });
              },
              icon: const Icon(FluentIcons.arrow_swap_24_regular),
            ),
            MultiSelectPopupButton(
              filteredChapterList: filteredChapterList,
              selectedChapters: selectedChapters,
            ),
          ];
          final pageActions = [
            if (twoColumn && inLibrary && data != null)
              IconButton(
                tooltip: context.l10n.notes,
                icon: const Icon(FluentIcons.note_edit_24_regular),
                onPressed: () => openMangaNotes(context, data),
              ),
            if (twoColumn && showMute)
              IconButton(
                tooltip: muted
                    ? context.l10n.unmuteNotifications
                    : context.l10n.muteNotifications,
                icon: Icon(
                  muted
                      ? FluentIcons.alert_off_24_regular
                      : FluentIcons.alert_24_regular,
                ),
                onPressed: toggleMute,
              ),
            if (twoColumn && inLibrary && allowMigration)
              IconButton(
                tooltip: context.l10n.migrate,
                icon: const Icon(FluentIcons.arrow_swap_24_regular),
                onPressed: () => startSeriesMigration(context, mangaId, data),
              ),
            if (inLibrary)
              IconButton(
                tooltip: context.l10n.editCategory,
                icon: const Icon(FluentIcons.tag_24_regular),
                onPressed: openEditCategories,
              ),
            if (twoColumn && data?.realUrl != null)
              IconButton(
                tooltip: context.l10n.share,
                icon: const Icon(FluentIcons.share_24_regular),
                onPressed: () => shareSeries(context, data!),
              ),
            if (!twoColumn)
              IconButton(
                onPressed: () => showMangaChapterOrganizer(
                  context,
                  mangaId: mangaId,
                ),
                icon: const Icon(FluentIcons.filter_24_regular),
              ),
            if (!twoColumn)
              PopupMenuButton(
                shape: context.theme.popupMenuTheme.shape ??
                    RoundedRectangleBorder(
                      borderRadius: KBorderRadius.r16.radius,
                    ),
                icon: const Icon(FluentIcons.more_vertical_24_regular),
                itemBuilder: (context) => [
                  if (ref.watch(showRecommendationsProvider).ifNull(true) &&
                      ref.watch(recommendsInOverflowProvider).ifNull(false))
                    PopupMenuItem(
                      onTap: () => RecommendsRoute(
                        mangaId: mangaId,
                        mangaTitle: data?.title,
                      ).push(context),
                      child: ChapterMenuRow(
                        icon: FluentIcons.lightbulb_24_regular,
                        label: context.l10n.seeRecommendations,
                      ),
                    ),
                  if (inLibrary && data != null)
                    PopupMenuItem(
                      onTap: () => openMangaNotes(context, data),
                      child: ChapterMenuRow(
                        icon: FluentIcons.note_edit_24_regular,
                        label: context.l10n.notes,
                      ),
                    ),
                  if (showMute)
                    PopupMenuItem(
                      onTap: toggleMute,
                      child: ChapterMenuRow(
                        icon: muted
                            ? FluentIcons.alert_24_regular
                            : FluentIcons.alert_off_24_regular,
                        label: muted
                            ? context.l10n.unmuteNotifications
                            : context.l10n.muteNotifications,
                      ),
                    ),
                  if (inLibrary && allowMigration)
                    PopupMenuItem(
                      onTap: () => startSeriesMigration(context, mangaId, data),
                      child: ChapterMenuRow(
                        icon: FluentIcons.arrow_swap_24_regular,
                        label: context.l10n.migrate,
                      ),
                    ),
                  if (data?.realUrl != null)
                    PopupMenuItem(
                      onTap: () => shareSeries(context, data!),
                      child: ChapterMenuRow(
                        icon: FluentIcons.share_24_regular,
                        label: context.l10n.share,
                      ),
                    ),
                  if (data?.realUrl.isNotBlank == true)
                    PopupMenuItem(
                      onTap: () =>
                          openServerWebView(context, ref, data?.realUrl),
                      child: ChapterMenuRow(
                        icon: FluentIcons.globe_24_regular,
                        label: context.l10n.webView,
                      ),
                    ),
                  PopupMenuItem(
                    onTap: () => refresh(true),
                    child: ChapterMenuRow(
                      icon: FluentIcons.arrow_clockwise_24_regular,
                      label: context.l10n.refresh,
                    ),
                  ),
                  if (data?.realUrl != null)
                    PopupMenuItem(
                      onTap: () => openInBrowser(data!.realUrl!),
                      child: ChapterMenuRow(
                        icon: FluentIcons.open_24_regular,
                        label: context.l10n.openSourceInBrowser,
                      ),
                    ),
                  PopupMenuItem(
                    onTap: openOnServer,
                    child: ChapterMenuRow(
                      icon: FluentIcons.server_24_regular,
                      label: context.l10n.openOnServer,
                    ),
                  ),
                ],
                popUpAnimationStyle: context.motionStyle,
              ),
          ];
          final scaffold = FocusScope(
            node: pageScope,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent &&
                  event.logicalKey == LogicalKeyboardKey.escape &&
                  selectedChapters.value.isNotEmpty) {
                selectedChapters.value = {};
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Scaffold(
              extendBodyBehindAppBar:
                  !twoColumn && selectedChapters.value.isEmpty && !offline,
              appBar: topBar
                  ? null
                  : selectedChapters.value.isNotEmpty && !twoColumn
                  ? AppBar(
                      leading: IconButton(
                        onPressed: () => selectedChapters.value = ({}),
                        icon: const Icon(FluentIcons.dismiss_24_regular),
                      ),
                      title: Text(
                        context.l10n.numSelected(selectedChapters.value.length),
                      ),
                      actions: selectionActions,
                    )
                  : PreferredSize(
                      preferredSize: const Size.fromHeight(kToolbarHeight),
                      child: ValueListenableBuilder<double>(
                        valueListenable: scrollPx,
                        builder: (context, px, _) {
                          final t = (px / 160).clamp(0.0, 1.0);
                          return AppBar(
                            leading: detailNavigationBackButton(context),
                            backgroundColor: twoColumn
                                ? surface
                                : Color.lerp(Colors.transparent, surface, t),
                            elevation: 0,
                            scrolledUnderElevation: 0,
                            flexibleSpace:
                                twoColumn ||
                                    t >= 1 ||
                                    BrandColors.of(context).flat
                                ? null
                                : DecoratedBox(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [
                                          Colors.black.withValues(
                                            alpha: 0.45 * (1 - t),
                                          ),
                                          Colors.transparent,
                                        ],
                                      ),
                                    ),
                                  ),
                            // Tablets show the title beside the cover, so a
                            // second one in the bar would duplicate it.
                            title: twoColumn
                                ? SeriesAppBarTitle(
                                    title: data?.title ?? context.l10n.manga,
                                  )
                                : Opacity(
                                    opacity: t,
                                    child: Text(
                                      data?.title ?? context.l10n.manga,
                                    ),
                                  ),
                            actions: pageActions,
                          );
                        },
                      ),
                    ),
              endDrawerEnableOpenDragGesture: false,
              floatingActionButton: showResumeFab
                  ? BrandFab(
                      label: Text(
                        data?.user.lastReadChapter?.hasReadingProgress == true
                            ? context.l10n.resume
                            : context.l10n.start,
                      ),
                      icon: const Icon(FluentIcons.play_24_regular),
                      onPressed: () {
                        ReaderRoute(
                          mangaId: firstUnreadChapter.mangaId,
                          chapterId: firstUnreadChapter.id,
                          showReaderLayoutAnimation: true,
                        ).push(context);
                      },
                    )
                  : null,
              // Keep the banner above content so it cannot cover the hero image.
              body: Column(
                children: [
                  ServerUnreachableBanner(onRetry: refresh),
                  Expanded(
                    child: Stack(
                      children: [
                        NotificationListener<ScrollNotification>(
                          onNotification: (n) {
                            if (n.metrics.axis == Axis.vertical) {
                              scrollPx.value = n.metrics.pixels;
                            }
                            return false;
                          },
                          child: data != null
                              ? twoColumn
                                    ? BigScreenMangaDetails(
                                        expansion: infoExpansion,
                                        chapterList: chapterListEntries,
                                        manga: data,
                                        mangaId: mangaId,
                                        onRefresh: refresh,
                                        onDescriptionRefresh: mangaRefresh,
                                        onMigrate: allowMigration
                                            ? () => startSeriesMigration(
                                                context,
                                                mangaId,
                                                data,
                                              )
                                            : null,
                                        onListRefresh: afterChapterAction,
                                        selectedChapters: selectedChapters,
                                      )
                                    : SmallScreenMangaDetails(
                                        showResumeFab: showResumeFab,
                                        chapterList: chapterListEntries,
                                        manga: data,
                                        mangaId: mangaId,
                                        onRefresh: refresh,
                                        onDescriptionRefresh: mangaRefresh,
                                        onMigrate: allowMigration
                                            ? () => startSeriesMigration(
                                                context,
                                                mangaId,
                                                data,
                                              )
                                            : null,
                                        onListRefresh: afterChapterAction,
                                        selectedChapters: selectedChapters,
                                      )
                              : Emoticons(
                                  title: context.l10n.noMangaFound,
                                  button: TextButton(
                                    onPressed: refresh,
                                    child: Text(context.l10n.refresh),
                                  ),
                                ),
                        ),
                        if (selectedChapters.value.isNotEmpty && !twoColumn)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: MultiChaptersActionsBottomAppBar(
                              afterOptionSelected: afterChapterAction,
                              selectedChapters: selectedChapters,
                              chapterList: filteredChapterList.value,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
          final selectingSlot = !twoColumn && selectedChapters.value.isNotEmpty;
          return titleTopBarSlot(
            topBar: topBar,
            slotKey: selectingSlot ? 'selection' : 'default',
            leading: selectingSlot
                ? IconButton(
                    onPressed: () => selectedChapters.value = ({}),
                    icon: const Icon(FluentIcons.dismiss_24_regular),
                  )
                : detailNavigationBackButton(context),
            title: selectingSlot
                ? Text(context.l10n.numSelected(selectedChapters.value.length))
                : twoColumn
                ? SeriesAppBarTitle(title: data?.title ?? context.l10n.manga)
                : Text(data?.title ?? context.l10n.manga),
            actions: selectingSlot ? selectionActions : pageActions,
            child: scaffold,
          );
        },
        refresh: refresh,
        wrapper: (body) {
          final topBar = showsMergedTopBar(context);
          final title = Text(context.l10n.manga);
          final scaffold = Scaffold(
            appBar: topBar ? null : AppBar(title: title),
            body: body,
          );
          return titleTopBarSlot(
            topBar: topBar,
            leading: detailNavigationBackButton(context),
            title: title,
            child: scaffold,
          );
        },
        skipLoadingOnReload: true,
      ),
    );
    return DesktopPageLayoutScope(
      layout: DesktopPageLayout.fullBleed,
      child: page,
    );
  }
}

class MultiSelectPopupButton extends StatelessWidget {
  const MultiSelectPopupButton({
    super.key,
    required this.filteredChapterList,
    required this.selectedChapters,
  });

  final AsyncValue<List<ChapterDto>?> filteredChapterList;
  final ValueNotifier<Map<int, ChapterDto>> selectedChapters;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton(
      shape: context.theme.popupMenuTheme.shape ??
          RoundedRectangleBorder(borderRadius: KBorderRadius.r16.radius),
      icon: const Icon(FluentIcons.more_vertical_24_regular),
      itemBuilder: (context) => [
        PopupMenuItem(
          onTap: () {
            List<ChapterDto> chapterList = [...?filteredChapterList.value];
            final lastId = selectedChapters.value.keys.last;
            final lastIndex = chapterList.lastIndexWhere(
              (chapter) => chapter.id == lastId,
            );
            final maxIndex = min(chapterList.length, lastIndex + 10);
            selectedChapters.value = ({
              ...selectedChapters.value,
              for (int i = lastIndex + 1; i < maxIndex; i++)
                chapterList[i].id: chapterList[i],
            });
          },
          child: Text(context.l10n.selectNext10),
        ),
        PopupMenuItem(
          onTap: () {
            final chapterList = [...?filteredChapterList.value];

            selectedChapters.value = ({
              for (ChapterDto i in chapterList)
                if (!i.user.isRead.ifNull()) i.id: i,
            });
          },
          child: ChapterMenuRow(
            icon: FluentIcons.multiselect_ltr_24_regular,
            label: context.l10n.selectUnread,
          ),
        ),
        PopupMenuItem(
          onTap: () {
            final chapterList = [...?filteredChapterList.value];
            final selectedChapterIds = selectedChapters.value.keys.toList(
              growable: false,
            );
            final firstSelectedIndex = chapterList.indexWhere(
              (chapter) => chapter.id == selectedChapterIds.firstOrNull,
            );
            final lastSelectedIndex = chapterList.indexWhere(
              (chapter) => chapter.id == selectedChapterIds.lastOrNull,
            );
            final firstIndex = min(firstSelectedIndex, lastSelectedIndex);
            final lastIndex = max(firstSelectedIndex, lastSelectedIndex);

            selectedChapters.value = ({
              for (int i = firstIndex; i <= lastIndex; i++)
                chapterList[i].id: chapterList[i],
            });
          },
          child: Text(context.l10n.selectInBetween),
        ),
        PopupMenuItem(
          onTap: () {
            final chapterList = [...?filteredChapterList.value];
            final selectedIds = selectedChapters.value.keys.toSet();
            final anchorIndex = chapterList.indexWhere(
              (c) => selectedIds.contains(c.id),
            );
            if (anchorIndex < 0) return;
            selectedChapters.value = {
              ...selectedChapters.value,
              for (int i = anchorIndex + 1; i < chapterList.length; i++)
                chapterList[i].id: chapterList[i],
            };
          },
          child: Text(context.l10n.selectBelow),
        ),
      ],
      popUpAnimationStyle: context.motionStyle,
    );
  }
}
