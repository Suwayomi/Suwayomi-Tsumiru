// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:flutter_test/flutter_test.dart';
import 'package:tsumiru/src/features/migration/domain/bulk_migration_types.dart';
import 'package:tsumiru/src/features/migration/domain/concurrency.dart';
import 'package:tsumiru/src/features/migration/domain/smart_search_engine.dart';

void main() {
  group('SmartSearchEngine.regularSearch', () {
    const engine = SmartSearchEngine();

    test('picks the highest-scoring candidate and rejects the 0.4 floor', () async {
      final r = await engine.regularSearch(
        title: 'Solo Leveling',
        search: (q) async => [
          (id: 1, title: 'Solo Max Level', thumbnailUrl: null),
          (id: 2, title: 'Solo Leveling', thumbnailUrl: null),
        ],
      );
      expect(r.mangaId, 2);
      expect(r.confidence, 1.0);

      // Komikku would shortcut a single candidate to 1.0; we compute the real
      // score and reject it below the 0.4 floor.
      final lone = await engine.regularSearch(
        title: 'Solo Leveling',
        search: (q) async => [
          (id: 9, title: 'Completely Different Manga', thumbnailUrl: null),
        ],
      );
      expect(lone.hasMatch, isFalse);
    });
  });

  group('SmartSearchEngine.deepSearch', () {
    test(
        'matches a noisy title by keyword without dropping non-Latin letters',
        () async {
      const engine = SmartSearchEngine();
      Future<List<SearchCandidate>> search(String query) async {
        if (query == 'leveling') {
          return const [
            (id: 1, title: 'Solo Leveling', thumbnailUrl: null),
          ];
        }
        return const [];
      }

      final r = await engine.deepSearch(
        title: 'Solo Leveling (Official)',
        search: search,
      );
      expect(r.mangaId, 1);

      final excluded = await engine.deepSearch(
        title: 'Solo Leveling (Official)',
        search: search,
        excludeId: 1,
      );
      expect(excluded.hasMatch, isFalse);

      final queries = <String>[];
      await engine.deepSearch(
        title: '進撃の巨人 Season 2',
        search: (q) async {
          queries.add(q);
          return const [
            (id: 5, title: '鬼滅の刃 Season 2', thumbnailUrl: null),
          ];
        },
      );
      expect(queries.any((q) => q.contains('進撃の巨人')), isTrue);

      final thaiQueries = <String>[];
      await engine.deepSearch(
        title: 'ดาบพิฆาตอสูร',
        search: (q) async {
          thaiQueries.add(q);
          return const [];
        },
      );
      expect(thaiQueries, contains('ดาบพิฆาตอสูร'));
    });
  });

  group('buildSmartMatcher', () {
    test('searches the origin source and skips the series itself', () async {
      final searched = <String>[];
      final matcher = buildSmartMatcher(
        search: (sourceId, query) async {
          searched.add(sourceId);
          return const [
            (id: 1, title: 'Solo Leveling', thumbnailUrl: null),
            (id: 7, title: 'Solo Leveling', thumbnailUrl: null),
          ];
        },
        targetSourceIds: const ['s1'],
        rateLimiter: RateLimiter(minInterval: Duration.zero),
      );

      final outcome = await matcher(
        BulkMigrationEntry(
          fromMangaId: 1,
          fromTitle: 'Solo Leveling',
          fromSourceId: 's1',
        ),
        CancelToken(),
      );

      expect(searched, contains('s1'));
      expect(outcome.toMangaId, 7);
      expect(outcome.toSourceId, 's1');
    });

    group('puts the origin source last', () {
      final searched = <String>[];
      setUp(searched.clear);

      BulkMatcher matcher(
        List<SearchCandidate> Function(String sourceId) results,
      ) => buildSmartMatcher(
        search: (sourceId, query) async {
          searched.add(sourceId);
          return results(sourceId);
        },
        targetSourceIds: const ['s1', 's2', 's3'],
        rateLimiter: RateLimiter(minInterval: Duration.zero),
      );
      Future<MatchOutcome> run(BulkMatcher matcher) => matcher(
        BulkMigrationEntry(
          fromMangaId: 1,
          fromTitle: 'Solo Leveling',
          fromSourceId: 's1',
        ),
        CancelToken(),
      );

      test('so a sequel there does not win', () async {
        final outcome = await run(
          matcher(
            (id) => switch (id) {
              's1' => const [
                (id: 7, title: 'Solo Leveling 2', thumbnailUrl: null),
              ],
              's3' => const [
                (id: 9, title: 'Solo Leveling', thumbnailUrl: null),
              ],
              _ => const [],
            },
          ),
        );
        expect(outcome.toMangaId, 9);
        expect(searched.toSet(), ['s2', 's3']);
      });

      test('so an error there does not hide a match', () async {
        final outcome = await run(
          matcher(
            (id) => id == 's1'
                ? throw StateError('source down')
                : const [(id: 9, title: 'Solo Leveling', thumbnailUrl: null)],
          ),
        );
        expect(outcome.toMangaId, 9);
      });

      test('and still searches it', () async {
        final outcome = await run(
          matcher(
            (id) => id == 's1'
                ? const [(id: 7, title: 'Solo Leveling', thumbnailUrl: null)]
                : const [],
          ),
        );
        expect(outcome.toMangaId, 7);
        expect(searched.toSet().toList(), ['s2', 's3', 's1']);
      });
    });
  });
}
