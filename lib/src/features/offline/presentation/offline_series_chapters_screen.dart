// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../graphql/__generated__/schema.graphql.dart';
import '../../../routes/router_config.dart';
import '../../../utils/extensions/custom_extensions.dart';
import '../../../utils/motion/reduce_motion.dart';
import '../../../widgets/emoticons.dart';
import '../../../widgets/server_image.dart';
import '../../account/data/account_providers.dart';
import '../../manga_book/presentation/manga_details/widgets/chapter_context_menu.dart';
import '../data/offline_chapter_catchup.dart';
import '../data/offline_database.dart';
import '../data/offline_download_providers.dart';
import 'offline_action_confirmations.dart';
import 'offline_settings_format.dart';

class OfflineSeriesChaptersScreen extends ConsumerWidget {
  const OfflineSeriesChaptersScreen({
    super.key,
    required this.mangaId,
    required this.mangaTitle,
    required this.thumbnailUrl,
    this.fallbackThumbnailUrl,
    this.coverVersion,
    this.fallbackCoverVersion,
  });

  final int mangaId;
  final String mangaTitle;
  final String? thumbnailUrl;
  final String? fallbackThumbnailUrl;
  final String? coverVersion;
  final String? fallbackCoverVersion;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: thumbnailUrl != null
                  ? ServerImage(
                      imageUrl: thumbnailUrl!,
                      fallbackImageUrl: fallbackThumbnailUrl,
                      coverVersion: coverVersion,
                      fallbackCoverVersion: fallbackCoverVersion,
                      fit: BoxFit.cover,
                      size: const Size(32, 42),
                    )
                  : const Icon(FluentIcons.book_24_regular),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.offlineChaptersScreenTitle,
                    style: context.textTheme.titleMedium,
                  ),
                  Text(
                    mangaTitle,
                    style: context.textTheme.bodySmall?.copyWith(
                      color: context.theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: OfflineSeriesChaptersBody(mangaId: mangaId),
    );
  }
}

class OfflineSeriesChaptersBody extends ConsumerWidget {
  const OfflineSeriesChaptersBody({super.key, required this.mangaId});

  final int mangaId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chaptersAsync = ref.watch(offlineChaptersForMangaProvider(mangaId));
    final chapters = chaptersAsync.value ?? const [];
    final canDownload = ref
        .watch(settledAccountAccessProvider)
        .allows(Enum$UserPermission.DOWNLOAD_CHAPTERS);

    final active =
        chapters
            .where(
              (c) =>
                  c.deviceState == OfflineDeviceState.queued ||
                  c.deviceState == OfflineDeviceState.downloading,
            )
            .toList()
          ..sort((a, b) => a.chapterIndex.compareTo(b.chapterIndex));

    final downloaded =
        chapters
            .where((c) => c.deviceState == OfflineDeviceState.downloaded)
            .toList()
          ..sort((a, b) => b.chapterIndex.compareTo(a.chapterIndex));

    final failed =
        chapters
            .where((c) => c.deviceState == OfflineDeviceState.error)
            .toList()
          ..sort((a, b) => a.chapterIndex.compareTo(b.chapterIndex));

    final hasAny =
        active.isNotEmpty || downloaded.isNotEmpty || failed.isNotEmpty;

    return !hasAny
        ? Emoticons(title: context.l10n.offlineChaptersEmpty)
        : ListView(
            padding: const EdgeInsets.only(bottom: 16),
            children: [
              if (active.isNotEmpty) ...[
                _SectionHeader(context.l10n.offlineChaptersActiveSection),
                for (final ch in active) _ActiveChapterTile(chapter: ch),
              ],

              if (downloaded.isNotEmpty) ...[
                _SectionHeader(context.l10n.offlineChaptersDownloadedSection),
                for (final ch in downloaded)
                  _DownloadedChapterTile(chapter: ch, mangaId: mangaId),
              ],

              if (failed.isNotEmpty) ...[
                _SectionHeader(
                  context.l10n.offlineChaptersErrorSection,
                  trailing: TextButton(
                    onPressed: canDownload
                        ? () => retryDeviceChapters(
                            ref,
                            chapterIds: [for (final ch in failed) ch.id],
                          )
                        : null,
                    child: Text(context.l10n.retryAll),
                  ),
                ),
                for (final ch in failed) _FailedChapterTile(chapter: ch),
              ],
            ],
          );
  }
}


class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title, {this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      title,
      style: context.textTheme.labelMedium?.copyWith(
        color: context.theme.colorScheme.primary,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.5,
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: trailing == null
          ? text
          : Row(children: [Expanded(child: text), trailing!]),
    );
  }
}


class _ActiveChapterTile extends ConsumerWidget {
  const _ActiveChapterTile({required this.chapter});

  final OfflineChapter chapter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDownloading = chapter.deviceState == OfflineDeviceState.downloading;
    final progress = ref.watch(offlineChapterProgressProvider(chapter.id));

    Widget leading;
    if (isDownloading) {
      leading = SizedBox(
        width: 24,
        height: 24,
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              value: (progress == null || progress <= 0) ? null : progress,
            ),
          ),
        ),
      );
    } else {
      leading = Icon(
        FluentIcons.clock_24_regular,
        color: context.theme.colorScheme.onSurfaceVariant,
      );
    }

    final subtitle = isDownloading
        ? progress != null && progress > 0
              ? '${(progress * 100).round()}%'
              : context.l10n.offlineDownloadAction
        : context.l10n.offlineChaptersQueued;

    return ListTile(
      leading: leading,
      title: Text(chapter.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(subtitle),
      trailing: TextButton(
        onPressed: () => deleteChapterFromDevice(ref, chapter.id),
        child: Text(context.l10n.cancel),
      ),
    );
  }
}


class _DownloadedChapterTile extends HookConsumerWidget {
  const _DownloadedChapterTile({required this.chapter, required this.mangaId});

  final OfflineChapter chapter;
  final int mangaId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isRead = chapter.isRead;
    final desktop = context.usesDesktopShell;
    final hovered = useState(false);
    final pointer = useRef(Offset.zero);

    void read() => ReaderRoute(
      mangaId: mangaId,
      chapterId: chapter.id,
      showReaderLayoutAnimation: false,
    ).push(context);

    Future<void> openMenu(Offset point) async {
      final picked = await showMenu<String>(
        context: context,
        position: menuAnchorForPoint(context, point),
        shape: Theme.of(context).popupMenuTheme.shape ??
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        popUpAnimationStyle: context.motionStyle,
        items: [
          PopupMenuItem(
            value: 'read',
            child: ChapterMenuRow(
              icon: FluentIcons.book_open_24_regular,
              label: context.l10n.offlineChapterRead,
            ),
          ),
          PopupMenuItem(
            value: 'view',
            child: ChapterMenuRow(
              icon: FluentIcons.book_24_regular,
              label: context.l10n.viewManga,
            ),
          ),
          const PopupMenuDivider(),
          PopupMenuItem(
            value: 'delete',
            child: Row(
              children: [
                Icon(
                  FluentIcons.delete_24_regular,
                  size: 20,
                  color: context.colorScheme.error,
                ),
                const SizedBox(width: 12),
                Text(
                  context.l10n.offlineChapterDelete,
                  style: TextStyle(color: context.colorScheme.error),
                ),
              ],
            ),
          ),
        ],
      );
      if (!context.mounted) return;
      switch (picked) {
        case 'read':
          read();
        case 'view':
          MangaRoute(mangaId: mangaId).push(context);
        case 'delete':
          confirmDeleteChapterFromDevice(ref, chapter.id);
      }
    }

    final tile = LayoutBuilder(
      builder: (context, constraints) {
        final narrow = desktop && constraints.maxWidth < 500;
        return ListTile(
          leading: Icon(
            FluentIcons.checkmark_circle_24_filled,
            color: isRead
                ? context.theme.colorScheme.onSurfaceVariant
                : context.theme.colorScheme.primary,
          ),
          title: Text(
            chapter.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: isRead ? context.theme.colorScheme.onSurfaceVariant : null,
            ),
          ),
          subtitle: desktop
              ? narrow
                    ? Text(int.tryParse(chapter.uploadDate ?? '').toDateString)
                    : null
              : chapter.bytes > 0
              ? Text(
                  formatBytes(chapter.bytes),
                  style: TextStyle(
                    color: context.theme.colorScheme.onSurfaceVariant,
                  ),
                )
              : null,
          trailing: desktop
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!narrow)
                      Text(
                        int.tryParse(chapter.uploadDate ?? '').toDateString,
                        style: context.textTheme.bodySmall?.copyWith(
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    if (!narrow) const SizedBox(width: 12),
                    IgnorePointer(
                      ignoring: !hovered.value,
                      child: Opacity(
                        opacity: hovered.value ? 1 : 0,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              tooltip: context.l10n.offlineChapterDelete,
                              icon: const Icon(FluentIcons.delete_24_regular),
                              onPressed: () => confirmDeleteChapterFromDevice(
                                ref,
                                chapter.id,
                              ),
                            ),
                            Listener(
                              onPointerDown: (event) =>
                                  pointer.value = event.position,
                              child: IconButton(
                                tooltip: context.l10n.more,
                                icon: const Icon(Icons.more_vert),
                                onPressed: () => openMenu(pointer.value),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                )
              : IconButton(
                  tooltip: context.l10n.offlineChapterDelete,
                  icon: const Icon(FluentIcons.delete_24_regular),
                  onPressed: () =>
                      confirmDeleteChapterFromDevice(ref, chapter.id),
                ),
          onTap: read,
        );
      },
    );
    if (!desktop) return tile;
    return MouseRegion(
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        onSecondaryTapDown: (event) => openMenu(event.globalPosition),
        child: tile,
      ),
    );
  }
}


class _FailedChapterTile extends ConsumerWidget {
  const _FailedChapterTile({required this.chapter});

  final OfflineChapter chapter;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canDownload = ref
        .watch(settledAccountAccessProvider)
        .allows(Enum$UserPermission.DOWNLOAD_CHAPTERS);
    final actions = [
      TextButton.icon(
        icon: const Icon(FluentIcons.replay_24_regular, size: 18),
        label: Text(context.l10n.offlineChapterRetry),
        onPressed: canDownload
            ? () => retryDeviceChapters(ref, chapterIds: [chapter.id])
            : null,
      ),
      PopupMenuButton<String>(
        popUpAnimationStyle: context.motionStyle,
        icon: const Icon(FluentIcons.more_vertical_24_regular),
        onSelected: (_) => deleteChapterFromDevice(ref, chapter.id),
        itemBuilder: (context) => [
          PopupMenuItem(value: 'cancel', child: Text(context.l10n.cancel)),
        ],
      ),
    ];
    final subtitle = chapter.failureReason?.isNotEmpty == true || !canDownload
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (chapter.failureReason?.isNotEmpty == true)
                Text(
                  chapter.failureReason!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              if (!canDownload) Text(context.l10n.accountPermissionDenied),
            ],
          )
        : null;
    return ListTile(
      leading: Icon(
        FluentIcons.error_circle_24_regular,
        color: context.theme.colorScheme.error,
      ),
      title: Text(chapter.name, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: subtitle,
      trailing: Row(mainAxisSize: MainAxisSize.min, children: actions),
    );
  }
}
