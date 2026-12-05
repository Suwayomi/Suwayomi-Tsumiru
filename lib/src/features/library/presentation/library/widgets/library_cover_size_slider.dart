// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../constants/db_keys.dart';
import '../../../../../constants/enum.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../settings/data/grid_cover_preference_migration.dart';
import '../../../../settings/presentation/appearance/widgets/grid_cover_width_slider/grid_cover_width_slider.dart';
import '../controller/library_controller.dart';

const double kLibraryCoverSizeMax = 360.0;
const double kLibraryCoverSizeStep = 10.0;
const double _kTrackHeight = 4.0;
const double _kTrackWidth = 120.0;
const double _kThumbRadius = 7.0;
const double _kStepButtonWidth = 24.0;
const double _kGap = 4.0;

const double kLibraryCoverSizeSliderWidth =
    _kStepButtonWidth * 2 + _kGap * 2 + _kTrackWidth;

bool showLibraryCoverSizeSlider(BuildContext context, WidgetRef ref) {
  if (!context.usesDesktopShell) return false;
  final displayMode =
      ref.watch(libraryDisplayModeProvider) ??
      DBKeys.libraryDisplayMode.initial as DisplayMode;
  if (!displayMode.isGrid) return false;
  final isLandscape =
      MediaQuery.orientationOf(context) == Orientation.landscape;
  final fixedCols =
      (isLandscape
          ? ref.watch(libraryLandscapeColumnsProvider)
          : ref.watch(libraryPortraitColumnsProvider)) ??
      0;
  return fixedCols == 0;
}

class LibraryCoverSizeSlider extends HookConsumerWidget {
  const LibraryCoverSizeSlider({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final previewNotifier = ref.read(gridCoverPreviewWidthProvider.notifier);
    useEffect(
      () => () => Future<void>.microtask(previewNotifier.clear),
      [previewNotifier],
    );

    final scheme = Theme.of(context).colorScheme;
    final defaultWidth = defaultGridCoverMinWidth(context);
    final savedWidth = ref.watch(gridMinWidthProvider);
    final effectiveWidth = watchGridCoverMinWidth(context, ref);
    final sliderValue = effectiveWidth.clamp(
      kGridCoverWidthMin,
      kLibraryCoverSizeMax,
    );
    final aboveRange = savedWidth != null && savedWidth > kLibraryCoverSizeMax;

    void commit(double raw) {
      final snapped =
          (raw / kLibraryCoverSizeStep).round() * kLibraryCoverSizeStep;
      final clamped = snapped
          .clamp(kGridCoverWidthMin, kLibraryCoverSizeMax)
          .toDouble();
      ref.read(gridCoverPreviewWidthProvider.notifier).set(null);
      if (aboveRange && clamped >= kLibraryCoverSizeMax) return;
      ref
          .read(gridMinWidthProvider.notifier)
          .update(clamped == defaultWidth ? null : clamped);
    }

    final divisions =
        ((kLibraryCoverSizeMax - kGridCoverWidthMin) / kLibraryCoverSizeStep)
            .round();
    final defaultFraction =
        ((defaultWidth - kGridCoverWidthMin) /
                (kLibraryCoverSizeMax - kGridCoverWidthMin))
            .clamp(0.0, 1.0);
    final trackInset = _kThumbRadius + _kTrackHeight / 2;
    final notchOffset =
        trackInset + (_kTrackWidth - trackInset * 2) * defaultFraction;

    final baseSliderTheme = Theme.of(context).sliderTheme;
    final sliderTheme = baseSliderTheme.copyWith(
      trackHeight: _kTrackHeight,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: _kThumbRadius),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
      tickMarkShape: SliderTickMarkShape.noTickMark,
      showValueIndicator: ShowValueIndicator.never,
    );

    final canStepDown = sliderValue > kGridCoverWidthMin;
    final canStepUp = sliderValue < kLibraryCoverSizeMax;

    return Tooltip(
      message: '${context.l10n.mangaGridSize}: ${effectiveWidth.round()}',
      child: SizedBox(
        width: kLibraryCoverSizeSliderWidth,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            _StepIconButton(
              icon: FluentIcons.image_16_regular,
              iconSize: 14,
              color: scheme.onSurfaceVariant,
              semanticLabel: '${context.l10n.mangaGridSize} -',
              onPressed: canStepDown
                  ? () => commit(sliderValue - kLibraryCoverSizeStep)
                  : null,
            ),
            const SizedBox(width: _kGap),
            SizedBox(
              width: _kTrackWidth,
              height: 28,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  PositionedDirectional(
                    start: notchOffset - 1,
                    child: IgnorePointer(
                      child: Container(
                        width: 2,
                        height: 8,
                        decoration: BoxDecoration(
                          color: scheme.outline,
                          borderRadius: BorderRadius.circular(1),
                        ),
                      ),
                    ),
                  ),
                  SliderTheme(
                    data: sliderTheme,
                    child: Slider(
                      padding: const EdgeInsets.symmetric(
                        horizontal: _kThumbRadius,
                      ),
                      value: sliderValue,
                      min: kGridCoverWidthMin,
                      max: kLibraryCoverSizeMax,
                      divisions: divisions,
                      semanticFormatterCallback: (v) =>
                          '${context.l10n.mangaGridSize} ${v.round()}',
                      onChanged: (v) {
                        if (aboveRange && v >= kLibraryCoverSizeMax) return;
                        ref
                            .read(gridCoverPreviewWidthProvider.notifier)
                            .set(v.roundToDouble());
                      },
                      onChangeEnd: commit,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: _kGap),
            _StepIconButton(
              icon: FluentIcons.image_20_regular,
              iconSize: 18,
              color: scheme.onSurfaceVariant,
              semanticLabel: '${context.l10n.mangaGridSize} +',
              onPressed: canStepUp
                  ? () => commit(sliderValue + kLibraryCoverSizeStep)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _StepIconButton extends StatelessWidget {
  const _StepIconButton({
    required this.icon,
    required this.iconSize,
    required this.color,
    required this.semanticLabel,
    required this.onPressed,
  });

  final IconData icon;
  final double iconSize;
  final Color color;
  final String semanticLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final effectiveColor = onPressed == null
        ? color.withValues(alpha: 0.38)
        : color;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: semanticLabel,
      child: SizedBox(
        width: _kStepButtonWidth,
        height: 28,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onPressed,
          child: Center(
            child: Icon(icon, size: iconSize, color: effectiveColor),
          ),
        ),
      ),
    );
  }
}
