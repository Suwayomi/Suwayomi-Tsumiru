// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../constants/app_sizes.dart';
import '../../../../routes/router_config.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../widgets/custom_circular_progress_indicator.dart';
import '../../../../widgets/server_image.dart';
import '../../../manga_book/data/manga_book/manga_book_repository.dart';
import '../../../manga_book/domain/chapter/chapter_model.dart';
import '../../domain/chapter_matcher.dart';
import '../migration_block_reason_text.dart';

class MigrationPreviewTarget {
  const MigrationPreviewTarget({
    required this.mangaId,
    required this.title,
    this.thumbnailUrl,
    this.sourceName,
    this.statusMessage,
    this.statusError = false,
    this.originSubtitle,
  });

  final int mangaId;
  final String title;
  final String? thumbnailUrl;
  final String? sourceName;
  final String? statusMessage;
  final bool statusError;
  final String? originSubtitle;
}

class MigrationCandidateInspector extends StatelessWidget {
  const MigrationCandidateInspector({
    super.key,
    required this.title,
    required this.thumbnailUrl,
    required this.sourceName,
    required this.inspecting,
    required this.latestChapter,
    required this.chapterCount,
    required this.chaptersLoaded,
    required this.chapters,
    required this.busy,
    required this.onOpenChapter,
    this.bannerMessage,
    this.bannerError = false,
  });

  final String title;
  final String? thumbnailUrl;
  final String? sourceName;
  final bool inspecting;
  final double? latestChapter;
  final int chapterCount;
  final bool chaptersLoaded;
  final AsyncValue<List<ChapterDto>>? chapters;
  final bool busy;
  final ValueChanged<ChapterDto> onOpenChapter;
  final String? bannerMessage;
  final bool bannerError;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = context.colorScheme;
    final src = sourceName?.trim() ?? '';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: KBorderRadius.r8.radius,
                child: ServerImage(
                  imageUrl: thumbnailUrl ?? '',
                  size: const Size(58, 84),
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.textTheme.titleMedium,
                    ),
                    if (src.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        src,
                        style: context.textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _StatPill(
                          inspecting
                              ? l10n.migrationCheckingChapters
                              : l10n.migrationLatestChapter(
                                  formatMigrationChapter(latestChapter),
                                ),
                        ),
                        if (!inspecting && chaptersLoaded)
                          _StatPill(l10n.noOfChapters(chapterCount)),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (bannerMessage != null)
          _StatusBanner(message: bannerMessage!, error: bannerError),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
          child: Text(
            l10n.migrationRecentChapters,
            style: context.textTheme.labelMedium?.copyWith(
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: inspecting || chapters == null || chapters!.isLoading
              ? const Center(child: BusyCircularProgressIndicator())
              : chapters!.when(
                  data: (list) => list.isEmpty
                      ? Center(
                          child: Text(
                            l10n.noChaptersFound,
                            style: context.textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          itemCount: list.length,
                          separatorBuilder: (_, _) => const Divider(height: 1),
                          itemBuilder: (context, index) {
                            final ch = list[index];
                            final date = int.tryParse(
                              ch.uploadDate,
                            ).toDaysAgo(context);
                            final scanlator = ch.scanlator?.trim();
                            final meta = [
                              if (scanlator != null && scanlator.isNotEmpty)
                                scanlator,
                              if (date.isNotEmpty) date,
                            ].join(' · ');
                            return InkWell(
                              borderRadius: KBorderRadius.r8.radius,
                              onTap: busy ? null : () => onOpenChapter(ch),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                child: LayoutBuilder(
                                  builder: (context, constraints) => Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          ch.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: context.textTheme.bodyMedium,
                                        ),
                                      ),
                                      if (meta.isNotEmpty) ...[
                                        const SizedBox(width: 12),
                                        ConstrainedBox(
                                          constraints: BoxConstraints(
                                            maxWidth:
                                                (constraints.maxWidth * 0.44)
                                                    .clamp(80.0, 280.0),
                                          ),
                                          child: Text(
                                            meta,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.end,
                                            style: context.textTheme.bodySmall
                                                ?.copyWith(
                                                  color: cs.onSurfaceVariant,
                                                ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                  loading: () =>
                      const Center(child: BusyCircularProgressIndicator()),
                  error: (_, _) => Center(
                    child: Text(
                      l10n.migrationBlockedChaptersUnavailable(src),
                      style: context.textTheme.bodySmall?.copyWith(
                        color: cs.error,
                      ),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

class MigrationInlinePreview extends HookConsumerWidget {
  const MigrationInlinePreview({
    super.key,
    required this.target,
    required this.onBack,
    required this.onCloseWindow,
  });

  final MigrationPreviewTarget target;
  final VoidCallback onBack;
  final VoidCallback onCloseWindow;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final chapters = useState<AsyncValue<List<ChapterDto>>>(
      const AsyncLoading(),
    );

    useEffect(() {
      var cancelled = false;
      chapters.value = const AsyncLoading();
      () async {
        final repo = ref.read(mangaBookRepositoryProvider);
        try {
          var list = await repo.getStoredChapterList(target.mangaId);
          if (!cancelled && (list == null || list.isEmpty)) {
            list = await repo.getChapterList(target.mangaId);
          }
          if (cancelled) return;
          final sorted = [...?list]
            ..sort((a, b) => b.chapterNumber.compareTo(a.chapterNumber));
          chapters.value = AsyncData(sorted);
        } catch (err, st) {
          if (!cancelled) chapters.value = AsyncError(err, st);
        }
      }();
      return () {
        cancelled = true;
      };
    }, [target.mangaId]);

    final loaded = chapters.value.asData?.value;
    final latest = loaded == null
        ? null
        : latestChapterNumber(loaded.map((c) => c.chapterNumber));

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 24, 12),
          child: Row(
            children: [
              IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: onBack,
                icon: const Icon(FluentIcons.arrow_left_24_regular),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  target.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.titleLarge,
                ),
              ),
              IconButton(
                tooltip: l10n.close,
                onPressed: onCloseWindow,
                icon: const Icon(FluentIcons.dismiss_24_regular),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: MigrationCandidateInspector(
            title: target.title,
            thumbnailUrl: target.thumbnailUrl,
            sourceName: target.sourceName,
            inspecting: chapters.value.isLoading,
            latestChapter: latest,
            chapterCount: loaded?.length ?? 0,
            chaptersLoaded: loaded != null,
            bannerMessage: target.statusMessage,
            bannerError: target.statusError,
            chapters: chapters.value,
            busy: false,
            onOpenChapter: (ch) {
              if (GoRouter.maybeOf(context) != null) {
                ReaderRoute(
                  mangaId: target.mangaId,
                  chapterId: ch.id,
                  showReaderLayoutAnimation: true,
                ).push<void>(context);
              }
            },
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          child: Row(
            children: [
              Expanded(
                child: target.originSubtitle == null
                    ? const SizedBox.shrink()
                    : Text(
                        target.originSubtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.textTheme.bodySmall?.copyWith(
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                      ),
              ),
              TextButton(onPressed: onBack, child: Text(l10n.back)),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatPill extends StatelessWidget {
  const _StatPill(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: context.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(label, style: context.textTheme.labelSmall),
  );
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.message, required this.error});

  final String message;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final fg = error ? cs.error : cs.primary;
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.10),
        borderRadius: KBorderRadius.r8.radius,
        border: Border.all(color: fg.withValues(alpha: 0.30)),
      ),
      child: Text(
        message,
        style: context.textTheme.bodySmall?.copyWith(color: fg),
      ),
    );
  }
}
