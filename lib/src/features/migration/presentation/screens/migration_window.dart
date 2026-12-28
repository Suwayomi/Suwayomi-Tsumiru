// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:hooks_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../routes/router_config.dart';
import '../../../../utils/extensions/custom_extensions.dart';
import '../../../../widgets/desktop/desktop_window.dart';
import '../../../browse_center/presentation/source/controller/source_controller.dart';
import '../../../hotkeys/data/hotkey_binding.dart';
import '../../../library/presentation/library/controller/library_manga_list.dart';
import '../../../manga_book/domain/manga/manga_model.dart';
import '../../../manga_book/presentation/manga_details/controller/manga_details_controller.dart';
import '../../controller/bulk_migration_providers.dart';
import '../../domain/migration_models.dart';
import '../widgets/migration_candidate_inspector.dart';
import '../widgets/migration_candidate_search_pane.dart';
import '../widgets/migration_config_sheet.dart';
import 'migration_bulk_config_screen.dart';
import 'migration_bulk_run_screen.dart';
import 'migration_single_search_body.dart';

final migrationWindowOpenProvider = StateProvider<bool>((Ref ref) => false);
final migrationWindowBusyProvider = StateProvider<bool>((Ref ref) => false);

Future<int?> showMigrationWindow(
  BuildContext context, {
  required List<int> mangaIds,
}) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final Object? result;
  if (GoRouter.maybeOf(context) != null) {
    result = await MigrationWindowRoute(
      ids: mangaIds.join(','),
      $extra: MigrationBulkConfigData(mangaIds: mangaIds),
    ).push<Object?>(context);
  } else {
    result = await showGeneralDialog<Object?>(
      context: context,
      barrierColor: Colors.transparent,
      pageBuilder: (context, _, _) => MigrationWindowBody(
        mangaIds: mangaIds,
        onClose: ([int? migratedToId]) =>
            Navigator.of(context).pop(migratedToId),
      ),
    );
  }
  container.invalidate(libraryMangaListProvider);
  container.invalidate(librarySourceGroupsProvider);
  return result is int ? result : null;
}

void leaveMigrationPage(BuildContext context, [Object? result]) {
  final router = GoRouter.of(context);
  if (router.canPop()) {
    router.pop(result);
    return;
  }
  final container = ProviderScope.containerOf(context, listen: false);
  container.invalidate(libraryMangaListProvider);
  container.invalidate(librarySourceGroupsProvider);
  if (result is int) {
    MangaRoute(mangaId: result).go(context);
  } else {
    const LibraryRoute(categoryId: 0).go(context);
  }
}

Future<int?> startMigration(
  BuildContext context, {
  required List<int> mangaIds,
}) async {
  if (mangaIds.isEmpty) return null;
  if (context.usesDesktopShell) {
    return showMigrationWindow(context, mangaIds: mangaIds);
  }
  final result = await MigrationBulkConfigRoute(
    ids: mangaIds.join(','),
    $extra: MigrationBulkConfigData(mangaIds: mangaIds),
  ).push<Object?>(context);
  return result is int ? result : null;
}

class MigrationWindowBody extends HookConsumerWidget {
  const MigrationWindowBody({
    super.key,
    required this.mangaIds,
    required this.onClose,
  });

  final List<int> mangaIds;
  final void Function([int? migratedToId]) onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final isSingle = mangaIds.length == 1;
    final saved = ref.watch(migrationTargetSourcesPrefProvider) ?? const [];
    final selected = useState<List<String>>([...saved]);
    final config = useState(MigrationRunConfig.defaults);
    final extraSearch = useTextEditingController();
    final run = useState<MigrationBulkRunData?>(null);
    final runSourceManga = useState<MangaDto?>(null);
    final busy = useState(false);
    final preview = useState<MigrationPreviewTarget?>(null);
    final manualSearch = useState<
      ({MangaDto source, String? originSubtitle, Completer<MangaDto?> result})?
    >(null);
    final container = ProviderScope.containerOf(context, listen: false);

    useEffect(() {
      var disposed = false;
      Future<void>.microtask(() {
        if (!disposed) {
          container.read(migrationWindowOpenProvider.notifier).state = true;
        }
      });
      return () {
        disposed = true;
        Future<void>.microtask(() {
          container.read(migrationWindowOpenProvider.notifier).state = false;
          container.read(migrationWindowBusyProvider.notifier).state = false;
        });
      };
    }, const []);

    void setBusy(bool value) {
      if (context.mounted) busy.value = value;
      Future<void>.microtask(() {
        container.read(migrationWindowBusyProvider.notifier).state = value;
      });
    }
    final allSources = ref.watch(searchableSourcesProvider).value ?? const [];
    final libraryAsync = ref.watch(libraryMangaListProvider);
    final libraryLoading = libraryAsync.isLoading && !libraryAsync.hasValue;
    final library = libraryAsync.value ?? const [];
    final originIds = migrationOriginSourceIds(library, mangaIds);
    final lookups = {
      for (final id in mangaIds)
        if (!library.any((m) => m.id == id))
          id: ref.watch(mangaWithIdProvider(mangaId: id)).value,
    };
    MangaDto? singleSourceManga;
    if (isSingle) {
      final id = mangaIds.single;
      for (final m in library) {
        if (m.id == id) {
          singleSourceManga = m;
          break;
        }
      }
      singleSourceManga ??= lookups[id];
    }
    final sourceNames = migrationOriginSourceNames(
      library,
      mangaIds,
      allSources,
      l10n.migrationSourceNotInstalled,
      mangaLookup: (id) => lookups[id],
    );
    final targetIds = [
      for (final id in selected.value)
        if (allSources.any((s) => s.id == id)) id,
    ];
    final effectiveTargetIds = [
      for (final id in targetIds)
        if (!originIds.contains(id)) id,
    ];

    void closeManualSearch([MangaDto? picked]) {
      final active = manualSearch.value;
      if (active != null && !active.result.isCompleted) {
        active.result.complete(picked);
      }
      manualSearch.value = null;
    }

    useEffect(() {
      return () {
        final active = manualSearch.value;
        if (active != null && !active.result.isCompleted) {
          active.result.complete(null);
        }
      };
    }, const []);

    Future<MangaDto?> openManualSearch(
      MangaDto source, [
      String? originSubtitle,
    ]) {
      final previous = manualSearch.value;
      if (previous != null && !previous.result.isCompleted) {
        previous.result.complete(null);
      }
      final completer = Completer<MangaDto?>();
      manualSearch.value = (
        source: source,
        originSubtitle: originSubtitle,
        result: completer,
      );
      return completer.future;
    }

    void openPreview(MigrationPreviewTarget target) {
      preview.value = target;
    }

    void closePreview() {
      preview.value = null;
    }

    final singleTitle = isSingle
        ? (runSourceManga.value ?? singleSourceManga)?.title.trim()
        : null;
    final windowTitle = singleTitle != null && singleTitle.isNotEmpty
        ? l10n.migrateSeriesNamed(singleTitle)
        : l10n.migrateSeriesCount(mangaIds.length);
    final activeSearch = manualSearch.value;
    final activePreview = preview.value;
    final mainContent = Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  windowTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.textTheme.titleLarge,
                ),
              ),
              const SizedBox(width: 16),
              _Step(
                number: 1,
                label: l10n.migrationSourcesAndOptions,
                active: run.value == null,
              ),
              const SizedBox(width: 24),
              _Step(
                number: 2,
                label: isSingle
                    ? l10n.migrationChooseMatch
                    : l10n.migrationReviewMatches,
                active: run.value != null,
              ),
              const SizedBox(width: 24),
              IconButton(
                tooltip: l10n.close,
                onPressed: busy.value ? null : () => onClose(),
                icon: const Icon(FluentIcons.dismiss_24_regular),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: run.value != null
              ? (isSingle && runSourceManga.value != null
                    ? MigrationSingleSearchBody(
                        data: run.value!,
                        sourceManga: runSourceManga.value!,
                        onBack: () {
                          run.value = null;
                          runSourceManga.value = null;
                        },
                        onFinished: (migratedToId) => onClose(migratedToId),
                        onBusyChanged: setBusy,
                      )
                    : MigrationBulkRunBody(
                        data: run.value!,
                        onBack: () {
                          run.value = null;
                          runSourceManga.value = null;
                        },
                        onFinished: (migratedToId) => onClose(migratedToId),
                        onSearchManually: openManualSearch,
                        onPreviewManga: openPreview,
                        onBusyChanged: setBusy,
                        windowed: true,
                      ))
              : Column(
                  children: [
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            flex: 5,
                            child: MigrationTargetSourcePicker(
                              selectedIds: selected,
                              desktop: true,
                              excludedSourceIds: originIds,
                            ),
                          ),
                          const VerticalDivider(width: 1),
                          Expanded(
                            flex: 3,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: MigrationConfigOptions(
                                config: config.value,
                                onChanged: (value) => config.value = value,
                                extraSearch: extraSearch,
                                showBulkOptions: !isSingle,
                              ),
                            ),
                          ),
                        ],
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
                              sourceNames.isEmpty
                                  ? l10n.migrationSeriesCount(
                                      mangaIds.length,
                                    )
                                  : l10n.migrationSeriesFromSource(
                                      mangaIds.length,
                                      sourceNames,
                                    ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.textTheme.bodySmall?.copyWith(
                                color: context.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => onClose(),
                            child: Text(
                              MaterialLocalizations.of(
                                context,
                              ).cancelButtonLabel,
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton(
                            onPressed:
                                effectiveTargetIds.isEmpty || libraryLoading
                                ? null
                                : () {
                                    ref
                                        .read(
                                          migrationTargetSourcesPrefProvider
                                              .notifier,
                                        )
                                        .update(targetIds);
                                    final options = config.value;
                                    final query = extraSearch.text.trim();
                                    runSourceManga.value = singleSourceManga;
                                    run.value = MigrationBulkRunData(
                                      mangaIds: mangaIds,
                                      targetSourceIds: effectiveTargetIds,
                                      options: options.toOption(
                                        deleteSource: true,
                                      ),
                                      hideUnmatched: options.hideUnmatched,
                                      hideWithoutUpdates:
                                          options.hideWithoutUpdates,
                                      deepSearch: options.deepSearch,
                                      extraSearchQuery: query.isEmpty
                                          ? null
                                          : query,
                                    );
                                  },
                            child: Text(l10n.migrationContinue),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ],
    );

    void handleDismiss() {
      if (busy.value) return;
      if (activePreview != null) {
        closePreview();
      } else if (activeSearch != null) {
        closeManualSearch();
      } else {
        onClose();
      }
    }

    return PopScope(
      canPop: !busy.value && activePreview == null && activeSearch == null,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (busy.value) return;
        if (activePreview != null) {
          closePreview();
        } else if (activeSearch != null) {
          closeManualSearch();
        }
      },
      child: Actions(
        actions: {
          EscapeIntent: CallbackAction<EscapeIntent>(
            onInvoke: (_) {
              handleDismiss();
              return null;
            },
          ),
          GoBackIntent: CallbackAction<GoBackIntent>(
            onInvoke: (_) {
              handleDismiss();
              return null;
            },
          ),
          OpenSearchIntent: CallbackAction<OpenSearchIntent>(
            onInvoke: (_) => null,
          ),
          OpenLibraryIntent: CallbackAction<OpenLibraryIntent>(
            onInvoke: (_) => null,
          ),
          OpenDownloadsIntent: CallbackAction<OpenDownloadsIntent>(
            onInvoke: (_) => null,
          ),
        },
        child: DesktopWindow(
          onClose: handleDismiss,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ExcludeFocus(
                excluding: activeSearch != null || activePreview != null,
                child: Offstage(
                  offstage: activeSearch != null || activePreview != null,
                  child: mainContent,
                ),
              ),
              if (activeSearch != null)
                MigrationManualSearchBody(
                  sourceManga: activeSearch.source,
                  originSubtitle:
                      activeSearch.originSubtitle ??
                      activeSearch.source.source?.displayName ??
                      allSources
                          .where((s) => s.id == activeSearch.source.sourceId)
                          .map((s) => s.displayName)
                          .firstOrNull,
                  onSelected: closeManualSearch,
                  onClose: closeManualSearch,
                  onCloseWindow: () => onClose(),
                ),
              if (activePreview != null)
                MigrationInlinePreview(
                  target: activePreview,
                  onBack: closePreview,
                  onCloseWindow: () => onClose(),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({
    required this.number,
    required this.label,
    required this.active,
  });

  final int number;
  final String label;
  final bool active;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      CircleAvatar(
        radius: 11,
        backgroundColor: active
            ? context.colorScheme.primary
            : context.colorScheme.surfaceContainerHighest,
        foregroundColor: active
            ? context.colorScheme.onPrimary
            : context.colorScheme.onSurfaceVariant,
        child: Text(
          '$number',
          style: context.textTheme.labelSmall?.copyWith(
            color: active
                ? context.colorScheme.onPrimary
                : context.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
      const SizedBox(width: 8),
      Text(
        label,
        style: context.textTheme.labelMedium?.copyWith(
          color: active
              ? context.colorScheme.onSurface
              : context.colorScheme.onSurfaceVariant,
        ),
      ),
    ],
  );
}
