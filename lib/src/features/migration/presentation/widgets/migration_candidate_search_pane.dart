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
import '../../../../widgets/emoticons.dart';
import '../../../../widgets/search_field.dart';
import '../../../../widgets/server_image.dart';
import '../../../browse_center/domain/source/source_model.dart';
import '../../../manga_book/data/manga_book/manga_book_repository.dart';
import '../../../manga_book/domain/chapter/chapter_model.dart';
import '../../../manga_book/domain/manga/manga_model.dart';
import '../../controller/migration_controller.dart';
import '../../domain/chapter_matcher.dart';
import 'migration_candidate_inspector.dart';

({MangaDto manga, SourceDto source})? firstPriorityCandidate(
  List<MigrationQuickSearchResults>? rows,
) {
  if (rows == null) return null;
  for (final row in rows) {
    if (row.mangaList.isLoading) return null;
    final list = row.mangaList.value;
    if (list != null && list.isNotEmpty) {
      return (manga: list.first, source: row.source);
    }
  }
  return null;
}

class MigrationSplitPane extends StatelessWidget {
  const MigrationSplitPane({
    super.key,
    required this.left,
    required this.right,
  });

  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 820) {
          final leftWidth = (constraints.maxWidth * 0.36).clamp(280.0, 390.0);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: leftWidth, child: left),
              const VerticalDivider(width: 1),
              Expanded(child: right),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 4, child: left),
            const Divider(height: 1),
            Expanded(flex: 6, child: right),
          ],
        );
      },
    );
  }
}

class MigrationCandidateSearchPane extends StatelessWidget {
  const MigrationCandidateSearchPane({
    super.key,
    required this.query,
    required this.onQuerySubmitted,
    required this.searchResults,
    required this.selectedMangaId,
    required this.enabled,
    required this.onSelect,
  });

  final String query;
  final ValueChanged<String> onQuerySubmitted;
  final AsyncValue<List<MigrationQuickSearchResults>> searchResults;
  final int? selectedMangaId;
  final bool enabled;
  final void Function(MangaDto manga, SourceDto source) onSelect;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
          child: SearchField(
            autofocus: false,
            initialText: query,
            onSubmitted: (value) {
              final next = value?.trim() ?? '';
              if (next.isEmpty || next == query) return;
              onQuerySubmitted(next);
            },
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: searchResults.showUiWhenData(
            context,
            (data) => data.isBlank
                ? Emoticons(title: l10n.noSourcesFound)
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                    itemCount: data.length,
                    itemBuilder: (context, index) => _SourceCandidateGroup(
                      row: data[index],
                      query: query,
                      selectedMangaId: selectedMangaId,
                      enabled: enabled,
                      onSelect: (manga) => onSelect(manga, data[index].source),
                    ),
                  ),
          ),
        ),
      ],
    );
  }
}

class MigrationManualSearchBody extends HookConsumerWidget {
  const MigrationManualSearchBody({
    super.key,
    required this.sourceManga,
    required this.onSelected,
    required this.onClose,
    required this.onCloseWindow,
    this.originSubtitle,
  });

  final MangaDto sourceManga;
  final ValueChanged<MangaDto> onSelected;
  final VoidCallback onClose;
  final VoidCallback onCloseWindow;
  final String? originSubtitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final query = useState<String>(sourceManga.title.trim());
    final selected = useState<({MangaDto manga, SourceDto source})?>(null);
    final chapters = useState<AsyncValue<List<ChapterDto>>?>(null);
    final selectionGen = useRef(0);
    final autoPickedForQuery = useRef<String?>(null);

    final searchResults = ref.watch(
      migrationGlobalSearchResultsProvider(
        query: query.value,
        excludeSourceId: sourceManga.sourceId,
      ),
    );

    Future<void> selectCandidate(MangaDto manga, SourceDto source) async {
      final gen = ++selectionGen.value;
      selected.value = (manga: manga, source: source);
      chapters.value = const AsyncLoading();
      final repo = ref.read(mangaBookRepositoryProvider);
      try {
        var list = await repo.getStoredChapterList(manga.id);
        if (selectionGen.value != gen || !context.mounted) return;
        if (list == null || list.isEmpty) {
          list = await repo.getChapterList(manga.id);
          if (selectionGen.value != gen || !context.mounted) return;
        }
        final sorted = [...?list]
          ..sort((a, b) => b.chapterNumber.compareTo(a.chapterNumber));
        chapters.value = AsyncData(sorted);
      } catch (err, st) {
        if (selectionGen.value != gen || !context.mounted) return;
        chapters.value = AsyncError(err, st);
      }
    }

    if (selected.value == null && autoPickedForQuery.value != query.value) {
      final first = firstPriorityCandidate(searchResults.value);
      if (first != null) {
        autoPickedForQuery.value = query.value;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted && selected.value == null) {
            selectCandidate(first.manga, first.source);
          }
        });
      }
    }

    final picked = selected.value;
    final loaded = chapters.value?.asData?.value;
    final latest = loaded == null
        ? null
        : latestChapterNumber(loaded.map((c) => c.chapterNumber));
    final inspecting =
        picked != null && (chapters.value == null || chapters.value!.isLoading);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 24, 12),
          child: Row(
            children: [
              IconButton(
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                onPressed: onClose,
                icon: const Icon(FluentIcons.arrow_left_24_regular),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${l10n.migrationSearchManually} — ${sourceManga.title}',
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
          child: MigrationSplitPane(
            left: MigrationCandidateSearchPane(
              query: query.value,
              onQuerySubmitted: (next) {
                selected.value = null;
                chapters.value = null;
                autoPickedForQuery.value = null;
                query.value = next;
              },
              searchResults: searchResults,
              selectedMangaId: picked?.manga.id,
              enabled: true,
              onSelect: selectCandidate,
            ),
            right: picked == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        l10n.migrationSelectCandidateHint,
                        textAlign: TextAlign.center,
                        style: context.textTheme.bodyMedium?.copyWith(
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                : MigrationCandidateInspector(
                    title: picked.manga.title,
                    thumbnailUrl: picked.manga.displayCoverUrl.isEmpty
                        ? picked.manga.thumbnailUrl
                        : picked.manga.displayCoverUrl,
                    sourceName: picked.source.displayName,
                    inspecting: inspecting,
                    latestChapter: latest,
                    chapterCount: loaded?.length ?? 0,
                    chaptersLoaded: loaded != null,
                    chapters: chapters.value,
                    busy: false,
                    onOpenChapter: (ch) {
                      if (GoRouter.maybeOf(context) != null) {
                        ReaderRoute(
                          mangaId: picked.manga.id,
                          chapterId: ch.id,
                          showReaderLayoutAnimation: true,
                        ).push<void>(context);
                      }
                    },
                  ),
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
          child: Row(
            children: [
              Expanded(
                child: originSubtitle == null
                    ? const SizedBox.shrink()
                    : Text(
                        originSubtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.textTheme.bodySmall?.copyWith(
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                      ),
              ),
              TextButton(onPressed: onClose, child: Text(l10n.back)),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: picked == null
                    ? null
                    : () => onSelected(picked.manga),
                child: Text(l10n.migrationSelectMatch),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SourceCandidateGroup extends ConsumerWidget {
  const _SourceCandidateGroup({
    required this.row,
    required this.query,
    required this.selectedMangaId,
    required this.enabled,
    required this.onSelect,
  });

  final MigrationQuickSearchResults row;
  final String query;
  final int? selectedMangaId;
  final bool enabled;
  final ValueChanged<MangaDto> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = context.colorScheme;
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 4),
          child: Text(
            row.source.displayName,
            style: context.textTheme.labelMedium?.copyWith(
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        row.mangaList.when(
          data: (list) => list.isEmpty
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
                  child: Text(
                    l10n.noResultFound,
                    style: context.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                )
              : Column(
                  children: [
                    for (final manga in list)
                      _CandidateRow(
                        manga: manga,
                        selected: manga.id == selectedMangaId,
                        onTap: enabled ? () => onSelect(manga) : null,
                      ),
                  ],
                ),
          loading: () => const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
          error: (_, _) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                Icon(
                  FluentIcons.error_circle_24_regular,
                  size: 16,
                  color: cs.error,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    l10n.couldntReachSource(row.source.displayName),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () => ref.invalidate(
                    migrationSourceQuickSearchMangaListProvider(
                      row.source.id,
                      query: query,
                    ),
                  ),
                  child: Text(l10n.retry),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CandidateRow extends StatelessWidget {
  const _CandidateRow({
    required this.manga,
    required this.selected,
    required this.onTap,
  });

  final MangaDto manga;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = context.colorScheme;
    final cover = manga.displayCoverUrl;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Material(
        color: selected
            ? cs.primary.withValues(alpha: 0.14)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: KBorderRadius.r8.radius,
          side: BorderSide(
            color: selected
                ? cs.primary.withValues(alpha: 0.45)
                : Colors.transparent,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: ServerImage(
                    imageUrl: cover.isEmpty ? (manga.thumbnailUrl ?? '') : cover,
                    size: const Size(38, 54),
                    fit: BoxFit.cover,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    manga.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.textTheme.bodyMedium?.copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
