// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/misc/toast/toast.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../../../widgets/compact_switch.dart';
import '../../../../../widgets/tri_state_filter_tile.dart';
import '../controller/manga_details_controller.dart';
import '../controller/scanlator_dedup.dart';
import 'scanlator_preference_dialog.dart';

class MangaChapterFilter extends ConsumerWidget {
  const MangaChapterFilter({super.key, required this.mangaId});
  final int mangaId;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scanlatorList = ref.watch(
      mangaScanlatorListProvider(mangaId: mangaId),
    );
    final preferred = ref.watch(
      mangaPreferredScanlatorsProvider(mangaId: mangaId),
    );
    final showAll = ref.watch(
      mangaShowAllScanlatorVersionsProvider(mangaId: mangaId),
    );
    ValueChanged<bool?> onChanged(MangaChapterFilterKind kind) =>
        (bool? value) {
          if (value ==
              ref.read(
                mangaChapterFilterPreferenceProvider(
                  mangaId: mangaId,
                  kind: kind,
                ),
              )) {
            return;
          }
          final toast = ref.read(toastProvider);
          ref
              .read(
                mangaChapterFilterChoiceProvider(
                  mangaId: mangaId,
                  kind: kind,
                ).notifier,
              )
              .update(value)
              .then((result) => result.showToastOnError(toast));
        };

    return ListView(
      children: [
        TriStateFilterTile(
          header: context.l10n.filterHeaderReadStatus,
          provider: mangaChapterFilterPreferenceProvider(
            mangaId: mangaId,
            kind: MangaChapterFilterKind.unread,
          ),
          onChanged: onChanged(MangaChapterFilterKind.unread),
          includedLabel: context.l10n.filterOptionUnread,
          excludedLabel: context.l10n.filterOptionRead,
        ),
        TriStateFilterTile(
          header: context.l10n.filterHeaderBookmarks,
          provider: mangaChapterFilterPreferenceProvider(
            mangaId: mangaId,
            kind: MangaChapterFilterKind.bookmarked,
          ),
          onChanged: onChanged(MangaChapterFilterKind.bookmarked),
          includedLabel: context.l10n.filterOptionBookmarked,
          excludedLabel: context.l10n.filterOptionNotBookmarked,
        ),
        TriStateFilterTile(
          header: context.l10n.filterHeaderDownloadStatus,
          provider: mangaChapterFilterPreferenceProvider(
            mangaId: mangaId,
            kind: MangaChapterFilterKind.downloaded,
          ),
          onChanged: onChanged(MangaChapterFilterKind.downloaded),
          includedLabel: context.l10n.filterOptionDownloaded,
          excludedLabel: context.l10n.filterOptionNotDownloaded,
        ),
        // Unknown-inclusive: a series with one named group plus blanks still
        // needs the section, since Unknown must be rankable too.
        if (scanlatorList.length > 1) ...[
          ListTile(
            title: Text(
              context.l10n.scanlators,
              style: context.textTheme.labelLarge,
            ),
            dense: true,
          ),
          ListTile(
            title: Text(context.l10n.preferredScanlationGroups),
            subtitle: Text(
              preferred.isEmpty
                  ? context.l10n.noGroupPreference
                  : preferred
                        .map(
                          (g) => g == kUnknownScanlatorGroup
                              ? context.l10n.unknownScanlator
                              : g,
                        )
                        .join(', '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () => showDialog(
              context: context,
              builder: (_) => ScanlatorPreferenceDialog(mangaId: mangaId),
              animationStyle: context.motionStyle,
            ),
          ),
          CompactSwitchListTile(
            title: Text(context.l10n.showAllChapterVersions),
            value: showAll,
            onChanged: preferred.isEmpty
                ? null
                : ref
                      .read(
                        mangaShowAllScanlatorVersionsProvider(
                          mangaId: mangaId,
                        ).notifier,
                      )
                      .update,
          ),
        ],
      ],
    );
  }
}
