// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../../../widgets/desktop/desktop_page_frame.dart';
import '../../../../../widgets/hover_tap_target.dart';
import '../../../domain/manga/manga_model.dart';
import '../controller/manga_details_controller.dart';
import 'series_search_links.dart';

Future<void> _showAddTagDialog(
  BuildContext context,
  WidgetRef ref,
  int mangaId,
) async {
  final controller = TextEditingController();
  final tag = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.l10n.addTag),
      content: TextField(
        controller: controller,
        autofocus: true,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(hintText: context.l10n.addTag),
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.l10n.cancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, controller.text),
          child: Text(context.l10n.ok),
        ),
      ],
    ),
    animationStyle: context.motionStyle,
  );
  if (tag != null && tag.trim().isNotEmpty) {
    await ref.read(mangaUserTagsProvider(mangaId: mangaId).notifier).add(tag);
  }
}

class AddUserTagChip extends ConsumerWidget {
  const AddUserTagChip({super.key, required this.mangaId});

  final int mangaId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = context.theme.colorScheme;
    return HoverTapTarget(
      builder: (context, hovered) => GestureDetector(
        onTap: () => _showAddTagDialog(context, ref, mangaId),
        child: AnimatedContainer(
          duration: Duration(milliseconds: context.reduceMotion ? 0 : 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: cs.primary.withValues(alpha: hovered ? 0.22 : 0.14),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: cs.primary.withValues(alpha: 0.45)),
          ),
          child: Icon(FluentIcons.add_24_regular, size: 16, color: cs.primary),
        ),
      ),
    );
  }
}

class MangaUserTagsRow extends ConsumerWidget {
  const MangaUserTagsRow({super.key, required this.manga});

  final MangaDto manga;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tags = ref.watch(mangaUserTagsProvider(mangaId: manga.id));
    if (tags.isEmpty) return const SizedBox.shrink();
    final notifier = ref.read(mangaUserTagsProvider(mangaId: manga.id).notifier);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        16,
        4,
        16,
        4,
      ).onDesktopPageLine(context),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final tag in tags)
            GestureDetector(
              onLongPress: () => copySeriesText(context, ref, tag),
              onSecondaryTap: () => copySeriesText(context, ref, tag),
              child: InputChip(
                avatar: Icon(FluentIcons.tag_24_regular,
                    size: 16,
                    color: context.theme.colorScheme.onSecondaryContainer),
                label: Text(tag),
                backgroundColor: context.theme.colorScheme.secondaryContainer,
                onPressed: () => openSeriesFilterSearch(
                  context,
                  ref,
                  manga,
                  key: 'tag',
                  value: tag,
                ),
                deleteIcon: const Icon(FluentIcons.dismiss_24_regular, size: 16),
                onDeleted: () => notifier.remove(tag),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
        ],
      ),
    );
  }
}
