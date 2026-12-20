// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../../routes/navigation.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/misc/toast/toast.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../../../widgets/confirm_bulk_download_dialog.dart';
import '../../../../../widgets/popup_widgets/confirm_action.dart';
import '../../../../account/data/account_permission.dart';
import '../../../../account/data/account_providers.dart';
import '../../../../auth/data/auth_credentials_store.dart';
import '../../../../manga_book/data/manga_book/manga_book_repository.dart';
import '../../../../manga_book/domain/manga/manga_model.dart';
import '../../../../manga_book/presentation/manga_details/widgets/chapter_context_menu.dart'
    show ChapterMenuRow, menuAnchorForPoint;
import '../../../../manga_book/presentation/manga_details/widgets/edit_manga_category_dialog.dart';
import '../../../../migration/presentation/screens/migration_window.dart';
import '../../../../offline/data/offline_chapter_catchup.dart';
import '../../../../offline/data/offline_database.dart';
import '../../../../offline/data/offline_download_providers.dart';
import '../../../../offline/data/offline_repository.dart';
import '../../../../offline/data/offline_runtime_storage.dart';
import '../../../../offline/presentation/keep_rule_picker.dart';
import '../../../../offline/presentation/offline_action_confirmations.dart';
import '../../../../tracking/domain/track_progress_gate.dart';
import '../controller/library_manga_list.dart';
import 'edit_mangas_category_dialog.dart';

Future<void> showLibraryMangaCoverMenu({
  required BuildContext context,
  required WidgetRef ref,
  required Offset point,
  required MangaDto manga,
  required VoidCallback onOpen,
  required VoidCallback refresh,
  VoidCallback? onSelect,
}) async {
  final canDownload =
      ref
          .read(settledAccountAccessProvider)
          .allows(Enum$UserPermission.DOWNLOAD_CHAPTERS) &&
      ref.read(offlineEnabledProvider);
  final markRead = manga.user.unreadCount > 0;
  await showMenu<void>(
    context: context,
    position: menuAnchorForPoint(context, point),
    shape:
        Theme.of(context).popupMenuTheme.shape ??
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    items: [
      PopupMenuItem<void>(
        onTap: onOpen,
        child: ChapterMenuRow(
          icon: FluentIcons.book_open_24_regular,
          label: context.l10n.open,
        ),
      ),
      if (onSelect != null)
        PopupMenuItem<void>(
          onTap: onSelect,
          child: ChapterMenuRow(
            icon: FluentIcons.select_all_on_24_regular,
            label: context.l10n.select,
          ),
        ),
      const PopupMenuDivider(),
      PopupMenuItem<void>(
        onTap: () => editLibraryMangaCategories(
          context,
          mangas: [manga],
          refresh: refresh,
        ),
        child: ChapterMenuRow(
          icon: FluentIcons.tag_24_regular,
          label: context.l10n.setCategories,
        ),
      ),
      PopupMenuItem<void>(
        onTap: () => markLibraryMangasRead(
          context,
          ref,
          ids: [manga.id],
          read: markRead,
          refresh: refresh,
          clearSelection: () {},
        ),
        child: ChapterMenuRow(
          icon: markRead ? Icons.done_all_rounded : Icons.remove_done_rounded,
          label: markRead ? context.l10n.markAsRead : context.l10n.markAsUnread,
        ),
      ),
      if (canDownload)
        PopupMenuItem<void>(
          onTap: () => keepLibraryMangasOffline(
            context,
            ref,
            ids: [manga.id],
            items: [manga],
            clearSelection: () {},
          ),
          child: ChapterMenuRow(
            icon: FluentIcons.arrow_circle_down_24_regular,
            label: context.l10n.keepOffline,
          ),
        ),
      PopupMenuItem<void>(
        onTap: () => startMigration(context, mangaIds: [manga.id]),
        child: ChapterMenuRow(
          icon: FluentIcons.arrow_swap_24_regular,
          label: context.l10n.migrate,
        ),
      ),
      PopupMenuItem<void>(
        onTap: () => openGlobalSearch(context, query: manga.title),
        child: ChapterMenuRow(
          icon: FluentIcons.search_24_regular,
          label: context.l10n.searchOtherSources,
        ),
      ),
      const PopupMenuDivider(),
      PopupMenuItem<void>(
        onTap: () => removeLibraryMangaFromLibrary(
          context,
          ref,
          manga: manga,
          refresh: refresh,
        ),
        child: ChapterMenuRow(
          icon: FluentIcons.delete_24_regular,
          label: context.l10n.removeFromLibrary,
        ),
      ),
    ],
    popUpAnimationStyle: context.motionStyle,
  );
}

Future<void> markLibraryMangasRead(
  BuildContext context,
  WidgetRef ref, {
  required List<int> ids,
  required bool read,
  required VoidCallback refresh,
  required VoidCallback clearSelection,
}) async {
  if (!await confirmAction(
        context,
        title: read ? context.l10n.markAsRead : context.l10n.markAsUnread,
        message: context.l10n.confirmSeriesReadMessage,
        action: read ? context.l10n.markAsRead : context.l10n.markAsUnread,
      ) ||
      !context.mounted) {
    return;
  }
  clearSelection();
  final repo = ref.read(mangaBookRepositoryProvider);
  final offlineDb = ref.read(offlineReadDatabaseProvider);
  // Capture container.read before awaits so tracker pushes remain valid after widget disposal.
  final containerRead = ProviderScope.containerOf(
    context,
    listen: false,
  ).read;
  var allOk = true;
  for (final id in ids) {
    List<int> cids;
    try {
      final chapters = await repo.getChapterList(id);
      cids = <int>[for (final c in chapters ?? const []) c.id];
    } catch (_) {
      if (offlineDb == null) {
        allOk = false;
        continue;
      }
      cids = [for (final c in await offlineDb.chaptersForManga(id)) c.id];
    }
    if (cids.isNotEmpty) {
      // Persist local read state before the server write so offline changes survive restart.
      final ok = await recordReadState(ref, chapterIds: cids, isRead: read);
      if (!ok) allOk = false;
      // Bulk mark-read bypasses the reader, so tracker progress needs an explicit push.
      if (read && ok) {
        unawaited(
          maybeTrackProgressOnReadFetch(
            containerRead,
            mangaId: id,
            isRead: true,
            manual: true,
          ),
        );
      }
    }
  }
  // refresh() only re-buckets cached DTOs; unreadCount needs a refetch.
  if (!context.mounted) return;
  ref.invalidate(libraryMangaListProvider);
  refresh();
  // Offline failures are queued locally; otherwise a failed server write must surface.
  if (!allOk && !ref.read(offlineActiveProvider)) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.l10n.errorSomethingWentWrong)),
      snackBarAnimationStyle: context.snackBarMotionStyle,
    );
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        read
            ? 'Marked ${ids.length} series read'
            : 'Marked ${ids.length} series unread',
      ),
    ),
    snackBarAnimationStyle: context.snackBarMotionStyle,
  );
}

Future<void> keepLibraryMangasOffline(
  BuildContext context,
  WidgetRef ref, {
  required List<int> ids,
  required List<MangaDto> items,
  required VoidCallback clearSelection,
}) async {
  final current = ref
      .read(authCredentialsStoreProvider.notifier)
      .captureSession();
  // Capture the container while context is mounted, before opening dialogs.
  final container = ProviderScope.containerOf(context, listen: false);
  final picked = await pickOfflineKeepRule(context);
  if (picked == null) return;

  if (picked.remove) {
    if (!context.mounted) return;
    final ok =
        await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: Icon(
              FluentIcons.delete_24_regular,
              color: ctx.theme.colorScheme.error,
            ),
            title: Text(ctx.l10n.manageDownloadsStopDelete),
            content: Text(ctx.l10n.manageDownloadsDeleteConfirm(ids.length)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(ctx.l10n.cancel),
              ),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: ctx.theme.colorScheme.error,
                ),
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(ctx.l10n.delete),
              ),
            ],
          ),
          animationStyle: context.motionStyle,
        ) ??
        false;
    if (!ok || !current()) return;
    clearSelection();
    for (final id in ids) {
      if (!current()) return;
      await removeKeepRuleAndDelete(ref, id);
    }
    return;
  }

  if (!await confirmKeepRuleChanges(ref, ids, picked.rule, picked.count) ||
      !context.mounted ||
      !current()) {
    return;
  }
  if (picked.rule == OfflineKeepRule.off) {
    // changeKeepRule also rewrites background work; bare setKeepRule leaves downloads scheduled.
    if (!current()) return;
    clearSelection();
    for (final id in ids) {
      if (!current()) return;
      await changeKeepRule(ref, id, OfflineKeepRule.off, 5);
    }
    return;
  }

  if (ids.length > 1 &&
      context.mounted &&
      !await confirmBulkDownload(
        context,
        summary: '${ids.length} series',
        toDevice: true,
      )) {
    return;
  }
  if (!context.mounted || !current()) return;
  clearSelection();
  ref
      .read(accountPermissionGuardProvider)
      .require(Enum$UserPermission.DOWNLOAD_CHAPTERS);
  final db = ref.read(offlineDatabaseProvider);
  final sync = ref.read(offlineSyncProvider);
  final runtime = ref.read(offlineRuntimeStorageProvider.notifier);
  // setKeepRule only updates existing rows; mirror selected manga before setting their rules.
  final selected = items.where((m) => ids.contains(m.id)).toList();
  for (final manga in selected) {
    if (!current()) return;
    await runtime.track(() async {
      await sync?.syncManga(manga, fetchedAtGen: sync.syncGeneration);
      await db.setKeepRule(manga.id, picked.rule, picked.count);
    });
  }
  if (!current()) return;
  // Refresh serverIsDownloaded before reconciliation so downloads take the correct server/device route.
  unawaited(
    syncAndReconcileMangaSet(container, ids.toSet(), userInitiated: true),
  );
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Keeping ${ids.length} series offline')),
      snackBarAnimationStyle: context.snackBarMotionStyle,
    );
  }
}

Future<void> editLibraryMangaCategories(
  BuildContext context, {
  required List<MangaDto> mangas,
  required VoidCallback refresh,
}) async {
  await showDialog<void>(
    context: context,
    builder: (context) => mangas.length == 1
        ? EditMangaCategoryDialog(
            mangaId: mangas.first.id,
            title: mangas.first.title,
          )
        : EditMangasCategoryDialog(mangas: mangas),
    animationStyle: context.motionStyle,
  );
  if (context.mounted) refresh();
}

Future<void> removeLibraryMangaFromLibrary(
  BuildContext context,
  WidgetRef ref, {
  required MangaDto manga,
  required VoidCallback refresh,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(dialogContext.l10n.removeFromLibrary),
      content: Text(dialogContext.l10n.duplicatesRemoveConfirm(1)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(dialogContext.l10n.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(dialogContext.l10n.remove),
        ),
      ],
    ),
    animationStyle: context.motionStyle,
  );
  if (confirmed != true || !context.mounted) return;
  final container = ProviderScope.containerOf(context, listen: false);
  final val = await AsyncValue.guard(
    () => removeMangaFromLibraryAndPurge(container, manga.id),
  );
  if (!context.mounted) return;
  refresh();
  val.showToastOnError(ref.read(toastProvider));
}
