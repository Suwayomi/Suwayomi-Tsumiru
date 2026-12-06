// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../../constants/db_keys.dart';
import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../utils/mixin/shared_preferences_client_mixin.dart';
import '../../../../../../widgets/compact_switch.dart';

part 'show_series_rating_tile.g.dart';

@riverpod
class ShowSeriesRating extends _$ShowSeriesRating
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.showSeriesRating);
}

class ShowSeriesRatingTile extends ConsumerWidget {
  const ShowSeriesRatingTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CompactSwitchListTile(
      controlAffinity: ListTileControlAffinity.trailing,
      title: Text(context.l10n.showRating),
      onChanged: ref.read(showSeriesRatingProvider.notifier).update,
      value: ref.watch(showSeriesRatingProvider).ifNull(true),
    );
  }
}
