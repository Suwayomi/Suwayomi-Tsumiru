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

part 'navigation_bar_settings.g.dart';

@riverpod
class ShowNavUpdates extends _$ShowNavUpdates
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.showNavUpdates);
}

@riverpod
class ShowNavDownloads extends _$ShowNavDownloads
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.showNavDownloads);
}

@riverpod
class AlwaysShowNavLabels extends _$AlwaysShowNavLabels
    with SharedPreferenceClientMixin<bool> {
  @override
  bool? build() => initialize(DBKeys.alwaysShowNavLabels);
}

class ShowNavUpdatesTile extends ConsumerWidget {
  const ShowNavUpdatesTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CompactSwitchListTile(
      controlAffinity: ListTileControlAffinity.trailing,
      title: Text(context.l10n.showUpdatesInNav),
      onChanged: ref.read(showNavUpdatesProvider.notifier).update,
      value: ref.watch(showNavUpdatesProvider).ifNull(true),
    );
  }
}

class ShowNavDownloadsTile extends ConsumerWidget {
  const ShowNavDownloadsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CompactSwitchListTile(
      controlAffinity: ListTileControlAffinity.trailing,
      title: Text(context.l10n.showDownloadsInNav),
      onChanged: ref.read(showNavDownloadsProvider.notifier).update,
      value: ref.watch(showNavDownloadsProvider).ifNull(true),
    );
  }
}

class AlwaysShowNavLabelsTile extends ConsumerWidget {
  const AlwaysShowNavLabelsTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CompactSwitchListTile(
      controlAffinity: ListTileControlAffinity.trailing,
      title: Text(context.l10n.alwaysShowNavLabels),
      onChanged: ref.read(alwaysShowNavLabelsProvider.notifier).update,
      value: ref.watch(alwaysShowNavLabelsProvider).ifNull(true),
    );
  }
}
