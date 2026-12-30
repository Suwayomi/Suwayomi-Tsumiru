// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../../../widgets/popup_widgets/confirm_action.dart';
import '../../../../library/presentation/library/controller/library_manga_list.dart';
import '../../../../migration/controller/bulk_migration_providers.dart';
import '../../../../migration/data/bulk_migration_runner.dart';
import '../../../../migration/domain/bulk_migration_types.dart';
import '../../../../migration/domain/migration_models.dart';
import '../../../../migration/presentation/migration_block_reason_text.dart';
import '../../../../offline/data/offline_download_providers.dart';
import '../../../domain/manga/manga_model.dart';
import '../controller/manga_details_controller.dart';

/// Uses the migration runner and pinned target to preserve safety gates; returns true on completion.
Future<bool> migrateDuplicateIntoCandidate(
  WidgetRef ref,
  BuildContext context, {
  required MangaDto from,
  required MangaDto to,
}) async {
  if (!await confirmAction(
        context,
        title: context.l10n.migrationActionMigrate,
        message: context.l10n.confirmDuplicateMigrationMessage(
          '${from.title} (${from.source?.displayName ?? from.sourceId})',
          '${to.title} (${to.source?.displayName ?? to.sourceId})',
        ),
        action: context.l10n.migrationActionMigrate,
      ) ||
      !context.mounted) {
    return false;
  }
  final container = ProviderScope.containerOf(context, listen: false);
  final runner = buildBulkMigrationRunner(
    container: container,
    entries: [
      BulkMigrationEntry(
        fromMangaId: from.id,
        fromTitle: from.title,
        fromSourceId: from.sourceId,
        fromThumbnailUrl: from.displayCoverUrl,
        fromSourceName: from.source?.displayName,
        fromChapterCount: from.chapters.totalCount,
      ),
    ],
    targetSourceIds: [to.sourceId],
    options: const MigrationOption(migrateTracking: true),
    // Use the container so reconciliation survives dialog disposal.
    onSourceRemoved: (id) => reconcileMangaContainer(container, id),
  );
  runner.overrideTarget(
    from.id,
    to.id,
    to.title,
    toThumbnailUrl: to.displayCoverUrl,
    toSourceName: to.source?.displayName,
    toSourceId: to.sourceId,
    allowSameSource: true,
  );

  final entry = runner.entries.single;
  var attempt = await _commitWithProgress(context, runner, from);
  if (!attempt.done && runner.isCancelled) {
    await runner.resumeAfterCancel();
    return false;
  }
  if (!attempt.done && context.mounted && entry.needsUnmatchedConsent) {
    final count = entry.toUnmatchedState;
    final consent = await confirmAction(
      context,
      title: context.l10n.migrationActionMigrate,
      message: context.l10n.migrationUnmatchedWarning(count),
      action: context.l10n.migrationActionMigrate,
    );
    if (!context.mounted || !consent) return false;
    runner.acceptUnmatched(from.id, to.id, count);
    runner.approve(from.id);
    attempt = await _commitWithProgress(context, runner, from);
    if (!attempt.done && runner.isCancelled) {
      await runner.resumeAfterCancel();
      return false;
    }
  }
  final failure = attempt.blockReason;
  if (!attempt.done && failure != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(failure)),
      snackBarAnimationStyle: context.snackBarMotionStyle,
    );
  }
  if (attempt.done) {
    container.invalidate(libraryMangaListProvider);
    container.invalidate(mangaChapterListProvider(mangaId: to.id));
  }
  return attempt.done;
}

Future<({bool done, String? blockReason})> _commitWithProgress(
  BuildContext context,
  BulkMigrationRunner runner,
  MangaDto from,
) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  var dialogOpen = true;
  BuildContext? dialogContext;
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        dialogContext = ctx;
        return _SingleMigrationProgressDialog(
          runner: runner,
          fromMangaId: from.id,
          onCancel: runner.cancel,
        );
      },
      animationStyle: context.motionStyle,
    ).then((_) {
      dialogOpen = false;
    }),
  );

  // commitOne can throw CancelledException; finally must close the non-dismissible dialog.
  var done = false;
  String? blockReason;
  try {
    await runner.commitOne(from.id, deleteSource: true);
    done = _isDone(runner, from.id);
    if (!done && context.mounted) {
      blockReason = _entryMessage(context, runner, from.id);
    }
  } finally {
    if (dialogOpen) {
      if (dialogContext != null && dialogContext!.mounted) {
        Navigator.of(dialogContext!).pop();
      } else {
        navigator.pop();
      }
    }
  }
  return (done: done, blockReason: blockReason);
}

bool _isDone(BulkMigrationRunner runner, int fromMangaId) {
  for (final e in runner.entries) {
    if (e.fromMangaId == fromMangaId) return e.phase == BulkEntryPhase.done;
  }
  return false;
}

String? _entryMessage(
  BuildContext context,
  BulkMigrationRunner runner,
  int fromMangaId,
) {
  for (final e in runner.entries) {
    if (e.fromMangaId != fromMangaId) continue;
    final failure = migrationFailureText(context.l10n, e);
    if (failure != null) return failure;
    final blocked = migrationBlockReasonText(context.l10n, e);
    if (blocked != null) return blocked;
    final message = e.message?.trim();
    if (message != null && message.isNotEmpty) return message;
    return null;
  }
  return null;
}

class _SingleMigrationProgressDialog extends StatelessWidget {
  const _SingleMigrationProgressDialog({
    required this.runner,
    required this.fromMangaId,
    required this.onCancel,
  });

  final BulkMigrationRunner runner;
  final int fromMangaId;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: runner,
      builder: (context, _) {
        final settled = _isSettled(runner, fromMangaId);
        return PopScope(
          canPop: runner.isCancelled,
          child: AlertDialog(
            content: LinearProgressIndicator(value: settled ? 1 : null),
            actions: [
              TextButton(
                onPressed: onCancel,
                child: Text(
                  MaterialLocalizations.of(context).cancelButtonLabel,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  static bool _isSettled(BulkMigrationRunner runner, int fromMangaId) {
    for (final e in runner.entries) {
      if (e.fromMangaId != fromMangaId) continue;
      return e.phase == BulkEntryPhase.done ||
          e.phase == BulkEntryPhase.failed ||
          e.phase == BulkEntryPhase.dirtyBlocked;
    }
    return true;
  }
}
