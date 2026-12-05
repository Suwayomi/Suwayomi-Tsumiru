// Copyright (c) 2023 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../../constants/app_sizes.dart';
import '../../../../../../constants/db_keys.dart';
import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../utils/mixin/shared_preferences_client_mixin.dart';
import '../../../../data/grid_cover_preference_migration.dart';
import '../../../../widgets/slider_setting_tile/slider_setting_tile.dart';

part 'grid_cover_width_slider.g.dart';

double defaultGridCoverMinWidth(BuildContext context) =>
    context.usesDesktopShell
        ? kDesktopGridCoverMinWidth
        : kCompactGridCoverMinWidth;

class _GridCoverPreviewWidth extends Notifier<double?> {
  @override
  double? build() => null;

  void set(double? value) => state = value;

  void clear() {
    if (ref.mounted) state = null;
  }
}

final gridCoverPreviewWidthProvider =
    NotifierProvider<_GridCoverPreviewWidth, double?>(
      _GridCoverPreviewWidth.new,
    );

double watchGridCoverMinWidth(BuildContext context, WidgetRef ref) =>
    ref.watch(gridCoverPreviewWidthProvider) ??
    ref.watch(gridMinWidthProvider) ??
    defaultGridCoverMinWidth(context);

@riverpod
class GridMinWidth extends _$GridMinWidth
    with SharedPreferenceClientMixin<double> {
  @override
  double? build() => initialize(DBKeys.gridMangaCoverMinWidth);
}

class GridCoverWidthSlider extends ConsumerWidget {
  const GridCoverWidthSlider({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final defaultWidth = defaultGridCoverMinWidth(context);
    return SliderSettingTile(
      defaultValue: defaultWidth,
      getSliderLabel: (value) => value.round().toString(),
      title: context.l10n.mangaGridSize,
      value: ref.watch(gridMinWidthProvider) ?? defaultWidth,
      onChanged: (val) {
        final rounded = val.roundToDouble();
        ref
            .read(gridMinWidthProvider.notifier)
            .update(rounded == defaultWidth ? null : rounded);
      },
      min: kGridCoverWidthMin,
      max: kGridCoverWidthMax,
    );
  }
}
