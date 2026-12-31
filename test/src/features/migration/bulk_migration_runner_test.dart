// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tsumiru/src/features/migration/data/bulk_migration_runner.dart';
import 'package:tsumiru/src/features/migration/data/migration_journal.dart';
import 'package:tsumiru/src/features/migration/data/migration_repository.dart';
import 'package:tsumiru/src/features/migration/domain/bulk_migration_types.dart';
import 'package:tsumiru/src/features/migration/domain/chapter_matcher.dart';
import 'package:tsumiru/src/features/migration/domain/concurrency.dart';
import 'package:tsumiru/src/features/migration/domain/migration_models.dart';

/// Controllable fake — records copy/remove calls and can be told to fail.
class FakeMigrationRepository implements MigrationRepository {
  final List<int> copyCalls = [];
  final List<int> removeCalls = [];

  /// Records the overwrite flag each copy was called with, keyed by fromMangaId.
  final Map<int, bool> copyOverwriteFlags = {};

  /// fromMangaId → number of times to fail copy before succeeding.
  final Map<int, int> copyFailuresRemaining;
  final Set<int> removeShouldFail;
  final bool sourceInLibrary;

  /// fromMangaId → preflight result to return.
  final Map<int, MigrationMergePreflight> preflights;

  FakeMigrationRepository({
    Map<int, int>? copyFailuresRemaining,
    Set<int>? removeShouldFail,
    Map<int, MigrationMergePreflight>? preflights,
    this.sourceInLibrary = true,
  }) : copyFailuresRemaining = copyFailuresRemaining ?? {},
       removeShouldFail = removeShouldFail ?? {},
       preflights = preflights ?? {};

  @override
  Future<MigrationMergePreflight> preflightMerge(
    int fromMangaId,
    int toMangaId,
  ) async =>
      preflights[fromMangaId] ??
      const MigrationMergePreflight(targetInLibrary: false);

  @override
  Future<MigrationCopyResult> copyMangaData(
    int fromMangaId,
    int toMangaId,
    MigrationOption options, [
    BuildContext? context,
    bool Function()? isCancelled,
  ]) async {
    copyCalls.add(fromMangaId);
    copyOverwriteFlags[fromMangaId] = options.overwriteExistingTracking;
    final remaining = copyFailuresRemaining[fromMangaId] ?? 0;
    if (remaining > 0) {
      copyFailuresRemaining[fromMangaId] = remaining - 1;
      return MigrationCopyResult(
        success: false,
        sourceInLibrary: sourceInLibrary,
        warnings: const ['simulated copy failure'],
      );
    }
    return MigrationCopyResult(
      success: true,
      sourceInLibrary: sourceInLibrary,
      migratedChapters: 3,
      copiedSourceRecordIds: const [700],
    );
  }

  @override
  Future<({bool success, List<String> warnings})> removeSourceManga(
    int fromMangaId, {
    List<int> copiedSourceRecordIds = const [],
  }) async {
    removeCalls.add(fromMangaId);
    if (removeShouldFail.contains(fromMangaId)) {
      return (success: false, warnings: const ['simulated remove failure']);
    }
    return (success: true, warnings: const <String>[]);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} not stubbed');

  @override
  Future<void> cancelMigration() async {}
}

class _GatedCopyRepository extends FakeMigrationRepository {
  final Completer<void> gate = Completer<void>();

  @override
  Future<MigrationCopyResult> copyMangaData(
    int fromMangaId,
    int toMangaId,
    MigrationOption options, [
    BuildContext? context,
    bool Function()? isCancelled,
  ]) async {
    await gate.future;
    return super.copyMangaData(
      fromMangaId,
      toMangaId,
      options,
      context,
      isCancelled,
    );
  }
}

const _chapter = ChapterState(
  id: 10,
  chapterNumber: 1,
  name: 'c1',
  isRead: false,
  isBookmarked: false,
  lastPageRead: 0,
);

BulkMigrationEntry entry(int from, {int? to, String? fromSourceId}) {
  final e = BulkMigrationEntry(
    fromMangaId: from,
    fromTitle: 'M$from',
    fromSourceId: fromSourceId,
  );
  if (to != null) {
    e.toMangaId = to;
    e.toTitle = 'T$to';
    e.confidence = 1.0;
    e.phase = BulkEntryPhase.ready;
  }
  return e;
}

BulkMigrationRunner makeRunner({
  required FakeMigrationRepository repo,
  required MigrationJournal journal,
  required List<BulkMigrationEntry> entries,
  MigrationOption options = const MigrationOption(),
  DirtyGate? dirtyGate,
  bool Function()? isSessionCurrent,
  Future<void> Function(int, int, MigrationOption)? migrateLocalState,
  bool Function()? isReauthNeeded,
  Future<void> Function(CancelToken)? waitAuthReady,
  BulkMatcher? matcher,
  Future<void> Function(int)? onSourceRemoved,
  DeleteSourceDownloads? deleteSourceDownloads,
  Future<List<ChapterState>?> Function(int)? loadTargetChapters,
  Future<List<ChapterState>?> Function(int)? loadSourceChapters,
}) => BulkMigrationRunner(
  repo: repo,
  journal: journal,
  isSessionCurrent: isSessionCurrent,
  migrateLocalState: migrateLocalState,
  options: options,
  entries: entries,
  matcher:
      matcher ??
      (e, t) async => MatchOutcome(toMangaId: e.toMangaId, confidence: 1.0),
  loadTargetChapters: loadTargetChapters,
  loadSourceChapters: loadSourceChapters,
  dirtyGate: dirtyGate ?? (id, t) async => true,
  isReauthNeeded: isReauthNeeded ?? () => false,
  waitAuthReady: waitAuthReady ?? (t) async {},
  onSourceRemoved: onSourceRemoved,
  deleteSourceDownloads: deleteSourceDownloads,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late MigrationJournal journal;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    journal = MigrationJournal(await SharedPreferences.getInstance());
  });

  test(
    'account journals survive restart without adopting another account or legacy data',
    () async {
      final prefs = await SharedPreferences.getInstance();
      const entry = MigrationJournalEntry(
        fromMangaId: 1,
        toMangaId: 2,
        state: MigrationPairState.copying,
        options: MigrationOption(),
      );
      await journal.put(entry);
      final legacy = prefs.getString(MigrationJournal.prefsKey);
      final first = MigrationJournal(prefs, accountId: 'account-a');
      final second = MigrationJournal(prefs, accountId: 'account-b');
      expect(first.entries(), isEmpty);
      expect(second.entries(), isEmpty);
      await first.put(entry);
      await second.put(entry.copyWith(state: MigrationPairState.copied));
      expect(
        MigrationJournal(prefs, accountId: 'account-a').entryFor(1)!.state,
        MigrationPairState.copying,
      );
      expect(
        MigrationJournal(prefs, accountId: 'account-b').entryFor(1)!.state,
        MigrationPairState.copied,
      );
      expect(prefs.getString(MigrationJournal.prefsKey), legacy);
    },
  );

  group('commit — Migrate', () {
    test('copies then removes, marks done, clears journal', () async {
      final repo = FakeMigrationRepository();
      final runner = makeRunner(
        repo: repo,
        journal: journal,
        entries: [entry(1, to: 100)],
      );
      await runner.commit(deleteSource: true);
      expect(runner.entries.single.phase, BulkEntryPhase.done);
      expect(repo.copyCalls, [1]);
      expect(repo.removeCalls, [1]);
      expect(journal.entries(), isEmpty);
    });

    test(
      'a cancelled migration keeps the original after the page is left',
      () async {
        final repo = _GatedCopyRepository();
        final runner = makeRunner(
          repo: repo,
          journal: journal,
          entries: [entry(1, to: 100)],
        );
        final commit = runner.commit(deleteSource: true);
        await pumpEventQueue();
        runner.cancelByUser();
        runner.cancel();
        repo.gate.complete();
        await commit;
        expect(repo.removeCalls, isEmpty);
        expect(journal.entries(), isEmpty);

        final leftRepo = _GatedCopyRepository();
        final left = makeRunner(
          repo: leftRepo,
          journal: journal,
          entries: [entry(1, to: 100)],
        );
        final leftCommit = left.commit(deleteSource: true);
        await pumpEventQueue();
        left.cancel();
        leftRepo.gate.complete();
        await leftCommit;
        expect(leftRepo.removeCalls, isEmpty);
        expect(journal.entryFor(1), isNotNull);
      },
    );

    test('copy failure keeps the source and does NOT remove', () async {
      final repo = FakeMigrationRepository(copyFailuresRemaining: {1: 1});
      final runner = makeRunner(
        repo: repo,
        journal: journal,
        entries: [entry(1, to: 100)],
      );
      await runner.commit(deleteSource: true);
      expect(runner.entries.single.phase, BulkEntryPhase.failed);
      expect(repo.removeCalls, isEmpty);
      expect(journal.entryFor(1)!.state, MigrationPairState.failed);
    });

    test('two concurrent commitOne calls on one entry produce one copy', () async {
      final repo = FakeMigrationRepository();
      final runner = makeRunner(
        repo: repo,
        journal: journal,
        entries: [entry(1, to: 100)],
      );
      await Future.wait([
        runner.commitOne(1, deleteSource: false),
        runner.commitOne(1, deleteSource: false),
      ]);
      expect(repo.copyCalls, [1]);
      expect(runner.entries.single.phase, BulkEntryPhase.done);
    });

    test('concurrent Copy and Migrate rows keep their own modes', () async {
      final repo = FakeMigrationRepository();
      final runner = makeRunner(
        repo: repo,
        journal: journal,
        entries: [entry(1, to: 100), entry(2, to: 200)],
      );
      await Future.wait([
        runner.commitOne(1, deleteSource: false),
        runner.commitOne(2, deleteSource: true),
      ]);
      expect(runner.entries[0].phase, BulkEntryPhase.done);
      expect(runner.entries[1].phase, BulkEntryPhase.done);
      expect(repo.copyCalls, unorderedEquals([1, 2]));
      expect(
        repo.removeCalls,
        contains(2),
        reason: 'the Migrate row original is removed',
      );
      expect(
        repo.removeCalls,
        isNot(contains(1)),
        reason: 'the Copy row original is kept',
      );
    });

    test(
      'commitOne approves a needsReview match while bulk commit leaves it',
      () async {
        final repo = FakeMigrationRepository();
        final runner = makeRunner(
          repo: repo,
          journal: journal,
          entries: [entry(1, to: 100)..phase = BulkEntryPhase.needsReview],
        );
        await runner.commit(deleteSource: false);
        expect(repo.copyCalls, isEmpty);
        expect(runner.entries.single.phase, BulkEntryPhase.needsReview);
        await runner.commitOne(1, deleteSource: false);
        expect(repo.copyCalls, [1]);
        expect(runner.entries.single.phase, BulkEntryPhase.done);
      },
    );

    test('migrate on unmatched entry needs consent to remove the source', () async {
      final repo = FakeMigrationRepository();
      final unmatched = entry(1, to: 100)
        ..toChaptersLoaded = true
        ..toChapterCount = 2
        ..toUnmatchedState = 1
        ..targetInspected = true;
      final runner = makeRunner(
        repo: repo,
        journal: journal,
        entries: [unmatched],
      );
      await runner.commitOne(1, deleteSource: true);
      expect(repo.copyCalls, isEmpty);
      expect(repo.removeCalls, isEmpty);
      expect(runner.entries.single.phase, BulkEntryPhase.failed);
      runner.acceptUnmatched(1, 100, 1);
      runner.approve(1);
      await runner.commitOne(1, deleteSource: true);
      expect(repo.copyCalls, [1]);
      expect(repo.removeCalls, [1]);
      expect(runner.entries.single.phase, BulkEntryPhase.done);
    });

  });

  group('self-target refusal', () {
    test('self-targets are refused and never committed', () async {
      Future<void> check({required bool deleteSource}) async {
        final repo = FakeMigrationRepository();
        final runner = makeRunner(
          repo: repo,
          journal: journal,
          entries: [entry(1, fromSourceId: 's1')],
        );
        runner.overrideTarget(1, 1, 'M1', toSourceId: 's1');
        await runner.commit(deleteSource: deleteSource);
        expect(repo.copyCalls, isEmpty);
        expect(repo.removeCalls, isEmpty);
        final e = runner.entries.single;
        expect(e.phase, BulkEntryPhase.failed);
        expect(e.blocksMigrate, isTrue);
        expect(e.blockKind, MigrationBlockKind.selfTarget);
        expect(e.message, isNull);
      }

      await check(deleteSource: true);
      await check(deleteSource: false);
    });

    test('another series of the same source migrates', () async {
      Future<void> check({required bool deleteSource}) async {
        final repo = FakeMigrationRepository();
        final runner = makeRunner(
          repo: repo,
          journal: journal,
          entries: [entry(1, fromSourceId: 's1')],
        );
        runner.overrideTarget(1, 200, 'T200', toSourceId: 's1');
        expect(runner.entries.single.isSelfTarget, isFalse);
        await runner.commit(deleteSource: deleteSource);
        expect(runner.entries.single.phase, BulkEntryPhase.done);
        expect(repo.copyCalls, [1]);
        expect(repo.removeCalls, deleteSource ? [1] : isEmpty);
      }

      await check(deleteSource: true);
      await check(deleteSource: false);
    });
  });

  group('two rows of one run', () {
    Future<(FakeMigrationRepository, BulkMigrationRunner)> pair() async {
      final repo = FakeMigrationRepository();
      final runner = makeRunner(
        repo: repo,
        journal: journal,
        entries: [entry(1, to: 2), entry(2, to: 1)],
        loadTargetChapters: (_) async => const [_chapter],
        loadSourceChapters: (_) async => const [_chapter],
      );
      return (repo, runner);
    }

    test('never remove each other', () async {
      final (repo, runner) = await pair();
      await runner.commit(deleteSource: true);
      await runner.commitOne(1, deleteSource: true);
      expect(repo.copyCalls, isEmpty);
      expect(repo.removeCalls, isEmpty);
      for (final e in runner.entries) {
        expect(e.blockKind, MigrationBlockKind.targetAlsoMigrating);
        expect(e.phase, BulkEntryPhase.failed);
      }
    });

    test('may still be copied', () async {
      final (repo, runner) = await pair();
      await runner.commit(deleteSource: false);
      expect(repo.copyCalls, unorderedEquals([1, 2]));
      expect(repo.removeCalls, isEmpty);
    });

    for (final (name, drop) in [
      ('skipped', (BulkMigrationRunner r) => r.skip(2)),
      ('removed', (BulkMigrationRunner r) => r.remove(2)),
    ]) {
      test('a $name row is a valid target again', () async {
        final (repo, runner) = await pair();
        await runner.commit(deleteSource: true);
        drop(runner);
        await runner.retryOne(1);
        expect(repo.copyCalls, [1]);
        expect(repo.removeCalls, [1]);
      });
    }

    test('a series already migrated in the run stays refused', () async {
      final repo = FakeMigrationRepository();
      final runner = makeRunner(
        repo: repo,
        journal: journal,
        entries: [entry(1, to: 2), entry(2, to: 100)],
      );
      await runner.commitOne(2, deleteSource: true);
      await runner.commitOne(1, deleteSource: true);
      expect(repo.removeCalls, [2]);
    });
  });

  group('old downloads', () {
    Future<bool?> keepsServerFiles(String? from, String? to) async {
      bool? keep;
      final runner = makeRunner(
        repo: FakeMigrationRepository(),
        journal: journal,
        entries: [entry(1, fromSourceId: from)],
        options: const MigrationOption(deleteOldDownloads: true),
        deleteSourceDownloads: (_, _, {required keepServerFiles}) async {
          keep = keepServerFiles;
        },
      )..overrideTarget(1, 100, 'T100', toSourceId: to);
      await runner.commit(deleteSource: true);
      return keep;
    }

    test('stay on the server within one source only', () async {
      expect(await keepsServerFiles('s1', 's1'), isTrue);
      expect(await keepsServerFiles('s1', 's2'), isFalse);
      expect(await keepsServerFiles('s1', null), isTrue);
    });

    test('are treated the same after a restart', () async {
      Future<bool?> recover(Map<String, dynamic> saved) async {
        bool? keep;
        await journal.put(MigrationJournalEntry.fromJson(saved));
        await recoverMigrationJournal(
          repo: FakeMigrationRepository(),
          journal: MigrationJournal(await SharedPreferences.getInstance()),
          deleteSourceDownloads: (_, _, {required keepServerFiles}) async {
            keep = keepServerFiles;
          },
        );
        return keep;
      }

      Map<String, dynamic> saved({required bool shared}) =>
          MigrationJournalEntry(
            fromMangaId: 1,
            toMangaId: 2,
            state: MigrationPairState.removed,
            options: const MigrationOption(
              deleteOldDownloads: true,
              migrateDownloads: false,
            ),
            mayShareServerFiles: shared,
          ).toJson();

      expect(await recover(saved(shared: true)), isTrue);
      expect(await recover(saved(shared: false)), isFalse);
      final older = saved(shared: false)..remove('shared');
      expect(await recover(older), isTrue, reason: 'the sources are unknown');
    });
  });

  group('retryOne', () {
    test('a retry after a failed source load completes the migration', () async {
      var sourceCalls = 0;
      final repo = FakeMigrationRepository();
      final runner = makeRunner(
        repo: repo,
        journal: journal,
        entries: [entry(1, to: 100)],
        loadTargetChapters: (_) async => const [
          ChapterState(
            id: 10,
            chapterNumber: 1,
            name: 'c1',
            isRead: false,
            isBookmarked: false,
            lastPageRead: 0,
          ),
        ],
        loadSourceChapters: (_) async {
          if (sourceCalls++ == 0) throw Exception('flaky network');
          return const <ChapterState>[];
        },
      );
      await runner.commit(deleteSource: true);
      expect(runner.entries.single.phase, BulkEntryPhase.failed);
      expect(runner.entries.single.blocksMigrate, isTrue);
      await runner.retryOne(1);
      expect(runner.entries.single.phase, BulkEntryPhase.done);
      expect(repo.copyCalls, [1]);
      expect(repo.removeCalls, [1]);
    });
  });

  group('dirty-state gate', () {
    test('blocks removal when the source is dirty', () async {
      final repo = FakeMigrationRepository();
      final runner = makeRunner(
        repo: repo,
        journal: journal,
        entries: [entry(1, to: 100)],
        dirtyGate: (id, t) async => false,
      );
      await runner.commit(deleteSource: true);
      expect(runner.entries.single.phase, BulkEntryPhase.dirtyBlocked);
      expect(repo.copyCalls, isEmpty);
      expect(repo.removeCalls, isEmpty);
    });
  });

  group('recovery (simulated mid-batch kill)', () {
    test('an interrupted migration resumes, copies again and removes the source', () async {
      // Journal copy may predate newer reads; recovery recopies before removing.
      await journal.put(
        const MigrationJournalEntry(
          fromMangaId: 1,
          toMangaId: 100,
          state: MigrationPairState.copied,
          options: MigrationOption(deleteSource: true),
          copiedSourceRecordIds: [700],
        ),
      );
      final repo = FakeMigrationRepository();
      final runner = makeRunner(repo: repo, journal: journal, entries: []);
      await runner.recover();
      expect(repo.copyCalls, [1], reason: 'removal needs a fresh copy');
      expect(repo.removeCalls, [1]);
      expect(journal.entries(), isEmpty);
    });

    test('copying → resume re-runs copy (idempotent) then removes', () async {
      await journal.put(
        const MigrationJournalEntry(
          fromMangaId: 1,
          toMangaId: 100,
          state: MigrationPairState.copying,
          options: MigrationOption(deleteSource: true),
        ),
      );
      final repo = FakeMigrationRepository();
      final runner = makeRunner(repo: repo, journal: journal, entries: []);
      await runner.recover();
      expect(repo.copyCalls, [1], reason: 'copy not proven — redo it');
      expect(repo.removeCalls, [1]);
      expect(journal.entries(), isEmpty);
    });
  });
}
