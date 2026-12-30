// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../routes/router_config.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/misc/toast/toast.dart';
import '../../../../utils/motion/reduce_motion.dart';
import '../../../../widgets/confirm_bulk_download_dialog.dart';
import '../../../../widgets/download_presets_menu.dart';
import '../../../../widgets/eink_paging/eink_paged_list.dart';
import '../../../../widgets/emoticons.dart';
import '../../../../widgets/selection_action_bar.dart';
import '../../../../widgets/shell/update_banner_state.dart';
import '../../../account/data/account_providers.dart';
import '../../../auth/data/auth_credentials_store.dart';
import '../../../manga_book/data/downloads/downloads_repository.dart';
import '../../../manga_book/data/manga_book/manga_book_repository.dart';
import '../../../manga_book/data/updates/updates_repository.dart';
import '../../../manga_book/domain/chapter/chapter_download_presets.dart';
import '../../../manga_book/domain/chapter/chapter_model.dart';
import '../../../manga_book/domain/manga/manga_model.dart';
import '../../../manga_book/presentation/manga_details/controller/scanlator_dedup.dart';
import '../../../migration/presentation/screens/migration_window.dart';
import '../../../offline/data/offline_repository.dart';
import '../../../offline/data/server_reachability.dart';
import '../../../offline/presentation/offline_view_loading.dart';
import '../../../settings/presentation/appearance/widgets/eink_mode/eink_mode_settings.dart';
import '../../data/default_category.dart';
import 'controller/library_controller.dart';
import 'controller/library_manga_list.dart';
import 'widgets/library_manga_cover_menu.dart';
import 'widgets/library_manga_grid_view.dart';

List<int> serverDownloadIds(
  List<ChapterDto>? chapters, {
  DownloadPreset preset = DownloadPreset.all,
  List<String> preferredScanlators = const [],
}) {
  final candidates = chapters ?? const <ChapterDto>[];
  final filtered = preset == DownloadPreset.all
      ? candidates
      : filterPreferredScanlators(candidates, preferredScanlators);
  return chaptersToQueueForPreset([
    for (final chapter in filtered)
      ChapterDownloadCandidate(
        id: chapter.id,
        chapterNumber: chapter.chapterNumber,
        isRead: chapter.user.isRead,
        isDownloaded: chapter.user.isDownloaded,
      ),
  ], preset);
}

class CategoryMangaList extends HookConsumerWidget {
  const CategoryMangaList({super.key, required this.categoryId});
  final int categoryId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canDownload = ref
        .watch(settledAccountAccessProvider)
        .allows(Enum$UserPermission.DOWNLOAD_CHAPTERS);
    final einkMode = ref.watch(eInkModeProvider).ifNull();
    final provider = categoryMangaListWithQueryAndFilterProvider(
      categoryId: categoryId,
    );
    final mangaList = ref.watch(provider);
    refresh() => ref.invalidate(categoryMangaListProvider(categoryId));
    useEffect(() {
      // Effects run during build, when provider invalidation is forbidden.
      if (mangaList.isNotLoading) {
        Future.microtask(() {
          if (context.mounted) refresh();
        });
      }
      return;
    }, []);

    final selection = useState<Set<int>>(const {});
    final lastSelectedId = useState<int?>(null);
    final selecting = selection.value.isNotEmpty;
    useEffect(() {
      if (!selecting) lastSelectedId.value = null;
      return null;
    }, [selecting]);
    void toggle(int id) {
      final next = {...selection.value};
      if (next.add(id)) {
        lastSelectedId.value = id;
      } else {
        next.remove(id);
        if (next.isEmpty) lastSelectedId.value = null;
      }
      selection.value = next;
    }

    void open(MangaDto manga) {
      if (selecting) {
        toggle(manga.id);
      } else {
        MangaRoute(mangaId: manga.id, categoryId: categoryId).push(context);
      }
    }

    Future<void> markSelection(bool read) => markLibraryMangasRead(
      context,
      ref,
      ids: selection.value.toList(),
      read: read,
      refresh: refresh,
      clearSelection: () => selection.value = const {},
    );

    return mangaList.showUiWhenData(
      // Each tab loads independently and needs its own offline escape hatch.
      loadingWidget: const OfflineViewLoading(),
      offlineEscapeHatch: true,
      context,
      (data) {
        if (data.isBlank) {
          return Emoticons(
            title: context.l10n.noCategoryMangaFound,
            button: TextButton(
              onPressed: refresh,
              child: Text(context.l10n.refresh),
            ),
          );
        }
        final items = data!;
        Widget buildGrid(List<MangaDto> visibleItems) => LibraryMangaGridView(
          items: visibleItems,
          selection: selection.value,
          onOpen: open,
          onLongPress: (manga) => toggle(manga.id),
          onSecondaryTapAt: (manga, point) {
            if (selecting) {
              toggle(manga.id);
              return;
            }
            showLibraryMangaCoverMenu(
              context: context,
              ref: ref,
              point: point,
              manga: manga,
              onOpen: () => open(manga),
              onSelect: () => toggle(manga.id),
              refresh: refresh,
            );
          },
          linkLocationFor: (manga) =>
              MangaRoute(mangaId: manga.id, categoryId: categoryId).location,
        );

        final selectionBar = selecting
            ? _SelectionBar(
                    count: selection.value.length,
                    onSelectAll: () =>
                        selection.value = {for (final m in items) m.id},
                    onClear: () {
                      selection.value = const {};
                      lastSelectedId.value = null;
                    },
                    onMarkRead: () => markSelection(true),
                    onMarkUnread: () => markSelection(false),
                    showKeepOffline: ref.watch(offlineEnabledProvider),
                    onKeepOffline: !canDownload || !ref.watch(offlineEnabledProvider)
                        ? null
                        : () => keepLibraryMangasOffline(
                            context,
                            ref,
                            ids: selection.value.toList(),
                            items: items,
                            clearSelection: () => selection.value = const {},
                          ),
                    onDownloadToServer: !canDownload
                        ? null
                        : (preset) async {
                            final current = ref
                                .read(authCredentialsStoreProvider.notifier)
                                .captureSession();
                            final ids = selection.value.toList();
                            final library =
                                ref.read(libraryMangaListProvider).value ??
                                items;
                            final preferences = {
                              for (final manga in library)
                                if (ids.contains(manga.id))
                                  manga.id: manga
                                      .metaData
                                      .effectivePreferredScanlators,
                            };
                            if (ids.length > 1 &&
                                !await confirmBulkDownload(
                                  context,
                                  summary: '${ids.length} series',
                                  toDevice: false,
                                  downloadDescription: context.l10n
                                      .bulkDownloadPresetDescription(
                                        downloadPresetLabel(context, preset),
                                      ),
                                )) {
                              return;
                            }
                            if (!context.mounted || !current()) return;
                            selection.value = const {};
                            final repo = ref.read(mangaBookRepositoryProvider);
                            final dl = ref.read(downloadsRepositoryProvider);
                            if (!context.mounted || !current()) return;
                            var queuedAny = false;
                            final result = await AsyncValue.guard(() async {
                              for (final id in ids) {
                                if (!context.mounted || !current()) return;
                                final chapters = await repo.getChapterList(id);
                                if (!context.mounted || !current()) return;
                                final chapterIds = serverDownloadIds(
                                  chapters,
                                  preset: preset,
                                  preferredScanlators:
                                      preferences[id] ?? const [],
                                );
                                if (chapterIds.isNotEmpty) {
                                  await dl.addChaptersBatchToDownloadQueue(
                                    chapterIds,
                                  );
                                  queuedAny = true;
                                }
                              }
                            });
                            if (!context.mounted || !current()) return;
                            if (result.hasError) {
                              result.showToastOnError(ref.read(toastProvider));
                              return;
                            }
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  queuedAny
                                      ? 'Downloading ${ids.length} series to server'
                                      : context.l10n.nothingToDownload,
                                ),
                              ),
                              snackBarAnimationStyle:
                                  context.snackBarMotionStyle,
                            );
                          },
                    onEditCategories: () async {
                      final selected = items
                          .where((m) => selection.value.contains(m.id))
                          .toList();
                      if (selected.isEmpty) return;
                      selection.value = const {};
                      await editLibraryMangaCategories(
                        context,
                        mangas: selected,
                        refresh: refresh,
                      );
                    },
                    onMigrate: () {
                      final ids = selection.value.toList();
                      if (ids.isEmpty) return;
                      selection.value = const {};
                      lastSelectedId.value = null;
                      startMigration(context, mangaIds: ids);
                    },
                  )
            : null;

        if (einkMode) {
          final pinIdx = !selecting || lastSelectedId.value == null
              ? null
              : items.indexWhere((m) => m.id == lastSelectedId.value);
          return PopScope(
            canPop: !selecting,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) {
                selection.value = const {};
                lastSelectedId.value = null;
              }
            },
            child: EinkPagedList<MangaDto>(
              items: items,
              capacityFor: (c) => libraryPageCapacity(context, ref, c),
              resetKey: libraryPagingResetKey(ref, categoryId: categoryId),
              bottomBar: selectionBar,
              pinItemIndex: pinIdx != null && pinIdx >= 0 ? pinIdx : null,
              pageBuilder: (_, pageItems, _) => buildGrid(pageItems),
            ),
          );
        }

        final list = RefreshIndicator(
          // The spinner waits for the immediate re-read; update completion triggers another refresh.
          onRefresh: () async {
            // Only a user gesture may clear the offline pin, never the mount effect.
            ref.read(viewOfflineNowProvider.notifier).set(false);
            ref.read(serverUnreachableProvider.notifier).set(false);
            ref.read(updateOptimisticProvider.notifier).arm();
            unawaited(
              ref
                  .read(updatesRepositoryProvider)
                  .fetchUpdates(
                    categoryId: categoryId == kAllCategoryId
                        ? null
                        : categoryId,
                  )
                  .catchError((Object _) {}),
            );
            ref.invalidate(libraryMangaListProvider);
            await ref.read(libraryMangaListProvider.future);
          },
          child: buildGrid(items),
        );

        return PopScope(
          canPop: !selecting,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) selection.value = const {};
          },
          child: Stack(
            children: [
              list,
              if (selectionBar != null)
                Positioned(left: 0, right: 0, bottom: 0, child: selectionBar),
            ],
          ),
        );
      },
      refresh: () {
        // The duplicate-chapters request can be what failed; the category list
        // alone would not repeat it.
        ref.invalidate(libraryDuplicateChapterIdsProvider);
        refresh();
      },
    );
  }
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.count,
    required this.onSelectAll,
    required this.onClear,
    required this.onMarkRead,
    required this.onMarkUnread,
    required this.showKeepOffline,
    required this.onKeepOffline,
    required this.onDownloadToServer,
    required this.onEditCategories,
    required this.onMigrate,
  });

  final int count;
  final VoidCallback onSelectAll;
  final VoidCallback onClear;
  final VoidCallback onMarkRead;
  final VoidCallback onMarkUnread;
  final bool showKeepOffline;
  final VoidCallback? onKeepOffline;
  final ValueChanged<DownloadPreset>? onDownloadToServer;
  final VoidCallback onEditCategories;
  final VoidCallback onMigrate;

  PopupMenuItem<VoidCallback> _moreItem(
    IconData icon,
    String label,
    VoidCallback? onTap,
  ) => PopupMenuItem<VoidCallback>(
    enabled: onTap != null,
    value: onTap,
    child: Row(children: [Icon(icon), const SizedBox(width: 12), Text(label)]),
  );

  @override
  Widget build(BuildContext context) {
    return SelectionActionBar(
      leading: [
        IconButton(
          tooltip: 'Clear',
          icon: const Icon(FluentIcons.dismiss_24_regular),
          onPressed: onClear,
        ),
        Text('$count', style: context.textTheme.titleMedium),
      ],
      actions: [
        IconButton(
          tooltip: 'Edit categories',
          icon: const Icon(FluentIcons.tag_24_regular),
          onPressed: onEditCategories,
        ),
        IconButton(
          tooltip: 'Mark read',
          icon: const Icon(Icons.done_all_rounded),
          onPressed: onMarkRead,
        ),
        IconButton(
          tooltip: 'Mark unread',
          icon: const Icon(Icons.remove_done_rounded),
          onPressed: onMarkUnread,
        ),
        DownloadPresetsMenu(onSelected: onDownloadToServer),
        PopupMenuButton<VoidCallback>(
          tooltip: MaterialLocalizations.of(context).moreButtonTooltip,
          icon: const Icon(FluentIcons.more_vertical_24_regular),
          onSelected: (action) => action(),
          itemBuilder: (context) => [
            _moreItem(FluentIcons.select_all_on_24_regular, 'Select all', onSelectAll),
            if (showKeepOffline)
              _moreItem(FluentIcons.arrow_circle_down_24_regular, 'Keep on device', onKeepOffline),
            _moreItem(
              FluentIcons.arrow_swap_24_regular,
              context.l10n.bulkMigrationTitle,
              onMigrate,
            ),
          ],
          popUpAnimationStyle: context.motionStyle,
        ),
      ],
    );
  }
}
