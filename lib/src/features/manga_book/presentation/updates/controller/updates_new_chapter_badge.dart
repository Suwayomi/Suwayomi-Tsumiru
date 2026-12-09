// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:graphql/client.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../global_providers/global_providers.dart';
import '../../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../auth/data/auth_state.dart';
import '../../../../library/presentation/library/controller/library_manga_list.dart';
import '../../../../offline/data/server_reachability.dart';
import '../../../../settings/presentation/downloads/data/delete_chapters_settings_repository.dart';
import '../../../../settings/presentation/library/widgets/show_updates_badge/show_updates_badge.dart';
import '../../../data/updates/graphql/__generated__/new_chapter_badge.graphql.dart';
import '../../../data/updates/updates_repository.dart';
import '../../../domain/manga/manga_model.dart';
import './updates_filter_controller.dart';

part 'updates_new_chapter_badge.g.dart';

const kUpdatesLastSeenMetaKey = 'tsumiru_updates_last_seen';

class NewChapterBadgeRepository {
  const NewChapterBadgeRepository(this.client, this.metaRepository);

  final GraphQLClient client;
  final DeleteChaptersSettingsRepository metaRepository;

  Future<String?> watermark() async {
    final metas = await metaRepository.getGlobalMetas();
    for (final meta in metas ?? const []) {
      if (meta.key == kUpdatesLastSeenMetaKey) return meta.value;
    }
    return null;
  }

  Future<void> markSeen() async {
    final newest = await client
        .query$NewChapterBadgeWatermark(
          Options$Query$NewChapterBadgeWatermark(),
        )
        .getData((data) => data.chapters.nodes.firstOrNull?.fetchedAt);
    await metaRepository.setRawGlobalMeta(kUpdatesLastSeenMetaKey, newest ?? '0');
  }

  Future<int> newChaptersSince(
    int watermark,
    Input$ChapterFilterInput filter,
  ) async {
    final nodes = await client
        .query$NewChapterBadgeCandidates(
          Options$Query$NewChapterBadgeCandidates(
            variables: Variables$Query$NewChapterBadgeCandidates(
              filter: filter.copyWith(
                fetchedAt: Input$LongFilterInput(greaterThan: '$watermark'),
              ),
            ),
          ),
        )
        .getData((data) => data.chapters.nodes);
    return (nodes ?? const []).where((chapter) {
      final fetchedAt = int.tryParse(chapter.fetchedAt) ?? 0;
      final inLibraryAt = int.tryParse(chapter.manga.user.inLibraryAt) ?? 0;
      return fetchedAt > inLibraryAt &&
          !isHiddenByScanlatorFilter(
            meta: [
              for (final m in chapter.manga.meta) (key: m.key, value: m.value),
            ],
            scanlator: chapter.scanlator,
          );
    }).length;
  }
}

@riverpod
NewChapterBadgeRepository newChapterBadgeRepository(Ref ref) =>
    NewChapterBadgeRepository(
      ref.watch(graphQlClientProvider),
      ref.watch(deleteChaptersSettingsRepositoryProvider),
    );

@Riverpod(keepAlive: true)
class UpdatesTabSelected extends _$UpdatesTabSelected {
  @override
  bool build() => false;

  void set(bool value) {
    if (state != value) state = value;
  }
}

@riverpod
Input$ChapterFilterInput? updatesBadgeFilterInput(Ref ref) =>
    updatesFilterInput(ref.watch(updatesFilterProvider));

@riverpod
Future<int> updatesNewChapterCount(Ref ref) async {
  if (ref.watch(serverUnreachableProvider) ||
      ref.watch(viewOfflineNowProvider)) {
    return 0;
  }
  ref.listen(updateRunningSocketProvider, (previous, next) {
    if ((previous?.value ?? false) && next.value == false) {
      ref.invalidateSelf();
    }
  });
  final tabSelected = ref.watch(updatesTabSelectedProvider);
  ref.watch(updatesBadgeFilterInputProvider);
  try {
    final repository = ref.watch(newChapterBadgeRepositoryProvider);
    if (tabSelected) {
      if (!ref.read(needsReauthProvider)) await repository.markSeen();
      return 0;
    }
    final watermark = await repository.watermark();
    if (watermark == null) {
      await repository.markSeen();
      return 0;
    }
    final current = ref.read(updatesFilterProvider);
    if (current.categoriesInclude.values.isNotEmpty ||
        current.categoriesExclude.values.isNotEmpty) {
      await ref.read(libraryMangaListProvider.future);
    }
    final filterInput = ref.read(updatesBadgeFilterInputProvider);
    if (filterInput == null) return 0;
    return await repository.newChaptersSince(
      int.tryParse(watermark) ?? 0,
      filterInput,
    );
  } catch (_) {
    return 0;
  }
}

@riverpod
int updatesNewChapterBadge(Ref ref) {
  if (!ref.watch(showUpdatesBadgeProvider).ifNull(true)) return 0;
  return ref.watch(updatesNewChapterCountProvider).value ?? 0;
}
