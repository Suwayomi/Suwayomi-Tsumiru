// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'dart:ui' show ImageFilter;

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../constants/app_sizes.dart';
import '../../../../../graphql/__generated__/schema.graphql.dart';
import '../../../../../routes/navigation.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/launch_url_in_web.dart';
import '../../../../../utils/misc/toast/toast.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../../../utils/theme/brand.dart';
import '../../../../../widgets/desktop/desktop_page_frame.dart';
import '../../../../../widgets/hover_tap_target.dart';
import '../../../../../widgets/manga_cover/list/manga_cover_descriptive_list_tile.dart';
import '../../../../../widgets/server_image.dart';
import '../../../../offline/data/offline_repository.dart';
import '../../../../offline/presentation/series_offline_button.dart';
import '../../../../settings/presentation/appearance/widgets/manga_thumbnail_backdrop/manga_thumbnail_backdrop_tile.dart';
import '../../../../settings/presentation/appearance/widgets/show_series_rating/show_series_rating_tile.dart';
import '../../../../tracking/presentation/hub/track_sheet.dart';
import '../../../domain/manga/manga_model.dart';
import '../../manga_thumbnail_viewer/cover_viewer.dart';
import '../controller/manga_details_controller.dart';
import '../controller/next_update_controller.dart';
import '../manga_notes_screen.dart';
import '../server_web_url.dart';
import 'chapter_context_menu.dart';
import 'chapter_download_presets_button.dart';
import 'edit_manga_category_dialog.dart';
import 'manga_action_button.dart';
import 'manga_rating_bar.dart';
import 'manga_user_tags_row.dart';
import 'series_header.dart';
import 'series_info_column.dart';
import 'series_search_links.dart';

MarkdownStyleSheet _markdownStyleSheetFromTheme(ThemeData theme) {
  return MarkdownStyleSheet(
    a: TextStyle(color: theme.colorScheme.primary),
    p: theme.textTheme.bodyMedium,
    pPadding: EdgeInsets.zero,
    code: theme.textTheme.bodyMedium!.copyWith(
      backgroundColor: theme.cardTheme.color,
      fontFamily: 'monospace',
      fontSize: theme.textTheme.bodyMedium!.fontSize! * 0.85,
    ),
    h1: theme.textTheme.headlineSmall,
    h1Padding: EdgeInsets.zero,
    h2: theme.textTheme.titleLarge,
    h2Padding: EdgeInsets.zero,
    h3: theme.textTheme.titleMedium,
    h3Padding: EdgeInsets.zero,
    h4: theme.textTheme.bodyLarge,
    h4Padding: EdgeInsets.zero,
    h5: theme.textTheme.bodyLarge,
    h5Padding: EdgeInsets.zero,
    h6: theme.textTheme.bodyLarge,
    h6Padding: EdgeInsets.zero,
    em: const TextStyle(fontStyle: FontStyle.italic),
    strong: const TextStyle(fontWeight: FontWeight.bold),
    del: const TextStyle(decoration: TextDecoration.lineThrough),
    blockquote: theme.textTheme.bodyMedium,
    img: theme.textTheme.bodyMedium,
    checkbox: theme.textTheme.bodyMedium!.copyWith(color: theme.primaryColor),
    blockSpacing: 8.0,
    listIndent: 24.0,
    listBullet: theme.textTheme.bodyMedium,
    listBulletPadding: const EdgeInsets.only(right: 4),
    tableHead: const TextStyle(fontWeight: FontWeight.w600),
    tableBody: theme.textTheme.bodyMedium,
    tableHeadAlign: TextAlign.center,
    tablePadding: const EdgeInsets.only(bottom: 4.0),
    tableBorder: TableBorder.all(color: theme.dividerColor),
    tableColumnWidth: const FlexColumnWidth(),
    tableCellsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    tableCellsDecoration: const BoxDecoration(),
    blockquotePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
    blockquoteDecoration: BoxDecoration(
      color: theme.colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(3),
      border: Border(
        left: BorderSide(color: theme.colorScheme.primary, width: 3),
      ),
    ),
    codeblockPadding: const EdgeInsets.all(8.0),
    codeblockDecoration: BoxDecoration(
      color: theme.cardTheme.color ?? theme.cardColor,
      borderRadius: BorderRadius.circular(2.0),
    ),
    horizontalRuleDecoration: BoxDecoration(
      border: Border(top: BorderSide(width: 5.0, color: theme.dividerColor)),
    ),
  );
}

class MangaDescription extends HookConsumerWidget {
  const MangaDescription({
    super.key,
    required this.manga,
    required this.removeMangaFromLibrary,
    required this.addMangaToLibrary,
    required this.refresh,
    this.onMigrate,
    this.expansion,
  });
  final SeriesInfoExpansion? expansion;
  final MangaDto manga;
  final AsyncCallback refresh;
  final AsyncCallback? onMigrate;
  final AsyncCallback removeMangaFromLibrary;
  final AsyncCallback addMangaToLibrary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final twoColumn = context.windowSizeClass >= WindowSizeClass.expanded;
    final isExpanded = useState(false);
    useListenable(expansion);
    final expanded = expansion?.isExpanded ?? isExpanded.value;
    void toggleExpanded() {
      if (expansion != null) {
        expansion!.toggle();
      } else {
        isExpanded.value = !isExpanded.value;
      }
    }

    final cs = context.theme.colorScheme;
    final surface = context.theme.scaffoldBackgroundColor;
    final inLibrary = manga.user.inLibrary.ifNull();
    final libraryToggleInFlight = useRef(false);
    final moreKey = useMemoized(
      () => GlobalKey<PopupMenuButtonState<String>>(),
    );
    Future<void> toggleLibrary() async {
      if (libraryToggleInFlight.value) return;
      libraryToggleInFlight.value = true;
      try {
        if (inLibrary) {
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: Text(context.l10n.removeFromLibrary),
              content: Text(context.l10n.duplicatesRemoveConfirm(1)),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: Text(context.l10n.cancel),
                ),
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: Text(context.l10n.remove),
                ),
              ],
            ),
            animationStyle: context.motionStyle,
          );
          if (confirmed != true || !context.mounted) return;
        }
        final val = await AsyncValue.guard(() async {
          if (inLibrary) {
            await removeMangaFromLibrary();
          } else {
            await addMangaToLibrary();
          }
          await refresh();
        });
        if (context.mounted) val.showToastOnError(ref.read(toastProvider));
      } finally {
        libraryToggleInFlight.value = false;
      }
    }

    final prediction = ref.watch(mangaNextUpdateProvider(mangaId: manga.id));
    final soonDays = manga.status == Enum$MangaStatus.COMPLETED
        ? null
        : prediction?.daysUntil(DateTime.now());

    final soonWidget = soonDays == null
        ? null
        : InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => showDialog<void>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: Text(context.l10n.smartUpdate),
                content: Text(
                  context.l10n.smartUpdateExpected(
                    context.l10n.dayCount(soonDays),
                    context.l10n.dayCount(prediction?.intervalDays ?? 7),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(),
                    child: Text(context.l10n.close),
                  ),
                ],
              ),
              animationStyle: context.motionStyle,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  FluentIcons.hourglass_24_regular,
                  size: 14,
                  color: soonDays <= 1
                      ? cs.primary
                      : context.textTheme.bodySmall?.color,
                ),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    twoColumn
                        ? context.l10n.seriesNextChapterExpected(soonDays)
                        : soonDays == 0
                        ? context.l10n.soon
                        : context.l10n.inNDays(soonDays),
                    style: context.textTheme.bodySmall?.copyWith(
                      color: soonDays <= 1 ? cs.primary : null,
                    ),
                  ),
                ),
              ],
            ),
          );

    final notes = manga.webUiNotes;
    Widget descriptionSection(bool expanded, bool showToggle) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (manga.description.isNotBlank || notes.isNotBlank)
          Padding(
            padding: KEdgeInsets.a16.size.onDesktopPageLine(context),
            child: MangaDescriptionBody(
              description: manga.description ?? '',
              notes: notes,
              onEditNotes: !twoColumn && inLibrary
                  ? () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => MangaNotesScreen(
                          mangaId: manga.id,
                          seriesTitle: manga.title,
                          initialNotes: notes ?? '',
                          existingMetas: {
                            for (final meta in manga.meta) meta.key: meta.value,
                          },
                        ),
                      ),
                    )
                  : null,
              isExpanded: expanded,
              showToggle: showToggle,
              onToggleExpanded: toggleExpanded,
              onOpenLink: (url) =>
                  launchUrlInWeb(context, url, ref.read(toastProvider)),
            ),
          ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12)
                .onDesktopPageLine(context),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                AddUserTagChip(mangaId: manga.id),
                ...manga.genre
                    .where((e) => e.isNotBlank)
                    .map<Widget>(
                      (e) => _SeriesGenreChip(
                        label: e,
                        onTap: () => openSeriesFilterSearch(
                          ref,
                          manga,
                          key: 'tag',
                          value: e,
                        ),
                      ),
                    ),
              ],
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12)
                .onDesktopPageLine(context),
            child: CollapsedSeriesTags(
              tags: manga.genre.where((e) => e.isNotBlank).toList(),
              leading: AddUserTagChip(mangaId: manga.id),
              onExpand: toggleExpanded,
              onTagTap: (tag) => openSeriesFilterSearch(
                ref,
                manga,
                key: 'tag',
                value: tag,
              ),
            ),
          ),
      ],
    );

    final showBackdrop = resolveMangaThumbnailBackdrop(
      override: ref.watch(mangaThumbnailBackdropProvider),
      twoColumn: twoColumn,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!showBackdrop)
          SeriesHeader(
            manga: manga,
            belowStatus: soonWidget,
            onLibraryPressed: toggleLibrary,
          )
        else
          Stack(
            children: [
              if (!BrandColors.of(context).flat)
                Positioned.fill(
                  child: RepaintBoundary(
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (manga.displayCoverUrl.isNotBlank)
                          ClipRect(
                            child: ImageFiltered(
                              imageFilter: ImageFilter.blur(
                                sigmaX: 4.5,
                                sigmaY: 4.5,
                              ),
                              child: ColorFiltered(
                                colorFilter:
                                    BrandColors.of(context).neutral
                                        ? const ColorFilter.matrix(<double>[
                                            0.15945, 0.5364, 0.05415, 0, 0,
                                            0.15945, 0.5364, 0.05415, 0, 0,
                                            0.15945, 0.5364, 0.05415, 0, 0,
                                            0, 0, 0, 1, 0,
                                          ])
                                        : const ColorFilter.matrix(<double>[
                                            0.75, 0, 0, 0, 0,
                                            0, 0.75, 0, 0, 0,
                                            0, 0, 0.75, 0, 0,
                                            0, 0, 0, 1, 0,
                                          ]),
                                child: ServerImage(
                                  imageUrl: manga.displayCoverUrl,
                                  fallbackImageUrl: manga.thumbnailUrl,
                                  coverVersion: manga.coverVersion,
                                  fallbackCoverVersion:
                                      manga.thumbnailUrlLastFetched,
                                  memCacheWidth: 360,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            ),
                          ),
                        for (final (begin, end, stop) in const [
                          (
                            Alignment.bottomCenter,
                            Alignment.topCenter,
                            1.0,
                          ),
                          (
                            Alignment.centerLeft,
                            Alignment.centerRight,
                            0.5,
                          ),
                          (Alignment.topCenter, Alignment.bottomCenter, 0.5),
                          (
                            Alignment.centerRight,
                            Alignment.centerLeft,
                            0.5,
                          ),
                        ])
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: begin,
                                end: end,
                                colors: [
                                  surface,
                                  surface.withValues(alpha: 0),
                                ],
                                stops: [0, stop],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              if (twoColumn)
                SeriesHeader(
                  manga: manga,
                  belowStatus: soonWidget,
                  onLibraryPressed: toggleLibrary,
                )
              else
                Padding(
                  // Clear only the status-bar inset so the hero can extend behind the transparent app bar.
                  padding: EdgeInsets.only(
                    top: MediaQuery.paddingOf(context).top + 8,
                  ).onDesktopPageLine(context, top: true),
                  child: DesktopBoxBleed(
                    start: kListTilePadding + kMangaCoverCardInset / 2,
                    top: kListTilePadding + kMangaCoverCardInset / 2,
                    child: MangaCoverDescriptiveListTile(
                      manga: manga,
                      showBadges: false,
                      onCoverPressed: () => openCoverViewer(context, manga),
                      onTitleClicked: (query) =>
                          openGlobalSearch(context, query: query),
                      onAuthorClicked: (author) => openSeriesFilterSearch(
                        ref,
                        manga,
                        key: 'author',
                        value: author,
                      ),
                      onAuthorCopied: (author) =>
                          copySeriesText(context, ref, author),
                      belowStatus: soonWidget,
                      titleMaxLines: null,
                    ),
                  ),
                ),
            ],
          ),
        Builder(
          builder: (context) {
            final offlineEnabled = ref.watch(offlineEnabledProvider);
            return Padding(
              padding:
                  (twoColumn
                          ? const EdgeInsets.fromLTRB(16, 4, 16, 4)
                          : const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 8,
                            ))
                      .onDesktopPageLine(context),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (twoColumn) ...[
                    Divider(height: 1, color: cs.outlineVariant),
                    const SizedBox(height: 6),
                  ],
                  Row(
                    children: [
                      if (!twoColumn)
                        Expanded(
                          child: MangaActionButton(
                            active: inLibrary,
                            icon: Icon(
                              inLibrary
                                  ? FluentIcons.heart_24_filled
                                  : FluentIcons.heart_24_regular,
                            ),
                            label: inLibrary
                                ? context.l10n.inLibrary
                                : context.l10n.addToLibrary,
                            onPressed: toggleLibrary,
                          ),
                        ),
                      Expanded(
                        child: MangaActionButton(
                          active: manga.trackRecords.nodes.isNotEmpty,
                          icon: const Icon(FluentIcons.arrow_sync_24_regular),
                          label: context.l10n.tracking,
                          onPressed: () => showTrackSheet(
                            context,
                            manga.id,
                            mangaTitle: manga.title,
                          ),
                        ),
                      ),
                      if (offlineEnabled)
                        Expanded(child: SeriesOfflineButton(mangaId: manga.id)),
                      if (!manga.isLocalSource)
                        Expanded(
                          child: ChapterDownloadPresetsButton(
                            actionRow: true,
                            chapterList: ref.watch(
                              mangaChapterListForBulkActionsProvider(
                                mangaId: manga.id,
                              ),
                            ),
                            refresh: (_) => refresh(),
                          ),
                        ),
                      if (twoColumn)
                        Expanded(
                          child: PopupMenuButton<String>(
                            key: moreKey,
                            tooltip: context.l10n.more,
                            popUpAnimationStyle: context.motionStyle,
                            onSelected: (value) async {
                              switch (value) {
                                case 'categories':
                                  showDialog<void>(
                                    context: context,
                                    builder: (_) => EditMangaCategoryDialog(
                                      mangaId: manga.id,
                                    ),
                                    animationStyle: context.motionStyle,
                                  );
                                case 'migrate':
                                  await onMigrate?.call();
                                case 'web':
                                  openServerWebView(
                                    context,
                                    ref,
                                    manga.realUrl,
                                  );
                              }
                            },
                            itemBuilder: (context) => [
                              PopupMenuItem(
                                value: 'categories',
                                child: ChapterMenuRow(
                                  icon: FluentIcons.tag_24_regular,
                                  label: context.l10n.categories,
                                ),
                              ),
                              if (onMigrate != null)
                                PopupMenuItem(
                                  value: 'migrate',
                                  child: ChapterMenuRow(
                                    icon: FluentIcons.arrow_swap_24_regular,
                                    label: context.l10n.migrate,
                                  ),
                                ),
                              if (manga.realUrl.isNotBlank)
                                PopupMenuItem(
                                  value: 'web',
                                  child: ChapterMenuRow(
                                    icon: FluentIcons.globe_24_regular,
                                    label: context.l10n.webView,
                                  ),
                                ),
                            ],
                            child: MangaActionButton(
                              icon: const Icon(FluentIcons.more_horizontal_24_regular),
                              label: context.l10n.more,
                              onPressed: () =>
                                  moreKey.currentState?.showButtonMenu(),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
        if (!twoColumn && ref.watch(showSeriesRatingProvider).ifNull(true))
          MangaRatingBar(mangaId: manga.id),
        if (expansion == null)
          descriptionSection(expanded, true)
        else
          Stack(
            children: [
              Offstage(
                child: SizedBox(
                  key: expansion!.fullContentKey,
                  width: double.infinity,
                  child: descriptionSection(true, false),
                ),
              ),
              SizedBox(
                key: expansion!.visibleContentKey,
                width: double.infinity,
                child: descriptionSection(expanded, !expansion!.isAutomatic),
              ),
            ],
          ),
        MangaUserTagsRow(manga: manga),
      ],
    );
  }
}

class MangaDescriptionBody extends StatelessWidget {
  const MangaDescriptionBody({
    super.key,
    required this.description,
    this.notes,
    required this.isExpanded,
    required this.onToggleExpanded,
    this.onOpenLink,
    this.onEditNotes,
    this.showToggle = true,
  });

  final String description;
  final String? notes;
  final bool isExpanded;
  final bool showToggle;
  final VoidCallback onToggleExpanded;
  final ValueChanged<String>? onOpenLink;
  final VoidCallback? onEditNotes;

  @override
  Widget build(BuildContext context) {
    final textStyle = DefaultTextStyle.of(context).style;
    final fontSize = textStyle.fontSize ?? 14;
    final lineHeight = fontSize * (textStyle.height ?? 1.4);
    final styleSheet = _markdownStyleSheetFromTheme(context.theme).copyWith(
      p: textStyle,
      a: textStyle.copyWith(color: context.theme.colorScheme.primary),
    );
    MarkdownBody renderMarkdown(String data) => MarkdownBody(
      data: data,
      selectable: kIsWeb,
      contextMenuBuilder: (context, editableTextState) =>
          AdaptiveTextSelectionToolbar.editableText(
            editableTextState: editableTextState,
          ),
      onTapLink: (_, href, _) {
        if (href.isNotBlank) onOpenLink?.call(href!);
      },
      styleSheet: styleSheet,
    );
    final hasNotes = notes.isNotBlank;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasNotes) renderMarkdown(notes!),
        if (hasNotes && isExpanded && onEditNotes != null)
          Align(
            alignment: Alignment.center,
            child: TextButton.icon(
              onPressed: onEditNotes,
              icon: const Icon(FluentIcons.note_edit_24_regular, size: 16),
              label: Text(context.l10n.editNotes),
      ),
          ),
        if (hasNotes && description.isNotBlank)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Divider(
              height: 1,
              thickness: 1,
              color: context.theme.colorScheme.outlineVariant,
            ),
      ),
        if (description.isNotBlank) renderMarkdown(description),
      ],
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isExpanded)
          content
        else
          Stack(
            children: [
              ClipRect(
                child: SizedBox(
                  height: lineHeight * (hasNotes ? 6 : 5),
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    child: content,
                  ),
                ),
              ),
              if (!BrandColors.of(context).flat)
                PositionedDirectional(
                  start: 0,
                  end: 0,
                  bottom: 0,
                  height: lineHeight,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            context.theme.scaffoldBackgroundColor.withValues(
                              alpha: 0,
                            ),
                            context.theme.scaffoldBackgroundColor.withValues(
                              alpha: .9,
                            ),
                          ],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        if (showToggle)
          InkWell(
            onTap: onToggleExpanded,
            child: Padding(
              padding: const EdgeInsets.only(top: 2, bottom: 6),
              child: Icon(
                isExpanded
                    ? FluentIcons.chevron_up_24_regular
                    : FluentIcons.chevron_down_24_regular,
              ),
            ),
          ),
      ],
    );
  }
}

class CollapsedSeriesTags extends StatelessWidget {
  const CollapsedSeriesTags({
    super.key,
    required this.tags,
    required this.leading,
    required this.onExpand,
    required this.onTagTap,
  });

  final List<String> tags;
  final Widget leading;
  final VoidCallback onExpand;
  final ValueChanged<String> onTagTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final style = DefaultTextStyle.of(
        context,
      ).style.copyWith(fontSize: 12, fontWeight: FontWeight.w600);
      double textWidth(String text) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final width = painter.width;
        painter.dispose();
        return width;
      }

      var count = tags.length;
      while (count > 0) {
        final moreWidth = count < tags.length
            ? 8 +
                  textWidth(context.l10n.seriesTagsMore(tags.length - count)) +
                  30
            : 0;
        final width =
            38 +
            tags
                .take(count)
                .fold<double>(0, (sum, tag) => sum + 8 + textWidth(tag) + 30) +
            moreWidth;
        if (width <= constraints.maxWidth) break;
        count--;
      }
      return Row(
        children: [
          leading,
          for (final tag in tags.take(count)) ...[
            const SizedBox(width: 8),
            _SeriesGenreChip(label: tag, onTap: () => onTagTap(tag)),
          ],
          if (count < tags.length) ...[
            const SizedBox(width: 8),
            Flexible(
              child: Material(
                color: context.colorScheme.onSurface.withValues(alpha: .06),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: context.colorScheme.onSurface.withValues(alpha: .18),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onExpand,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 7,
                    ),
                    child: Text(
                      context.l10n.seriesTagsMore(tags.length - count),
                      style: style,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      );
    },
  );
}

class _SeriesGenreChip extends ConsumerWidget {
  const _SeriesGenreChip({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    return HoverTapTarget(
      builder: (context, hovered) => Stack(
        children: [
          BrandChip(label: label),
          Positioned.fill(
            child: AnimatedContainer(
              duration: Duration(milliseconds: context.reduceMotion ? 0 : 120),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                color: cs.onSurface.withValues(alpha: hovered ? 0.08 : 0),
              ),
            ),
          ),
          Positioned.fill(
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: onTap,
                onLongPress: () => copySeriesText(context, ref, label),
                onSecondaryTap: () => copySeriesText(context, ref, label),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
