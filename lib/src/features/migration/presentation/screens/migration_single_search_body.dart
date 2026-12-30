// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../routes/router_config.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../utils/motion/reduce_motion.dart';
import '../../../../widgets/custom_circular_progress_indicator.dart';
import '../../../../widgets/emoticons.dart';
import '../../../browse_center/domain/source/source_model.dart';
import '../../../browse_center/presentation/source/controller/source_controller.dart';
import '../../../manga_book/data/manga_book/manga_book_repository.dart';
import '../../../manga_book/domain/chapter/chapter_model.dart';
import '../../../manga_book/domain/manga/manga_model.dart';
import '../../../offline/data/offline_download_providers.dart';
import '../../controller/bulk_migration_providers.dart';
import '../../controller/migration_controller.dart';
import '../../domain/bulk_migration_types.dart';
import '../../domain/migration_models.dart';
import '../migration_block_reason_text.dart';
import '../use_migration_runner.dart';
import '../widgets/migration_candidate_inspector.dart';
import '../widgets/migration_candidate_search_pane.dart';

class MigrationSingleSearchBody extends HookConsumerWidget {
  const MigrationSingleSearchBody({
    super.key,
    required this.data,
    required this.sourceManga,
    required this.onBack,
    required this.onFinished,
    this.onBusyChanged,
  });

  final MigrationBulkRunData data;
  final MangaDto sourceManga;
  final VoidCallback onBack;
  final ValueChanged<int?> onFinished;
  final ValueChanged<bool>? onBusyChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final initialQuery = [
      sourceManga.title.trim(),
      if (data.extraSearchQuery?.trim().isNotEmpty == true)
        data.extraSearchQuery!.trim(),
    ].join(' ').trim();
    final query = useState<String>(initialQuery);
    final selected = useState<({MangaDto manga, SourceDto source})?>(null);
    final chapters = useState<AsyncValue<List<ChapterDto>>?>(null);
    final committing = useState(false);
    final selectionGen = useRef(0);
    final autoPickedForQuery = useRef<String?>(null);

    final sources = ref.watch(searchableSourcesProvider);
    final searchResults = ref.watch(
      migrationGlobalSearchResultsProvider(
        query: query.value,
        excludeSourceId: sourceManga.sourceId,
        targetSourceIds: data.targetSourceIds,
      ),
    );

    final runnerState = useMigrationRunner(
      context,
      ref,
      readyKeys: [sources],
      isReady: () => !sources.isLoading,
      createRunner: (container) {
        final sourceList = sources.value ?? const <SourceDto>[];
        final sourceNames = {for (final s in sourceList) s.id: s.displayName};
        final cover = sourceManga.displayCoverUrl;
        final entry = BulkMigrationEntry(
          fromMangaId: sourceManga.id,
          fromTitle: sourceManga.title,
          fromSourceId: sourceManga.sourceId,
          fromThumbnailUrl: cover.isEmpty ? sourceManga.thumbnailUrl : cover,
          fromSourceName:
              sourceManga.source?.displayName ??
              sourceNames[sourceManga.sourceId],
          fromChapterCount: sourceManga.chapters.totalCount,
        );
        return buildBulkMigrationRunner(
          container: container,
          entries: [entry],
          targetSourceIds: data.targetSourceIds,
          options: data.options,
          sources: sourceList,
          extraSearchQuery: data.extraSearchQuery,
          deepSearch: data.deepSearch,
          onSourceRemoved: (id) => reconcileMangaContainer(container, id),
        );
      },
      start: (r) async {
        final repo = ref.read(mangaBookRepositoryProvider);
        r.entries.first.fromLatestChapter = await latestStoredChapter(
          repo,
          sourceManga.id,
        );
        if (r.isSessionCurrent?.call() == false || r.isCancelled) return;
        r.notify();
      },
    );

    final r = runnerState.runner;

    Future<void> selectCandidate(MangaDto manga, SourceDto source) async {
      if (r == null || committing.value) return;
      final entry = r.entries.first;
      if (r.isBusy(entry.fromMangaId)) return;
      final gen = ++selectionGen.value;
      selected.value = (manga: manga, source: source);
      chapters.value = const AsyncLoading();
      final cover = manga.displayCoverUrl;
      r.overrideTarget(
        sourceManga.id,
        manga.id,
        manga.title,
        toThumbnailUrl: cover.isEmpty ? manga.thumbnailUrl : cover,
        toSourceName: source.displayName,
        toSourceId: source.id,
      );
      await r.preflight();
      if (selectionGen.value != gen || r.isCancelled || !context.mounted) {
        return;
      }
      await r.inspectTarget(sourceManga.id);
      if (selectionGen.value != gen || r.isCancelled || !context.mounted) {
        return;
      }
      try {
        final list =
            await ref
                .read(mangaBookRepositoryProvider)
                .getStoredChapterList(manga.id) ??
            const <ChapterDto>[];
        if (selectionGen.value != gen || !context.mounted) return;
        final sorted = [...list]
          ..sort((a, b) => b.chapterNumber.compareTo(a.chapterNumber));
        chapters.value = AsyncData(sorted);
      } catch (err, st) {
        if (selectionGen.value != gen || !context.mounted) return;
        chapters.value = AsyncError(err, st);
      }
    }

    if (r != null &&
        selected.value == null &&
        autoPickedForQuery.value != query.value) {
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

    Future<void> confirmAndCommit({required bool deleteSource}) async {
      final picked = selected.value;
      if (r == null || picked == null) return;
      committing.value = true;
      try {
        await r.prepareRow(sourceManga.id);
      } finally {
        if (context.mounted) committing.value = false;
      }
      if (r.isCancelled || !context.mounted) return;
      final consentEntry = r.entries.first;
      if (deleteSource && consentEntry.blocksMigrate) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.migrationFailedSnack(1))),
          snackBarAnimationStyle: context.snackBarMotionStyle,
        );
        return;
      }
      final consentTargetId = consentEntry.toMangaId;
      final warnedCount =
          deleteSource &&
              consentEntry.blockKind == MigrationBlockKind.unmatchedState
          ? consentEntry.toUnmatchedState
          : 0;
      final description = deleteSource
          ? l10n.migrationActionMigrateDescription
          : l10n.migrationActionCopyDescription;
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            deleteSource
                ? l10n.migrateSeriesCount(1)
                : l10n.copySeriesCount(1),
          ),
          content: Text(
            warnedCount > 0
                ? '$description\n\n${l10n.migrationUnmatchedWarning(warnedCount)}'
                : description,
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(
                deleteSource
                    ? l10n.migrationActionMigrate
                    : l10n.migrationActionCopy,
              ),
            ),
          ],
        ),
        animationStyle: context.motionStyle,
      );
      if (ok != true || !context.mounted) return;

      final messenger = ScaffoldMessenger.of(context);
      final snackBarMotionStyle = context.snackBarMotionStyle;
      final current = r.entries.first;
      committing.value = true;
      onBusyChanged?.call(true);
      try {
        if (warnedCount > 0) {
          r.acceptUnmatched(sourceManga.id, consentTargetId, warnedCount);
        }
        await r.commitOne(sourceManga.id, deleteSource: deleteSource);
      } finally {
        if (context.mounted) committing.value = false;
        onBusyChanged?.call(false);
      }
      if (r.isCancelled || !context.mounted) return;
      if (current.phase == BulkEntryPhase.done) {
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              deleteSource
                  ? l10n.migrationDoneMigrated(1)
                  : l10n.migrationDoneCopied(1),
            ),
          ),
          snackBarAnimationStyle: snackBarMotionStyle,
        );
        onFinished(deleteSource ? current.toMangaId : null);
      } else {
        messenger.showSnackBar(
          SnackBar(content: Text(l10n.migrationFailedSnack(1))),
          snackBarAnimationStyle: snackBarMotionStyle,
        );
      }
    }

    if (runnerState.unavailable) {
      return Column(
        children: [
          Expanded(
            child: Emoticons(
              title: l10n.migrationIdentityUnavailable,
              button: TextButton(
                onPressed: runnerState.retryIdentity,
                child: Text(l10n.retry),
              ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: onBack, child: Text(l10n.back)),
            ),
          ),
        ],
      );
    }
    if (runnerState.startupError != null) {
      return Column(
        children: [
          Expanded(
            child: Emoticons(
              title: runnerState.startupError,
              button: TextButton(
                onPressed: runnerState.retryStartup,
                child: Text(l10n.retry),
              ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            child: Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: onBack, child: Text(l10n.back)),
            ),
          ),
        ],
      );
    }
    if (r == null) {
      return const Center(child: BusyCircularProgressIndicator());
    }

    return AnimatedBuilder(
      animation: r,
      builder: (context, _) {
        final entry = r.entries.first;
        final busy =
            committing.value ||
            r.isBusy(entry.fromMangaId) ||
            entry.phase == BulkEntryPhase.copying ||
            entry.phase == BulkEntryPhase.removing;
        final picked = selected.value;
        final inspecting = picked != null && !entry.targetInspected;
        final blocked = picked == null
            ? null
            : migrationBlockReasonText(l10n, entry);
        final failed =
            entry.phase == BulkEntryPhase.failed ||
            entry.phase == BulkEntryPhase.dirtyBlocked;
        final failure = failed
            ? migrationFailureText(l10n, entry) ??
                  (entry.message?.trim().isNotEmpty == true
                      ? entry.message!.trim()
                      : entry.blockKind == null
                      ? l10n.migrationFailedGeneric
                      : null)
            : null;
        final canCopy =
            !busy &&
            picked != null &&
            (r.isCopyable(entry) || (failed && !entry.isSelfTarget));
        final canMigrate =
            !busy &&
            picked != null &&
            !inspecting &&
            !entry.blocksMigrate &&
            (r.isMigratable(entry) || (failed && !entry.isSelfTarget));

        final originText = migrationSeriesSubtitle(
          l10n,
          sourceName: entry.fromSourceName,
          latestChapter: entry.fromLatestChapter,
          includeUnknownLatest: false,
        );

        return PopScope(
          canPop: !busy,
          child: Column(
            children: [
              if (busy) const LinearProgressIndicator(),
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
                    enabled: !busy,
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
                          latestChapter: entry.toLatestChapter,
                          chapterCount: entry.toChapterCount,
                          chaptersLoaded: entry.toChaptersLoaded,
                          bannerMessage:
                              failure ??
                              blocked ??
                              (!inspecting && entry.toChaptersLoaded
                                  ? l10n.migrationReadyToMigrate
                                  : null),
                          bannerError: blocked != null || failure != null,
                          chapters: chapters.value,
                          busy: busy,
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        originText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.textTheme.bodySmall?.copyWith(
                          color: context.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: busy ? null : onBack,
                      child: Text(l10n.back),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: canCopy
                          ? () => confirmAndCommit(deleteSource: false)
                          : null,
                      child: Text(l10n.migrationActionCopy),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: canMigrate
                          ? () => confirmAndCommit(deleteSource: true)
                          : null,
                      child: Text(l10n.migrationActionMigrate),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
