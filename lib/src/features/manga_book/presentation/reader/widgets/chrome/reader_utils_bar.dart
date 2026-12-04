// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../constants/db_keys.dart';
import '../../../../../../constants/enum.dart';
import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../utils/motion/reduce_motion.dart';
import '../../../../../../utils/theme/brand.dart';
import '../../../../../../widgets/compact_switch.dart';
import '../../../../../settings/presentation/reader/widgets/reader_webtoon_prefs/reader_webtoon_prefs.dart';
import '../../controller/auto_scroll_controller.dart';
import 'chrome_extents.dart';

class ReaderUtilsBar extends ConsumerWidget {
  const ReaderUtilsBar({
    super.key,
    required this.expanded,
    required this.readerMode,
  });

  /// Owned by [ReaderWrapper]; flipped by this bar's own chevron handle.
  final ValueNotifier<bool> expanded;

  /// Resolved reading mode, used to pick scroll-vs-advance wording, interval,
  /// and whether the smooth/jump option is meaningful.
  final ReaderMode readerMode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = context.theme.colorScheme;
    final active = ref.watch(autoScrollActiveProvider);

    // Scroll and page advance share a toggle but retain separate intervals.
    final isScrollMode =
        readerMode == ReaderMode.webtoon ||
        readerMode == ReaderMode.continuousVertical;

    final int interval;
    if (isScrollMode) {
      interval =
          ref.watch(autoScrollIntervalSecondsProvider) ??
          DBKeys.autoScrollIntervalSeconds.initial as int;
    } else {
      interval =
          ref.watch(autoAdvanceIntervalSecondsProvider) ??
          DBKeys.autoAdvanceIntervalSeconds.initial as int;
    }

    void setInterval(int value) {
      final clamped = value.clamp(1, 30);
      if (isScrollMode) {
        ref.read(autoScrollIntervalSecondsProvider.notifier).update(clamped);
      } else {
        ref.read(autoAdvanceIntervalSecondsProvider.notifier).update(clamped);
      }
    }

    final label = isScrollMode
        ? context.l10n.autoScroll
        : context.l10n.autoAdvance;

    final sideInsets = readerChromeSideInsets(context);
    // The chevron centres on the screen, not beside a one-sided inset.
    final chevronInsets =
        balancedSideInsets(
          sideInsets,
          width: double.infinity,
          contentWidth: 0,
        ) -
        sideInsets;

    final flat = BrandColors.of(context).flat;

    return Material(
      color: readerNavSurface(cs, flat: flat),
      child: ValueListenableBuilder<bool>(
        valueListenable: expanded,
        builder: (context, isOpen, _) => Padding(
          padding: sideInsets,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSize(
                duration: context.reduceMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                curve: Curves.fastOutSlowIn,
                alignment: Alignment.topCenter,
                child: !isOpen
                    ? const SizedBox(width: double.infinity, height: 0)
                    : Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        child: Row(
                          children: [
                            CompactSwitch(
                              value: active,
                              activeThumbColor: flat ? null : cs.primary,
                              onChanged: (_) => ref
                                  .read(autoScrollActiveProvider.notifier)
                                  .toggle(),
                            ),
                            Expanded(
                              child: Text(
                                label,
                                style: TextStyle(color: cs.onSurface),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            // Faster = shorter interval, so "-" lowers seconds.
                            IconButton(
                              icon: Icon(FluentIcons.subtract_24_regular, color: cs.onSurface),
                              onPressed: () => setInterval(interval - 1),
                            ),
                            Text(
                              context.l10n.autoScrollSeconds(interval),
                              style: TextStyle(color: cs.onSurface),
                            ),
                            IconButton(
                              icon: Icon(FluentIcons.add_24_regular, color: cs.onSurface),
                              onPressed: () => setInterval(interval + 1),
                            ),
                          ],
                        ),
                      ),
              ),
              Padding(
                padding: chevronInsets + const EdgeInsets.only(bottom: 6),
                child: SizedBox(
                  height: 30,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    iconSize: 26,
                    visualDensity: VisualDensity.compact,
                    tooltip: label,
                    onPressed: () => expanded.value = !expanded.value,
                    icon: Icon(
                      isOpen
                          ? FluentIcons.chevron_up_24_regular
                          : FluentIcons.chevron_down_24_regular,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
