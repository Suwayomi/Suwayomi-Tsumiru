// Copyright (c) 2022 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../../constants/db_keys.dart';
import '../../../../../../constants/enum.dart';
import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../utils/mixin/shared_preferences_client_mixin.dart';
import '../../../../widgets/slider_setting_tile/slider_setting_tile.dart';

part 'reader_padding_slider.g.dart';

@riverpod
class ReaderPaddingKey extends _$ReaderPaddingKey
    with SharedPreferenceClientMixin<double> {
  @override
  double? build() => initialize(DBKeys.readerPadding);
}

@riverpod
class LongStripPaddingKey extends _$LongStripPaddingKey
    with SharedPreferenceClientMixin<double> {
  @override
  double? build() => initialize(DBKeys.longStripPadding);
}

@riverpod
class LongStripGapsPaddingKey extends _$LongStripGapsPaddingKey
    with SharedPreferenceClientMixin<double> {
  @override
  double? build() => initialize(DBKeys.longStripGapsPadding);
}

ProviderListenable<double?> sidePaddingProviderFor(ReaderMode mode) =>
    switch (mode) {
      ReaderMode.webtoon => longStripPaddingKeyProvider,
      ReaderMode.continuousVertical => longStripGapsPaddingKeyProvider,
      _ => readerPaddingKeyProvider,
    };

class ReaderPaddingSlider extends ConsumerWidget {
  const ReaderPaddingSlider({
    super.key,
    this.mode = ReaderMode.singleHorizontalRTL,
  });

  final ReaderMode mode;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (:title, :defaultValue, :onChanged) = switch (mode) {
      ReaderMode.webtoon => (
        title: context.l10n.longStripSidePadding,
        defaultValue: DBKeys.longStripPadding.initial as double,
        onChanged: ref.read(longStripPaddingKeyProvider.notifier).update,
      ),
      ReaderMode.continuousVertical => (
        title: context.l10n.longStripGapsSidePadding,
        defaultValue: DBKeys.longStripGapsPadding.initial as double,
        onChanged: ref.read(longStripGapsPaddingKeyProvider.notifier).update,
      ),
      _ => (
        title: context.l10n.readerPadding,
        defaultValue: DBKeys.readerPadding.initial as double,
        onChanged: ref.read(readerPaddingKeyProvider.notifier).update,
      ),
    };
    return SliderSettingTile(
      title: title,
      value: ref.watch(sidePaddingProviderFor(mode)) ?? defaultValue,
      getSliderLabel: (val) => (val * 2.5).toStringAsFixed(2),
      onChanged: onChanged,
      defaultValue: defaultValue,
      min: 0,
      max: 0.4,
    );
  }
}
