// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../../../../constants/db_keys.dart';
import '../../../../../constants/enum.dart';
import '../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../utils/mixin/shared_preferences_client_mixin.dart';
import '../../../../../utils/motion/reduce_motion.dart';
import '../../../../../widgets/popup_widgets/radio_list_popup.dart';

part 'start_screen_tile.g.dart';

@Riverpod(name: 'startScreenProvider')
class StartScreenPreference extends _$StartScreenPreference
    with SharedPreferenceEnumClientMixin<StartScreen> {
  @override
  StartScreen? build() =>
      initialize(DBKeys.startScreen, enumList: StartScreen.values);
}

class StartScreenTile extends ConsumerWidget {
  const StartScreenTile({super.key});

  String _label(BuildContext context, StartScreen screen) => switch (screen) {
    StartScreen.library => context.l10n.library,
    StartScreen.updates => context.l10n.updates,
    StartScreen.history => context.l10n.history,
    StartScreen.browse => context.l10n.browse,
    StartScreen.downloads => context.l10n.downloads,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final screen = ref.watch(startScreenProvider) ?? StartScreen.library;
    return ListTile(
      title: Text(context.l10n.startScreen),
      subtitle: Text(_label(context, screen)),
      onTap: () => showDialog(
        context: context,
        animationStyle: context.motionStyle,
        builder: (context) => RadioListPopup<StartScreen>(
          title: context.l10n.startScreen,
          optionList: StartScreen.values,
          value: screen,
          getOptionTitle: (option) => _label(context, option),
          onChange: (option) {
            ref.read(startScreenProvider.notifier).update(option);
            Navigator.pop(context);
          },
        ),
      ),
    );
  }
}
