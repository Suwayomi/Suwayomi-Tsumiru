// Copyright (c) 2026 Contributors to the Suwayomi project
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/.

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../../../utils/extensions/custom_extensions.dart';
import '../../../../../../widgets/compact_switch.dart';
import '../../../../../../widgets/popup_widgets/confirm_action.dart';
import 'eink_mode_settings.dart';

class EinkModeTile extends ConsumerWidget {
  const EinkModeTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CompactSwitchListTile(
      controlAffinity: ListTileControlAffinity.trailing,
      title: Text(context.l10n.einkMode),
      onChanged: (value) async {
        if (value) {
          final confirmed = await confirmAction(
            context,
            title: context.l10n.einkModeTurnOnTitle,
            message: context.l10n.einkModeTurnOnMessage,
            action: context.l10n.einkModeTurnOn,
          );
          if (!confirmed || !context.mounted) return;
          await ref.read(eInkModeProvider.notifier).turnOn();
        } else {
          ref.read(eInkModeProvider.notifier).turnOff();
        }
      },
      value: ref.watch(eInkModeProvider).ifNull(),
    );
  }
}
