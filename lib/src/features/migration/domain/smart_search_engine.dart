// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

library;

import 'bulk_migration_types.dart';
import 'concurrency.dart';
import 'string_similarity.dart';

typedef SearchCandidate = ({int id, String title, String? thumbnailUrl});

typedef SourceSearch = Future<List<SearchCandidate>> Function(
    String sourceId, String query);

class SmartSearchResult {
  const SmartSearchResult({
    this.mangaId,
    this.title,
    this.thumbnailUrl,
    this.confidence = 0.0,
    this.singleCandidate = false,
  });

  final int? mangaId;
  final String? title;
  final String? thumbnailUrl;

  /// Actual normalized Levenshtein similarity, even for a single candidate.
  final double confidence;

  final bool singleCandidate;

  bool get hasMatch => mangaId != null;
}

final _deepSearchPunctuation = RegExp(r'[^\p{L}\p{M}\p{N}\- ]', unicode: true);
final _consecutiveSpacesRegex = RegExp(r' +');
final _chapterRefCyrillicRegexp = RegExp(r'((- часть|- глава) \d*)');
final _letterOrDigitRegex = RegExp(r'[\p{L}\p{N}]', unicode: true);

String _removeTextInBrackets(String text, bool readForward) {
  final openingChars = readForward ? '([<{' : ')]}>';
  final closingChars = readForward ? ')]}>' : '([<{';
  var depth = 0;
  final kept = <int>[];
  final runes = readForward ? text.runes : text.runes.toList().reversed;
  for (final rune in runes) {
    final char = String.fromCharCode(rune);
    if (openingChars.contains(char)) {
      depth++;
    } else if (closingChars.contains(char)) {
      if (depth > 0) depth--;
    } else if (depth == 0) {
      kept.add(rune);
    }
  }
  return String.fromCharCodes(readForward ? kept : kept.reversed);
}

String _cleanDeepSearchTitle(String title) {
  final preTitle = title.toLowerCase();
  var cleanedTitle = _removeTextInBrackets(preTitle, true);
  if (cleanedTitle.trim().length <= 5) {
    cleanedTitle = _removeTextInBrackets(preTitle, false);
  }
  cleanedTitle = cleanedTitle.replaceAll(_chapterRefCyrillicRegexp, ' ').trim();
  cleanedTitle = cleanedTitle.replaceAll(_deepSearchPunctuation, ' ');
  cleanedTitle = cleanedTitle
      .trim()
      .replaceAll(' - ', ' ')
      .replaceAll(_consecutiveSpacesRegex, ' ')
      .trim()
      .replaceAll(RegExp(r'^[\s-]+|[\s-]+$'), '');
  if (!_letterOrDigitRegex.hasMatch(cleanedTitle)) return '';
  return cleanedTitle;
}

List<String> _getDeepSearchQueries(String cleanedTitle) {
  final splitCleanedTitle = cleanedTitle.split(' ');
  final splitSortedByLargest = [...splitCleanedTitle]
    ..sort((a, b) => b.length.compareTo(a.length));
  final searchQueries = [
    [cleanedTitle],
    splitSortedByLargest.take(2),
    splitSortedByLargest.take(1),
    splitCleanedTitle.take(2),
    splitCleanedTitle.take(1),
  ];
  return searchQueries.map((q) => q.join(' ').trim()).toSet().toList();
}

class SmartSearchEngine {
  const SmartSearchEngine({
    this.eligibleThreshold = 0.4,
    this.extraSearchParams,
  });

  /// Eligibility floor, separate from the auto-migrate threshold.
  final double eligibleThreshold;
  final String? extraSearchParams;

  String _queryWithExtra(String query) {
    final extra = extraSearchParams?.trim();
    return (extra != null && extra.isNotEmpty) ? '$query $extra' : query;
  }

  (SearchCandidate?, double) _bestCandidate(
    String title,
    List<SearchCandidate> candidates,
    int? excludeId,
  ) {
    SearchCandidate? best;
    var bestScore = -1.0;
    for (final c in candidates) {
      if (excludeId != null && c.id == excludeId) continue;
      final score = normalizedLevenshteinSimilarity(title, c.title);
      if (score < eligibleThreshold) continue;
      if (score > bestScore) {
        bestScore = score;
        best = c;
      }
    }
    return (best, bestScore);
  }

  /// Returns the best eligible match excluding [excludeId]; a lone candidate still gets its real score.
  Future<SmartSearchResult> regularSearch({
    required String title,
    required Future<List<SearchCandidate>> Function(String query) search,
    int? excludeId,
  }) async {
    final candidates = await search(sanitizeQuery(_queryWithExtra(title)));
    if (candidates.isEmpty) return const SmartSearchResult();

    final singleCandidate = candidates.length == 1;
    final (best, bestScore) = _bestCandidate(title, candidates, excludeId);
    if (best == null) return const SmartSearchResult();
    return SmartSearchResult(
      mangaId: best.id,
      title: best.title,
      thumbnailUrl: best.thumbnailUrl,
      confidence: bestScore,
      singleCandidate: singleCandidate,
    );
  }

  Future<SmartSearchResult> deepSearch({
    required String title,
    required Future<List<SearchCandidate>> Function(String query) search,
    int? excludeId,
  }) async {
    final cleanedTitle = _cleanDeepSearchTitle(title);
    if (cleanedTitle.isEmpty) {
      return regularSearch(title: title, search: search, excludeId: excludeId);
    }
    final queries = _getDeepSearchQueries(cleanedTitle)
        .map((q) => sanitizeQuery(_queryWithExtra(q)))
        .where((q) => q.isNotEmpty)
        .toSet()
        .toList();
    SearchCandidate? best;
    var bestScore = -1.0;
    for (final query in queries) {
      final List<SearchCandidate> candidates;
      try {
        candidates = await search(query);
      } on CancelledException {
        rethrow;
      } catch (_) {
        if (best == null) rethrow;
        break;
      }
      final (queryBest, queryScore) = _bestCandidate(
        title,
        candidates,
        excludeId,
      );
      if (queryScore > bestScore) {
        bestScore = queryScore;
        best = queryBest;
      }
      if (bestScore >= 1.0) break;
    }
    if (best == null) return const SmartSearchResult();
    return SmartSearchResult(
      mangaId: best.id,
      title: best.title,
      thumbnailUrl: best.thumbnailUrl,
      confidence: bestScore,
    );
  }
}

/// Searches sources sequentially in priority order with rate limiting; first eligible match wins.
/// The series' own source always comes last: a sequel there must not win over
/// the right match elsewhere, nor an error there hide it.
BulkMatcher buildSmartMatcher({
  required SourceSearch search,
  required List<String> targetSourceIds,
  required RateLimiter rateLimiter,
  Map<String, String> sourceNames = const {},
  SmartSearchEngine engine = const SmartSearchEngine(),
  bool deepSearch = false,
}) {
  return (entry, token) async {
    final ownSourceId = entry.fromSourceId;
    final ordered = [
      for (final id in targetSourceIds)
        if (id != ownSourceId) id,
      if (targetSourceIds.contains(ownSourceId)) ownSourceId!,
    ];
    for (final sourceId in ordered) {
      token.throwIfCancelled();
      final searchWith = deepSearch ? engine.deepSearch : engine.regularSearch;
      final result = await searchWith(
        title: entry.fromTitle,
        excludeId: entry.fromMangaId,
        search: (query) async {
          await rateLimiter.acquire(token);
          return search(sourceId, query);
        },
      );
      if (result.hasMatch) {
        return MatchOutcome(
          toMangaId: result.mangaId,
          toTitle: result.title,
          toThumbnailUrl: result.thumbnailUrl,
          toSourceName: sourceNames[sourceId],
          toSourceId: sourceId,
          confidence: result.confidence,
        );
      }
    }
    return const MatchOutcome();
  };
}
